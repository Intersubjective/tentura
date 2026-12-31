// The invitee's side of a Request link on the real landing page, in a phone
// browser (375x667) in English and Russian, with no AI assistant anywhere:
//
// - a signed-out visitor sees who invited them and the Request, signs up by
//   email through the landing (the QA mailbox only supplies the magic link),
//   and leaves the landing for the app with the Request in hand;
// - a signed-in account sees the same and is offered to accept in the app;
// - an expired link and a link the inviter deleted show the unavailable
//   message and no way in.
//
// Afterwards the new account holds no assistant grant. The in-app half (the
// Accept Invite screen, Questions on the Request) runs in
// packages/client/integration_test/invitee_journey_web_test.dart.
//
// Run: scripts/run_with_test_cleanup.sh scripts/e2e_invite_signup/run.sh \
//        scripts/e2e_invite_signup/invitee_journey_landing.test.mjs
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { request as httpRequest } from 'node:http';
import { createRequire } from 'node:module';
import { join } from 'node:path';
import { after, before, test } from 'node:test';
import { parseEnv } from 'node:util';

const require = createRequire(new URL('../e2e_focus/package.json', import.meta.url));
const { chromium } = require('playwright');
const neutralCopy = JSON.parse(await readFile(
  new URL('../../packages/landing/test/fixtures/neutral_invite_copy.json', import.meta.url),
  'utf8',
));

const origin = 'https://dev.lvh.me:9443';
const emailStartPath = '/api/v2/auth/email/start';
const signupAddress = `127.${Array.from(randomBytes(3)).join('.')}`;
const artifacts = process.env.INVITE_SIGNUP_ARTIFACTS;
const stamp = Date.now();
const assistantWords = /assistant|ассистент|\bAI\b|(?<![А-Яа-яЁё])ИИ(?![А-Яа-яЁё])|\bMCP\b/u;
const copy = {
  en: {
    google: 'Continue with Google',
    accept: 'Open Tentura to accept',
    expired: 'This invite link is no longer valid',
  },
  ru: {
    google: 'Продолжить через Google',
    accept: 'Открыть Tentura и принять',
    expired: 'Эта ссылка-приглашение больше не действует',
  },
};
// Synthetic accounts with the names a real inviter and member chose. The
// landing never shows the placeholder "New member" name, so the accounts in
// this journey set theirs through the profile endpoint the landing uses.
const authorName = 'Rowan Organiser';
const memberName = 'Sam Neighbour';
let browser, author, authorToken, qaToken, dbEnv;

async function post(context, path, data, headers) {
  const res = await context.request.post(origin + path, { data, headers, timeout: 8000 });
  assert.equal(res.ok(), true, `${path} returned HTTP ${res.status()}`);
  return res.json();
}

async function graphql(context, token, query, variables) {
  const result = await post(context, '/api/v2/graphql', { query, variables }, {
    Authorization: `Bearer ${token}`,
  });
  assert.ok(!result.errors?.length, result.errors?.map(({ message }) => message).join(', '));
  return result.data;
}

async function signIn(context, email, displayName) {
  await post(context, '/api/v2/auth/email/test-login', { email });
  const { access_token: token } = await post(context, '/api/v2/session/access-token', {});
  assert.ok(token, `${email} is signed in`);
  if (displayName) {
    const named = await context.request.patch(`${origin}/api/v2/accounts/me/profile`, {
      data: { displayName },
      headers: { Authorization: `Bearer ${token}` },
      timeout: 8000,
    });
    assert.equal(named.ok(), true, `profile PATCH returned HTTP ${named.status()}`);
  }
  return token;
}

/**
 * Test setup only: the database the API reads. scripts/run-server-local.sh
 * takes POSTGRES_* from the environment first and from .env otherwise, so
 * this does the same, over TCP, without naming a container.
 */
function sql(query) {
  const value = (key) => process.env[key] || dbEnv[key];
  const r = spawnSync(
    'psql',
    ['-v', 'ON_ERROR_STOP=1', '-tAq', '-c', query],
    {
      encoding: 'utf8',
      env: {
        ...process.env,
        PGHOST: value('POSTGRES_HOST'),
        PGPORT: value('POSTGRES_PORT'),
        PGDATABASE: value('POSTGRES_DBNAME'),
        PGUSER: value('POSTGRES_USERNAME'),
        PGPASSWORD: value('POSTGRES_PASSWORD'),
      },
    },
  );
  assert.equal(r.status, 0, `psql failed: ${r.stderr || r.stdout}`);
  return (r.stdout || '').trim();
}

