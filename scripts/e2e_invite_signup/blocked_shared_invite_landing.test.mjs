// Run against the local QA stack via bash scripts/e2e_invite_signup/run.sh.
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { createRequire } from 'node:module';
import test from 'node:test';
import { setTimeout as delay } from 'node:timers/promises';

const require = createRequire(new URL('../e2e_focus/package.json', import.meta.url));
const { chromium } = require('playwright');
const origin = 'https://dev.lvh.me:9443';
const phone = { width: 375, height: 667 };

async function json(response, operation) {
  assert.ok(response.ok(), `${operation} returned HTTP ${response.status()}`);
  return response.json();
}

async function signIn(context, email, displayName) {
  const login = await context.request.post('/api/v2/auth/email/test-login', {
    data: { email }, timeout: 8000,
  });
  assert.equal((await json(login, 'QA sign-in')).ok, true);

  // Use the browser context's real session cookie, not an injected bearer for
  // the landing. A chosen name keeps an existing visitor out of onboarding.
  const profile = await context.request.patch('/api/v2/accounts/me/profile', {
    data: { displayName }, timeout: 8000,
  });
  const { id } = await json(profile, 'Set signed-in profile');
  assert.ok(id, 'QA sign-in established a session for this account');
  return id;
}

async function graphql(context, token, query, variables) {
  const response = await context.request.post('/api/v2/graphql', {
    headers: { Authorization: `Bearer ${token}` },
    data: { query, variables },
    timeout: 8000,
  });
  const result = await json(response, 'GraphQL');
  assert.ok(!result.errors?.length, result.errors?.map(({ message }) => message).join(', '));
  return result.data;
}

test('only opening a shared Request invite while signed in as the blocked visitor lapses the owner’s forward',
  { timeout: 90000 }, async (t) => {
    const browser = await chromium.launch({ channel: 'chrome', args: ['--no-sandbox'] });
    t.after(() => browser.close());
    const newContext = () => browser.newContext({
      baseURL: origin, ignoreHTTPSErrors: true, viewport: phone, locale: 'ru', serviceWorkers: 'block',
    });
    const run = randomUUID().slice(0, 12);
    const owner = await newContext();
    const blocked = await newContext();
    const unrelated = await newContext();
    const anonymous = await newContext();
    const ownerId = await signIn(owner, `forward-owner-${run}@test.tentura.local`, 'Garden Organiser');
    const blockedId = await signIn(blocked, `forward-blocked-${run}@test.tentura.local`, 'Blocked Visitor');
    const unrelatedId = await signIn(unrelated, `forward-other-${run}@test.tentura.local`, 'Other Visitor');
    assert.equal(new Set([ownerId, blockedId, unrelatedId]).size, 3);

    const session = await owner.request.post('/api/v2/session/access-token', { data: {}, timeout: 8000 });
    const { access_token: token } = await json(session, 'Owner access token');
    assert.ok(token);
    const asOwner = (query, variables) => graphql(owner, token, query, variables);

    const title = `Garden tools ${run}`;
    const description = 'Bring a spade on Sunday';
    const name = 'Garden Volunteer';
    const { beaconCreate: { id: beaconId } } = await asOwner(`
      mutation Create($title: String!, $description: String!) {
        beaconCreate(title: $title, description: $description, kind: 0, forwardPolicy: 1) { id }
      }`, { title, description });
    const { phantomCreate: phantomId } = await asOwner(
      'mutation Placeholder($name: String!) { phantomCreate(name: $name) }', { name });
    const { beaconForwardToPhantom: sharedPath } = await asOwner(`
      mutation Share($beaconId: String!, $phantomId: String!) {
        beaconForwardToPhantom(beaconId: $beaconId, phantomId: $phantomId)
      }`, { beaconId, phantomId });
    const link = new URL(sharedPath, origin);
    assert.match(link.pathname, /^\/invite\/[^/]+$/);
    assert.equal(link.searchParams.get('r'), beaconId);
    link.searchParams.set('lang', 'ru');

    const { userBlock } = await asOwner('mutation Block($id: String!) { userBlock(objectId: $id) }',
      { id: blockedId });
    assert.equal(userBlock, true);

    // Read the same projection as the owner's Forwards list; do not infer a
    // lapse from the blocked preview or from the HTTP method the landing uses.
    async function forwards() {
      const { beaconPendingForwards } = await asOwner(`
        query Forwards($beaconId: String!) {
          beaconPendingForwards(beaconId: $beaconId) {
            id phantomId displayName state isAccount mergeId
          }
        }`, { beaconId });
      return beaconPendingForwards;
    }
    const pending = await forwards();
    assert.equal(pending.length, 1);
    assert.equal(pending[0].phantomId, phantomId);
    assert.equal(pending[0].state, 'pending', 'blocking alone leaves the unlinked forward pending');

    async function openLanding(context) {
      const page = await context.newPage();
      page.setDefaultTimeout(7500);
      const response = await page.goto(link.href, { timeout: 10000 });
      assert.ok(response?.ok(), 'the shared link serves the web landing');
      return page;
    }

    const openingWindowMs = 5000;
    async function expectUnchangedAfterOpening(context, visitor) {
      const page = await openLanding(context);
      // Make sure this was a real invite preview, not just the static shell.
      await page.getByText(title, { exact: true }).waitFor();
      const deadline = Date.now() + openingWindowMs;
      do {
        assert.deepEqual(await forwards(), pending, `${visitor} leaves the forward unchanged`);
        if (Date.now() >= deadline) break;
        await delay(200);
      } while (true);
      await page.close();
    }

    await expectUnchangedAfterOpening(anonymous, 'an anonymous opening');
    await expectUnchangedAfterOpening(unrelated, 'an unrelated signed-in opening');

    // Opening the page alone must record the blocked recipient's visit. Do not
    // click the landing CTA or open the app route, which can lapse it independently.
    await openLanding(blocked);
    const deadline = Date.now() + openingWindowMs;
    let rows = await forwards();
    while (rows.some((row) => row.id === pending[0].id && row.state === 'pending') && Date.now() < deadline) {
      await delay(200);
      rows = await forwards();
    }
    const states = rows.filter((row) => row.phantomId === phantomId).map((row) => row.state);
    assert.deepEqual(states, ['lapsed'], 'opening the landing as the blocked visitor lapses the owner’s forward');
  });
