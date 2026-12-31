import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { createRequire } from 'node:module';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import { renderLanding } from './landing_browser_fake.mjs';

const config = { googleEnabled: true, telegramEnabled: true, qaTestLogin: true };
const preview = {
  codeStatus: 'available', callerStatus: 'anonymous', suggestedAction: 'accept-as-new',
  inviter: { id: 'U1', displayName: 'Нина' },
};

for (const pathname of ['/', '/invite/Iabc123']) {
  test(`Google precedes both email forms in reading and tab order on ${pathname}`, async () => {
    const card = await renderLanding({ pathname, preview, config }, `order-${pathname}`);
    const controls = [];
    card.walk(node => {
      if (['INPUT', 'A'].includes(node.tagName) && node.isShownIn(card)) controls.push(node);
    });
    const google = controls.findIndex(node => node.getAttribute('href')?.includes('/google/start'));
    assert.notEqual(google, -1);
    for (const id of ['email-signin', 'email-qa-test-login']) {
      assert.ok(controls.findIndex(node => node.getAttribute('id') === id) > google, id);
    }
  });
}

// The landing itself has no npm dependencies. Reuse the optional browser suite's
// installation (or NODE_PATH) for geometry, not a DOM fake's idea of a viewport.
const require = createRequire(new URL('../../../scripts/e2e_mention/package.json', import.meta.url));
let chromium;
try {
  ({ chromium } = require('playwright-core'));
} catch (error) {
  if (error.code !== 'MODULE_NOT_FOUND') throw error;
}