before(async () => {
  assert.ok(artifacts, 'Run via scripts/e2e_invite_signup/run.sh');
  dbEnv = parseEnv(await readFile(new URL('../../.env', import.meta.url), 'utf8'));
  qaToken = process.env.QA_AUTH_TOKEN || dbEnv.QA_AUTH_TOKEN;
  assert.ok(qaToken, 'Configure QA mail capture on the local dev stack');
  browser = await chromium.launch({ channel: 'chrome', args: ['--no-sandbox'] });
  author = await browser.newContext({ ignoreHTTPSErrors: true });
  authorToken = await signIn(
    author,
    `invitee-journey-author-${stamp}@test.tentura.local`,
    authorName,
  );
});

after(async () => {
  await browser?.close();
});

/** A published Request and a Request invitation for it, as the app makes them. */
async function requestLink(title) {
  const { beaconCreate: { id } } = await graphql(author, authorToken,
    'mutation Create($title: String!) { beaconCreate(title: $title, description: "Bring rollers on Sunday", kind: 0, forwardPolicy: 1) { id } }',
    { title },
  );
  const { invitationCreate: { id: code } } = await graphql(author, authorToken,
    'mutation Invite($beacon: String!) { invitationCreate(addresseeName: "Guest", beaconId: $beacon) { id } }',
    { beacon: id },
  );
  return { id, code };
}

async function phone(lang) {
  const context = await browser.newContext({
    ignoreHTTPSErrors: true,
    viewport: { width: 375, height: 667 },
    locale: lang,
    serviceWorkers: 'block',
  });
  const page = await context.newPage();
  page.setDefaultTimeout(7500);
  return { context, page };
}

async function openLanding(page, { id, code }, lang) {
  await page.goto(`${origin}/invite/${code}?r=${id}&lang=${lang}`);
  assert.equal(await page.locator('html').getAttribute('lang'), lang);
  assert.deepEqual(page.viewportSize(), { width: 375, height: 667 });
}

/** Text the visitor can see, outside the standing footer links. */
async function shownText(page) {
  return page.evaluate(() => {
    const footer = document.querySelector('footer');
    const text = document.body.innerText;
    return footer ? text.replace(footer.innerText, '') : text;
  });
}

async function forwardEmailStart(route) {
  const signup = route.request();
  const response = await new Promise((resolve, reject) => {
    const upstream = httpRequest({
      hostname: '127.0.0.1',
      port: 2080,
      localAddress: signupAddress,
      method: signup.method(),
      path: emailStartPath,
      headers: signup.headers(),
    }, (reply) => {
      const chunks = [];
      reply.on('data', (chunk) => chunks.push(chunk));
      reply.once('error', reject);
      reply.once('end', () => resolve({
        status: reply.statusCode,
        contentType: reply.headers['content-type'],
        body: Buffer.concat(chunks),
      }));
    });
    upstream.once('error', reject);
    upstream.setTimeout(8000, () => upstream.destroy(new Error('Email signup request timed out')));
    upstream.end(signup.postDataBuffer());
  });
  await route.fulfill(response);
}

async function capturedMagicLink(context, email) {
  for (let attempt = 0; attempt < 20; attempt++) {
    const response = await context.request.get(`${origin}/_qa/latest-email`, {
      params: { email },
      headers: { Authorization: `Bearer ${qaToken}` },
      timeout: 3000,
    });
    assert.equal(response.ok(), true, `QA mailbox returned HTTP ${response.status()}`);
    const captured = await response.json();
    if (captured.found) {
      const verify = new URL(captured.verifyUrl);
      return origin + verify.pathname + verify.search;
    }
    await new Promise((resolve) => setTimeout(resolve, 200));
  }
  assert.fail('The QA mailbox did not capture the magic link');
}

