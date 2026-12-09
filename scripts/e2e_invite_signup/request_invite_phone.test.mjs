// The QA mailbox only supplies the magic link. Signup, the profile, and the
// Request are real. Intercept the first profile GET to reproduce interruption.
import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { request as httpRequest } from 'node:http';
import { createRequire } from 'node:module';
import { join } from 'node:path';
import { after, before, test } from 'node:test';
import { parseEnv } from 'node:util';

const require = createRequire(new URL('../e2e_focus/package.json', import.meta.url));
const { chromium } = require('playwright');
const origin = 'https://dev.lvh.me:9443';
const profilePath = '/api/v2/accounts/me/profile';
const emailStartPath = '/api/v2/auth/email/start';
// Use a real local client address for this run's signup POSTs. Shared dev
// traffic through Caddy can exhaust its localhost email-start quota.
const signupAddress = `127.${Array.from(randomBytes(3)).join('.')}`;
const artifacts = process.env.INVITE_SIGNUP_ARTIFACTS;
const stamp = Date.now();
let browser, author, accessToken, qaToken;

async function post(context, path, data, headers) {
  const res = await context.request.post(origin + path, { data, headers, timeout: 8000 });
  assert.equal(res.ok(), true, `${path} returned HTTP ${res.status()}`);
  return res.json();
}

async function graphql(query, variables) {
  const result = await post(author, '/api/v2/graphql', { query, variables }, {
    Authorization: `Bearer ${accessToken}`,
  });
  assert.ok(!result.errors?.length, result.errors?.map(({ message }) => message).join(', '));
  return result.data;
}

before(async () => {
  assert.ok(artifacts, 'Run via scripts/e2e_invite_signup/run.sh');
  qaToken = process.env.QA_AUTH_TOKEN ||
    parseEnv(await readFile(new URL('../../.env', import.meta.url), 'utf8')).QA_AUTH_TOKEN;
  assert.ok(qaToken, 'Configure QA mail capture on the local dev stack');
  browser = await chromium.launch({ channel: 'chrome', args: ['--no-sandbox'] });
  author = await browser.newContext({ ignoreHTTPSErrors: true });
  await post(author, '/api/v2/auth/email/test-login', {
    email: process.env.INVITE_SIGNUP_AUTHOR_EMAIL || 'agent-1782689243-19095@test.tentura.local',
  });
  ({ access_token: accessToken } = await post(author, '/api/v2/session/access-token', {}));
  assert.ok(accessToken, 'Author session is authenticated');
});

after(async () => {
  await browser?.close();
});

async function requestInvite(title) {
  const { beaconCreate: { id } } = await graphql(
    'mutation Create($title: String!) { beaconCreate(title: $title, description: "Help with the bike", kind: 0, forwardPolicy: 1) { id } }',
    { title },
  );
  const { phantomCreate: person } = await graphql('mutation { phantomCreate(name: "QA invite phone") }');
  await graphql(
    'mutation Forward($id: String!, $person: String!) { beaconForwardToPhantom(beaconId: $id, phantomId: $person, note: "Phone QA") }',
    { id, person },
  );
  const { phantomInviteEnsure: code } = await graphql(
    'mutation Invite($person: String!) { phantomInviteEnsure(id: $person) }',
    { person },
  );
  return { id, code };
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

for (const [lang, heading] of [
  ['en', 'Welcome to Tentura'],
  ['ru', 'Добро пожаловать в Tentura'],
]) {
  test(`Request invite signup on a phone resumes after a busy profile and hands off in ${lang}`, { timeout: 45000 }, async (t) => {
    const title = `QA phone Request ${lang} ${stamp}`;
    const { id, code } = await requestInvite(title);
    const context = await browser.newContext({
      ignoreHTTPSErrors: true,
      viewport: { width: 375, height: 667 },
      locale: lang,
      serviceWorkers: 'block',
    });
    t.after(() => context.close());
    const page = await context.newPage();
    page.setDefaultTimeout(7500);
    const email = `invite-phone-${lang}-${stamp}@test.tentura.local`;
    await page.goto(`${origin}/invite/${code}?r=${id}&lang=${lang}`);
    await page.getByText(title, { exact: true }).waitFor();
    await page.locator('#email-signin').fill(email);
    await page.route(origin + emailStartPath, forwardEmailStart, { times: 1 });
    const emailStarted = page.waitForResponse((response) =>
      new URL(response.url()).pathname === emailStartPath &&
      response.request().method() === 'POST');
    await page.locator('form').filter({ has: page.locator('#email-signin') })
      .locator('button[type=submit]').click();
    assert.equal((await emailStarted).ok(), true, 'Landing requested a magic link');
    const magicLink = await capturedMagicLink(context, email);
    // Do not surface magic-link URLs from Playwright navigation errors.
    try {
      await page.goto(magicLink);
    } catch {
      assert.fail('The browser could not open the QA magic-link confirmation form');
    }

    let profileReads = 0;
    const profileRoute = `**${profilePath}`;
    await page.route(profileRoute, async (route) => {
      if (route.request().method() === 'GET' && ++profileReads === 1) {
        return route.fulfill({ status: 503, headers: { 'Retry-After': '1' } });
      }
      return route.continue();
    });

    const signedIn = page.waitForResponse((response) => {
      const url = new URL(response.url());
      return url.pathname === `/invite/${code}` && url.searchParams.get('signed_in') === '1';
    });
    await page.locator('button[type=submit]').click();
    const returnUrl = (await signedIn).url();
    assert.equal(new URL(returnUrl).searchParams.get('new'), '1', 'A new account was created');
    const name = page.locator('#display-name');
    await name.waitFor({ timeout: 5500 }).catch((error) => {
      if (error.name !== 'TimeoutError') throw error;
    });
    const recovery = { reads: profileReads, nameStep: await name.isVisible() };

    // Still exercise and capture the rest of the real signup on a red baseline.
    // The final assertion uses the first landing, before this manual revisit.
    if (!recovery.nameStep) {
      t.diagnostic('The return skipped the name step; revisiting it to verify the rest of signup');
      await page.unroute(profileRoute);
      await page.goto(returnUrl);
    }
    await name.waitFor();
    assert.equal(await page.locator('html').getAttribute('lang'), lang);
    assert.deepEqual(page.viewportSize(), { width: 375, height: 667 });
    await page.getByRole('heading', { name: heading, exact: true }).waitFor();
    await page.screenshot({ path: join(artifacts, `request-invite-name-${lang}.png`) });
    await name.fill('Anna K.');
    await page.locator('input[value=no]').check();
    await page.locator('.signup-form button[type=submit]').click();
    await page.locator('.pager button.btn-primary').click();
    await page.locator('.pager button.btn-primary').click();

    const requestContext = await page.evaluate(() =>
      JSON.parse(sessionStorage.getItem('tentura_post_join_beacon')));
    const continueLink = page.locator('.pager a.btn-primary');
    await continueLink.waitFor();
    await page.screenshot({ path: join(artifacts, `request-invite-handoff-${lang}.png`) });
    const productNavigation = page.waitForURL((url) => url.origin === origin && url.pathname === '/');
    await continueLink.click();
    await productNavigation;

    assert.deepEqual({
      ...recovery,
      requestId: requestContext?.id,
      requestTitle: requestContext?.title,
    }, {
      reads: 2,
      nameStep: true,
      requestId: id,
      requestTitle: title,
    }, 'The first signed-in return recovers automatically and delivers the Request context');
  });
}
