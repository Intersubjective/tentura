// Real touch + keyboard input through the semantics-on profile/Wasm app.
// No DOM value assignment, synthetic blur, or focus repair is permitted here.
import assert from 'node:assert/strict';
import { chromium } from 'playwright';

const base = process.env.BASE || 'https://dev.lvh.me:9443';
const cycles = Number(process.argv[2] || 10);
const scenario = process.argv[3] || 'touch-lowest';
assert.ok(['touch-lowest', 'touch-first', 'mouse-first', 'reopen'].includes(scenario),
  'scenario: touch-lowest | touch-first | mouse-first | reopen');
const desktop = scenario === 'mouse-first';
// The note of the last of many people opens where the keyboard will be.
const picks = scenario === 'touch-lowest' ? 6 : 2;
const escaped = (value) => value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
assert.ok(Number.isInteger(cycles) && cycles >= 10, 'Use at least ten touch cycles');
let browser;
let page;
let deleteRequest;
try {
  browser = await chromium.launch({
    channel: 'chrome', headless: process.env.HEADLESS !== '0', args: ['--no-sandbox'],
  });
  const context = await browser.newContext({
    ignoreHTTPSErrors: true,
    viewport: desktop ? { width: 1280, height: 800 } : { width: 375, height: 667 },
    isMobile: !desktop, hasTouch: !desktop,
    locale: 'ru-RU', serviceWorkers: 'block',
  });
  const login = await context.request.post(`${base}/api/v2/auth/email/test-login`, {
    data: { email: process.env.EMAIL || 'society-bravo3@test.tentura.local' },
  });
  assert.ok(login.ok(), `QA login prerequisite: HTTP ${login.status()}`);
  const tokenResponse = await context.request.post(`${base}/api/v2/session/access-token`);
  assert.ok(tokenResponse.ok(), 'Request fixture authentication');
  const { access_token: token } = await tokenResponse.json();
  assert.ok(token, 'Request fixture access token');
  const gql = async (query, variables) => {
    const response = await context.request.post(`${base}/api/v2/graphql`, {
      headers: { Authorization: `Bearer ${token}` }, data: { query, variables },
    });
    assert.ok(response.ok(), 'Request fixture HTTP response');
    const body = await response.json();
    assert.ok(!body.errors?.length, `Request fixture GraphQL: ${JSON.stringify(body.errors)}`);
    return body.data;
  };
  const created = await gql(
    'mutation { beaconCreate(title: "Personal note reveal scroll", description: "Browser focus regression fixture", draft: false, isDiscoverable: false) { id } }',
  );
  const id = created.beaconCreate.id;
  assert.ok(id, 'Real Request fixture created through the public API');
  deleteRequest = () => gql('mutation($id: String!) { beaconDeleteById(id: $id) }', { id });
  page = await context.newPage();
  page.setDefaultTimeout(15000);
  let wasmLoaded = false;
  page.on('response', (response) => {
    if (new URL(response.url()).pathname.endsWith('/main.dart.wasm') && response.ok()) wasmLoaded = true;
  });
  await page.addInitScript(() => {
    window.noteFocusTrace = [];
    window.noteFocusedElements = new WeakSet();
    for (const type of ['focusin', 'focusout', 'blur', 'scroll', 'keydown', 'input']) {
      document.addEventListener(type, (event) => {
        if (type === 'focusin') {
          for (let element = event.target; element; element = element.parentElement) {
            window.noteFocusedElements.add(element);
          }
        }
        window.noteFocusTrace.push({
          type, time: performance.now(), key: event.key,
          tag: event.target.tagName, active: document.activeElement?.tagName,
          related: event.relatedTarget?.tagName,
          identifier: event.target.getAttribute?.('flt-semantics-identifier'),
          scrollTop: event.target.scrollTop,
        });
      }, true);
    }
  });
  const tap = async (locator) => {
    const box = await locator.boundingBox();
    assert.ok(box && box.width > 0 && box.height > 0, 'Visible touch target prerequisite');
    const x = Math.round(box.x + box.width / 2);
    const y = Math.round(box.y + box.height / 2);
    if (desktop) await page.mouse.click(x, y);
    else await page.touchscreen.tap(x, y);
  };
  const results = [];
  for (let cycle = 1; cycle <= cycles; cycle++) {
    // A fresh page state gives every cycle an empty note and an unscrolled
    // list; transport, mapping, cubit and widgets all run normally.
    await page.goto(`${base}/#/forward/${id}`);
    if (cycle > 1) await page.reload();
    await page.locator('flt-semantics').first().waitFor({ state: 'attached', timeout: 60000 });
    assert.equal(wasmLoaded, true, 'Serve a fresh --profile --wasm build via run.sh');
    assert.equal(await page.evaluate(() => crossOriginIsolated), true, 'Deployment isolation headers required');
    const checkboxes = page.locator('[flt-semantics-identifier^="forward.recipient.checkbox."]');
    await checkboxes.first().waitFor({ state: 'visible' });
    await page.waitForTimeout(400);
    const names = [];
    for (const checkbox of await checkboxes.all()) {
      if (names.length === picks) break;
      const box = await checkbox.boundingBox();
      if (!box || box.y < 0 || box.y + box.height > page.viewportSize().height - 100) continue;
      names.push(await checkbox.getAttribute('aria-label'));
      await tap(checkbox);
      await page.waitForTimeout(100);
    }
    assert.ok(names.length >= 2, 'Two visible selectable recipients are required');
    const send = page.locator('[flt-semantics-identifier="forward.send_form.submit"]');
    // A wide window has the form beside the list, a phone opens it.
    const openForm = async () => {
      if (await send.count() === 0) {
        await tap(page.locator('[flt-semantics-identifier="forward.submit"]'));
      }
      await send.waitFor({ state: 'visible' });
      await page.waitForTimeout(400);
    };
    await openForm();
    const recipientName = names.at(-1);
    const addNote = page.getByRole('button', {
      name: new RegExp(`^(?:Add a note for |Добавить заметку для )${escaped(recipientName)}$`),
    });
    const editNote = page.getByRole('button', { name: /^(?:Edit|Изменить)$/ });
    const note = page.getByRole('textbox', {
      name: new RegExp(`(?:Add a note for |Добавьте заметку для )${escaped(recipientName)} \\((?:optional|необязательно)\\)`),
    });
    const typed = `note${cycle}tail`;
    await addNote.scrollIntoViewIfNeeded();
    await tap(addNote);
    await note.waitFor({ state: 'attached' });
    // No tap on the field: opening the note must focus it, and the scroll that
    // reveals it must not take the focus away.
    await page.waitForFunction(() => ['INPUT', 'TEXTAREA'].includes(document.activeElement?.tagName));
    await page.keyboard.type(`note${cycle}`, { delay: 30 });
    await page.waitForTimeout(350);
    await page.keyboard.type('tail', { delay: 30 });
    await page.waitForTimeout(400);
    let actual = await note.inputValue();
    if (scenario === 'reopen') {
      await tap(page.getByRole('button', { name: /^(?:Close|Закрыть)$/ }).last());
      await send.waitFor({ state: 'detached' });
      await openForm();
      await tap(editNote);
      await note.waitFor({ state: 'attached' });
      actual = await note.inputValue();
    }
    const trace = await page.evaluate(() => window.noteFocusTrace);
    const result = { scenario, cycle, recipientName, expected: typed, actual, trace };
    results.push(result);
    console.log(JSON.stringify(result));
  }
  const failures = results.filter(({ actual, expected }) => actual !== expected);
  console.log(`${failures.length ? 'FAIL' : 'PASS'} ${scenario}: ${failures.length}/${cycles} cycles lost the note`);
  process.exitCode = failures.length ? 2 : 0;
} catch (error) {
  console.error(error);
  if (page) console.error('Setup diagnostics:', await page.locator('body').innerText());
  // Setup failures never count as evidence of the missing behavior.
  process.exitCode = 1;
} finally {
  try { await deleteRequest?.(); } catch (error) {
    console.error('Request fixture cleanup failed:', error);
    process.exitCode = 1;
  }
  await browser?.close();
}