async function assertNoWayIn(page, lang) {
  const { google, accept } = copy[lang];
  assert.equal(await page.getByText(google, { exact: true }).isVisible(), false, 'no sign-up');
  assert.equal(await page.getByText(accept, { exact: true }).isVisible(), false, 'no accept');
  assert.equal(await page.locator('#email-signin').isVisible(), false, 'no email sign-up');
  const text = await shownText(page);
  assert.ok(!text.includes(authorName), 'a dead link does not name the inviter');
}

for (const lang of ['en', 'ru']) {
  test(`a signed-out visitor sees the inviter and the Request, signs up by email without an assistant and reaches the app with the Request (${lang})`, { timeout: 45000 }, async (t) => {
    const title = `QA invitee journey ${lang} ${stamp}`;
    const link = await requestLink(title);
    const { context, page } = await phone(lang);
    t.after(() => context.close());

    await openLanding(page, link, lang);
    await page.getByText(title, { exact: true }).waitFor();
    assert.match(await shownText(page), new RegExp(authorName), 'the landing names the inviter');
    assert.doesNotMatch(await shownText(page), assistantWords, 'joining never asks for an AI assistant');
    await page.screenshot({ path: join(artifacts, `invitee-landing-${lang}.png`) });

    const email = `invitee-journey-${lang}-${stamp}@test.tentura.local`;
    await page.locator('#email-signin').fill(email);
    await page.route(origin + emailStartPath, forwardEmailStart, { times: 1 });
    const emailStarted = page.waitForResponse((response) =>
      new URL(response.url()).pathname === emailStartPath &&
      response.request().method() === 'POST');
    await page.locator('form').filter({ has: page.locator('#email-signin') })
      .locator('button[type=submit]').click();
    assert.equal((await emailStarted).ok(), true, 'Landing requested a magic link');
    const magicLink = await capturedMagicLink(context, email);
    try {
      await page.goto(magicLink);
    } catch {
      assert.fail('The browser could not open the QA magic-link confirmation form');
    }
    const signedIn = page.waitForURL((url) =>
      url.pathname === `/invite/${link.code}` && url.searchParams.get('signed_in') === '1');
    await page.locator('button[type=submit]').click();
    await signedIn;

    const name = page.locator('#display-name');
    await name.waitFor();
    await name.fill('Invitee Journey');
    await page.locator('input[value=no]').check();
    await page.locator('.signup-form button[type=submit]').click();
    await page.locator('.pager button.btn-primary').click();
    await page.locator('.pager button.btn-primary').click();
    assert.doesNotMatch(await shownText(page), assistantWords, 'onboarding to the Request needs no assistant');

    const handoff = await page.evaluate(() =>
      JSON.parse(sessionStorage.getItem('tentura_post_join_beacon')));
    const continueLink = page.locator('.pager a.btn-primary');
    await continueLink.waitFor();
    await page.screenshot({ path: join(artifacts, `invitee-handoff-${lang}.png`) });
    const product = page.waitForURL((url) => url.origin === origin && url.pathname === '/');
    await continueLink.click();
    await product;
    assert.deepEqual(
      { id: handoff?.id, title: handoff?.title },
      { id: link.id, title },
      'the app opens on the Request the link was for',
    );

    const token = await signIn(context, email);
    const { myAgentGrants } = await graphql(context, token, 'query { myAgentGrants { id } }');
    assert.deepEqual(myAgentGrants, [], 'the invitee joined without any AI assistant');
  });

  test(`a signed-in visitor sees the inviter and the Request and is offered to accept it in the app (${lang})`, { timeout: 30000 }, async (t) => {
    const title = `QA invitee existing ${lang} ${stamp}`;
    const link = await requestLink(title);
    const { context, page } = await phone(lang);
    t.after(() => context.close());
    await signIn(context, `invitee-existing-${lang}-${stamp}@test.tentura.local`, memberName);

    await openLanding(page, link, lang);
    await page.getByText(title, { exact: true }).waitFor();
    assert.match(await shownText(page), new RegExp(authorName), 'the landing names the inviter');
    assert.doesNotMatch(await shownText(page), assistantWords);
    const accept = page.getByText(copy[lang].accept, { exact: true });
    await accept.waitFor();
    const target = new URL(await accept.getAttribute('href'), origin);
    const route = target.hash ? new URL(target.hash.slice(1), origin) : target;
    assert.match(route.pathname, new RegExp(`/${link.code}$`), 'accept opens this invite in the app');
    assert.ok(route.search.includes(link.id), 'accept keeps the Request');
  });

  test(`an expired Request link says it is no longer valid and offers no way in (${lang})`, { timeout: 30000 }, async (t) => {
    const link = await requestLink(`QA invitee expired ${lang} ${stamp}`);
    const { invitationTtlHours: ttl } = await graphql(author, authorToken, 'query { invitationTtlHours }');
    assert.match(link.code, /^[A-Za-z0-9]+$/, 'a plain invitation id');
    assert.ok(Number.isInteger(ttl), 'the server reports its invitation TTL');
    assert.equal(
      sql(`UPDATE public.invitation SET created_at = now() - interval '${ttl + 24} hours' WHERE id = '${link.code}' RETURNING id`),
      link.code,
      'the invitation is backdated in the database the API reads',
    );
    const { context, page } = await phone(lang);
    t.after(() => context.close());

    await openLanding(page, link, lang);
    await page.getByText(copy[lang].expired, { exact: true }).waitFor();
    await assertNoWayIn(page, lang);
  });

  test(`a Request link the inviter deleted shows the unavailable message and offers no way in (${lang})`, { timeout: 30000 }, async (t) => {
    const title = `QA invitee deleted ${lang} ${stamp}`;
    const link = await requestLink(title);
    const { invitationDelete } = await graphql(author, authorToken,
      'mutation Delete($id: String!) { invitationDelete(id: $id) }',
      { id: link.code },
    );
    assert.equal(invitationDelete, true);
    const { context, page } = await phone(lang);
    t.after(() => context.close());

    await openLanding(page, link, lang);
    await page.getByText(neutralCopy[lang], { exact: true }).waitFor();
    await assertNoWayIn(page, lang);
    assert.ok(!(await shownText(page)).includes(title), 'a deleted link does not show the Request');
  });
}