const executablePath = process.env.CHROME_EXECUTABLE_PATH || chromium?.executablePath();
test('Google fits on entry; the whole sign-in and invite flow fits at 375×667', {
  skip: (!chromium || !existsSync(executablePath)) && 'Requires Playwright and Chrome',
}, async t => {
  // The Dart test runner nests TMPDIR deeply enough to exceed the Linux
  // Unix socket path limit for Chrome's SingletonSocket. Keep its temporary
  // socket short; Playwright still owns the profile in the test workspace.
  const browser = await chromium.launch({
    executablePath,
    env: process.platform === 'linux' ? { ...process.env, TMPDIR: '/tmp' } : undefined,
  });
  t.after(() => browser.close());
  const page = await browser.newPage({ serviceWorkers: 'block' });
  await page.route('**/*', route => {
    const { host, pathname } = new URL(route.request().url());
    if (host !== 'landing.test') return route.abort();
    if (pathname.endsWith('/preview')) {
      return route.fulfill({ json: { ...preview, beacon: {
        id: 'B1', kind: 'request', title: 'Link'.repeat(20), snippet: 'https://example.org/' + 'a'.repeat(210),
        description: 'Full Request details. '.repeat(240),
      } } });
    }
    const file = pathname.replace(/^\/(invite\/)?/, '');
    if (file === 'config.local.js') {
      return route.fulfill({ contentType: 'application/javascript', body: `window.TENTURA=${JSON.stringify(config)}` });
    }
    if (file === 'tentura-icon-192.png') return route.fulfill({ path: fileURLToPath(new URL('../../client/web/tentura-icon-192.png', import.meta.url)) });
    if (!file || file === 'Iabc123') return route.fulfill({ path: fileURLToPath(new URL('../index.html', import.meta.url)) });
    if (!/^(\w+\.js|styles\.css|images\/[\w-]+\.svg|fonts\/[\w-]+\.ttf)$/.test(file)) return route.abort();
    return route.fulfill({ path: fileURLToPath(new URL('../' + file, import.meta.url)) });
  });
  for (const lang of ['ru', 'en']) {
    for (const path of ['/', '/invite/Iabc123']) {
      await page.goto(`https://landing.test${path}?lang=${lang}`);
      await page.locator('a[href*="/google/start"]').waitFor();
      await page.evaluate(() => document.fonts.ready);
      for (const [width, height] of [
        [320, 568], [375, 667], [390, 844], [768, 1024], [1440, 900], [1440, 700],
      ]) {
        await page.setViewportSize({ width, height });
        await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
        const failures = await page.evaluate(() => {
          window.scrollTo(0, 0);
          const errors = [];
          if (document.documentElement.scrollWidth > innerWidth) errors.push('horizontal overflow');
          if ([...document.images].some(img => !img.naturalWidth)) errors.push('broken artwork');
          if (innerWidth === 375 && location.pathname === '/') {
            for (const selector of ['a[href*="/telegram/start"]', '.email-auth button', '#invite-entry', '.invite-entry button']) {
              if (document.querySelector(selector).getBoundingClientRect().bottom > innerHeight) errors.push(selector);
            }
          }
          for (const el of document.querySelectorAll('.btn, .input, .hint-link')) {
            if (!el.getClientRects().length) continue;
            const y = el.getBoundingClientRect().top + scrollY;
            if (el.href?.includes('/google/start') && y + el.offsetHeight > innerHeight) {
              errors.push('Google below fold');
            }
            window.scrollTo(0, y - innerHeight / 2);
            const b = el.getBoundingClientRect();
            if (b.left < 0 || b.right > innerWidth || b.top < 0 || b.bottom > innerHeight) {
              errors.push(el.id || el.textContent);
            }
          }
          return errors;
        });
        assert.deepEqual(failures, [], `${lang} ${path} ${width}×${height}: ${failures}`);
      }
      if (path !== '/') {
        await page.click('.beacon-expand');
        for (const [width, height] of [[1440, 700], [375, 667]]) {
          await page.setViewportSize({ width, height });
          await page.evaluate(() => window.scrollTo(0, 0));
          await page.waitForFunction(() =>
            document.querySelector('a[href*="/google/start"]').getBoundingClientRect().bottom <= innerHeight);
        }
        await page.click('[aria-controls="signin-options"]');
        assert.ok(await page.locator('#signin-options a[href*="/google/start"]:focus').count());
      }
    }
  }

  // Use real DOM events, focus, history, form state and provider URLs.
  await page.goto('https://landing.test/invite/Iabc123?r=B1&lang=en');
  await page.click('.email-auth button');
  assert.equal(await page.locator('#email-signin-error').innerText(), 'Please enter your email.');
  await page.fill('#email-signin', 'reader@example.org');
  await page.click('[aria-controls="signin-options"]');
  await page.click('summary');
  await page.click('.languages [lang=ru]');
  assert.equal(await page.locator('html').getAttribute('lang'), 'ru');
  assert.equal(await page.locator('.lang').getAttribute('open'), null);
  assert.equal(await page.locator('.languages [lang=ru]').getAttribute('aria-pressed'), 'true');
  assert.equal(await page.locator('summary:focus').count(), 1);
  assert.equal(await page.locator('#email-signin-error').innerText(), 'Введите адрес электронной почты.');
  assert.match(await page.locator('h1').innerText(), /Нина приглашает/);
  assert.equal(await page.locator('h2').innerText(), 'Вход');
  assert.equal(await page.inputValue('#email-signin'), 'reader@example.org');
  assert.equal(new URL(page.url()).searchParams.get('r'), 'B1');
  assert.equal(new URL(page.url()).searchParams.get('lang'), 'ru');
  for (const provider of ['google', 'telegram']) {
    const href = await page.locator(`a[href*="/${provider}/start"]`).getAttribute('href');
    assert.match(decodeURIComponent(href), /lang=ru/);
  }
  await page.click('summary');
  await page.keyboard.press('Escape');
  assert.equal(await page.locator('.lang').getAttribute('open'), null);
  await page.click('summary');
  await page.click('.languages [lang=en]');
  assert.equal(await page.locator('html').getAttribute('lang'), 'en');
  assert.match(await page.locator('h1').innerText(), /invited you/);
  assert.equal(await page.inputValue('#email-signin'), 'reader@example.org');
});