const onboardingOffer = 'Bring your network to Tentura';

// Keep this document-level check outside flutter drive: reloading its page
// would unload the integration_test isolate. Use the same real mail and
// landing journey as the invite tests above, not a seeded client flag.
for (const kind of ['basic', 'Request']) {
  test(`onboarding follows ${kind} invite context and stays dismissed on browser reload`,
    { timeout: 50000 }, async (t) => {
      const title = `QA onboarding after invite ${stamp}`;
      const link = kind === 'Request' ? await requestLink(title) : null;
      const code = link?.code ?? (await graphql(author, authorToken,
        'mutation { invitationCreate(addresseeName: "Guest") { id } }',
      )).invitationCreate.id;
      const { context, page } = await phone('en');
      t.after(() => context.close());
      if (link) {
        await openLanding(page, link, 'en');
      } else {
        await page.goto(`${origin}/invite/${code}?lang=en`);
      }
      if (link) {
        await page.getByText(title, { exact: true }).waitFor();
      } else {
        // Basic signup redeems the personal invite on the landing; unlike a
        // Request it has no detail screen in the app after the handoff.
        await page.getByRole('heading', { name: `${authorName} invited you to Tentura`, exact: true }).waitFor();
        assert.equal(await page.getByText(onboardingOffer, { exact: true }).count(), 0);
      }
      assert.doesNotMatch(await shownText(page), assistantWords);

      const email = `onboarding-after-${kind.toLowerCase()}-${stamp}@test.tentura.local`;
      await page.locator('#email-signin').fill(email);
      await page.route(origin + emailStartPath, forwardEmailStart, { times: 1 });
      const emailStarted = page.waitForResponse((response) =>
        new URL(response.url()).pathname === emailStartPath &&
        response.request().method() === 'POST');
      await page.locator('form').filter({ has: page.locator('#email-signin') })
        .locator('button[type=submit]').click();
      assert.equal((await emailStarted).ok(), true);
      await page.goto(await capturedMagicLink(context, email));
      const signedIn = page.waitForURL((url) => url.searchParams.get('new') === '1');
      await page.locator('button[type=submit]').click();
      await signedIn;
      await page.locator('#display-name').fill('Onboarding Invitee');
      await page.locator('input[value=no]').check();
      await page.locator('.signup-form button[type=submit]').click();
      await page.locator('.pager button.btn-primary').click();
      await page.locator('.pager button.btn-primary').click();
      if (!link) {
        await page.getByText(/You joined by a personal invite.*already in your network/).waitFor();
        assert.equal(await page.getByText(onboardingOffer, { exact: true }).count(), 0,
          'the basic invite confirmation precedes onboarding');
      }
      assert.doesNotMatch(await shownText(page), assistantWords);
      const bootErrors = [];
      page.on('pageerror', (error) => bootErrors.push(error.message));
      page.on('response', (response) => {
        const path = new URL(response.url()).pathname;
        if (response.status() >= 400 && /flutter|dart\.|app-assets/.test(path)) {
          bootErrors.push(`${response.status()} ${path}`);
        }
      });
      await page.locator('.pager a.btn-primary').click();
      try {
        await enableAppSemantics(page);
      } catch (error) {
        t.diagnostic(`App did not boot: ${bootErrors.join('; ') || 'no browser errors reported'}`);
        throw error;
      }

      if (link) {
        try {
          await semanticLabel(page, title).first().waitFor();
        } catch (error) {
          t.diagnostic(`Request handoff reached ${new URL(page.url()).hash || 'the root'}`);
          t.diagnostic((await page.locator('flutter-view').first().ariaSnapshot()).slice(0, 1500));
          throw error;
        }
        await assert.rejects(
          semanticLabel(page, onboardingOffer).first().waitFor({ state: 'visible', timeout: 1000 }),
          { name: 'TimeoutError' },
          'the Request is shown before any onboarding offer',
        );
        // Web Back can go back to the landing from a cold start; the app's
        // own Back button returns to the Home tab under the Request.
        await page.getByRole('button', { name: 'Back', exact: true }).click();
        // The forwarded Request fills Activity. ShellBannerSlot only offers
        // onboarding on empty tabs, such as this new member's own Requests.
        await page.getByRole('heading', { name: 'Activity', exact: true }).waitFor();
        await page.getByRole('tabpanel').getByRole('group', { name: title }).waitFor();
        assert.equal(await semanticLabel(page, onboardingOffer).count(), 0);
        await page.getByRole('button', { name: /^Requests Tab/ }).click();
      }
      await semanticLabel(page, 'Activity').first().waitFor();
      await semanticLabel(page, onboardingOffer).first().waitFor({ timeout: 10000 });
      await page.getByRole('button', { name: /^(Later|Not now)$/i }).click();
      await semanticLabel(page, onboardingOffer).first().waitFor({ state: 'hidden' });

      const oldDocument = await page.evaluate(() => performance.timeOrigin);
      await page.reload();
      await enableAppSemantics(page);
      await semanticLabel(page, 'Activity').first().waitFor();
      // Check dismissal on the same empty tab, not just anywhere in Home.
      await page.getByRole('button', { name: 'Create request', exact: true }).waitFor();
      assert.ok(await page.evaluate(() => performance.timeOrigin) > oldDocument);
      // Remain negative for a bounded window after Home is interactive,
      // rather than checking once while the async banner is still loading.
      await assert.rejects(
        semanticLabel(page, onboardingOffer).first().waitFor({ state: 'visible', timeout: 2000 }),
        { name: 'TimeoutError' },
        'a new browser document still does not offer dismissed onboarding',
      );
    });
}

function semanticLabel(page, label) {
  return page.locator('flt-semantics').filter({ hasText: label })
    .or(page.locator(`flt-semantics[aria-label*=${JSON.stringify(label)}]`));
}

async function enableAppSemantics(page) {
  await page.locator('flutter-view').first().waitFor({ state: 'attached', timeout: 12000 });
  if (await page.locator('flt-semantics').count() === 0) {
    // The placeholder is deliberately parked off-screen, so a pointer click
    // cannot reach it; a dispatched click enables semantics like a screen reader.
    await page.locator('flt-semantics-placeholder').first()
      .dispatchEvent('click', {}, { timeout: 5000 });
  }
  await page.locator('flt-semantics').first().waitFor({ state: 'attached' });
}
