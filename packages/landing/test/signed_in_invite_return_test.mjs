import assert from 'node:assert/strict';
import test from 'node:test';

import { assertNeutralInviteCopy } from './fixtures/neutral_invite_copy.mjs';
import { installBrowserFake, landingReplaceTo } from './landing_browser_fake.mjs';

const origin = 'https://tentura.test';
const pathname = '/invite/I806d29daebbe';
const request = { id: 'B000000000042', title: 'Fix the bike', kind: 'request' };
const usedInvite = {
  codeStatus: 'consumed',
  callerStatus: 'existing-user',
  suggestedAction: 'consumed',
  inviter: { id: 'U000000000003', displayName: 'Morgan' },
  phantomInvite: true,
};

async function openInvite(tag, {
  beacon, preview = usedInvite, signedInReturn = true, lang,
} = {}) {
  const query = new URLSearchParams();
  if (signedInReturn) query.set('signed_in', '1');
  if (beacon) query.set('r', beacon.id);
  if (lang) query.set('lang', lang);
  const search = query.size ? `?${query}` : '';
  const requests = [];
  const card = installBrowserFake({
    pathname,
    search,
    fetchResponse: async (url) => {
      if (url === '/wasm-preload-manifest.json') return { ok: false, status: 404 };
      requests.push(url);
      return {
        ok: true,
        status: 200,
        json: async () => beacon ? { ...preview, beacon } : preview,
      };
    },
  });
  const originalUrl = location.href;
  let assigned;
  location.assign = (url) => { assigned = String(url); };
  const destination = () => landingReplaceTo(card) ?? assigned
    ?? (location.href === originalUrl ? null : location.href);
  sessionStorage.setItem('tentura_post_signup_done', '1');

  await import(`../main.js?${tag}`);
  for (let frame = 0; frame < 50; frame += 1) {
    await new Promise((resolve) => setTimeout(resolve, 5));
    if (destination() || card.children.length) break;
  }
  const previewSearch = beacon ? `?r=${beacon.id}` : '';
  assert.deepEqual(requests, [`/api/v2${pathname}/preview${previewSearch}`]);
  return { card, destination };
}

function assertInviteErrorAbsent(card) {
  assert.doesNotMatch(
    card.textContent,
    /This invite link is no longer valid|This invite has already been used\./,
  );
}

function assertOpensHome({ card, destination }) {
  assertInviteErrorAbsent(card);
  let target = destination();
  if (!target) {
    const action = card.querySelectorAll('.btn-primary')
      .find((node) => !node.disabled && node.isShownIn(card));
    assert.ok(action, 'the signed-in card offers a visible primary action');
    action.click();
    target = destination() ?? action.getAttribute('href');
  }
  assert.ok(target, 'the landing or its primary action opens Tentura');
  const app = new URL(target, origin);
  assert.equal(app.origin, origin);
  assert.equal(app.pathname, '/');
  assert.doesNotMatch(app.hash, /\/beacon\/view\//);
}

test('returning from sign-in without a delivered Request opens Tentura home', async () => {
  assertOpensHome(await openInvite('signed-in-no-request'));
});

test('returning from sign-in after the delivered Request closes opens Tentura home', async () => {
  assertOpensHome(await openInvite('signed-in-closed-request', {
    beacon: { ...request, lapsed: true },
  }));
});

test('returning from sign-in replaces the invite URL with the delivered open Request', async () => {
  const { card } = await openInvite('signed-in-open-request', {
    beacon: { ...request, lapsed: false },
  });
  assertInviteErrorAbsent(card);
  const target = landingReplaceTo(card);
  assert.ok(target, 'the landing replaces the invite URL');
  const app = new URL(target, origin);
  assert.equal(app.origin, origin);
  assert.equal(app.pathname, '/');
  assert.equal(app.hash, `#/beacon/view/${request.id}`);
});

test('opening a bare used invite link shows the used-invite message and stays on the page', async () => {
  const { card, destination } = await openInvite('bare-used-invite', {
    signedInReturn: false,
  });
  assert.match(card.textContent, /This invite has already been used\./);
  assert.equal(destination(), null);
});

// The API deliberately gives a blocked caller the same preview as an unknown
// code, without the inviter or Request. Keep their messages identical too.
for (const [lang, heading, title] of [
  ['en', "This invite can't be opened", 'Invite unavailable — Tentura'],
  ['ru', 'Это приглашение не удалось открыть', 'Приглашение недоступно — Tentura'],
]) {
  test(`an unavailable invite shows neutral copy in ${lang}`, async () => {
    const { card, destination } = await openInvite(`unavailable-${lang}`, {
      lang,
      signedInReturn: false,
      preview: {
        inviter: null,
        codeStatus: 'invalid',
        callerStatus: 'anonymous',
        suggestedAction: 'invalid',
      },
    });
    assert.equal(card.querySelector('h1').textContent, heading);
    assert.equal(document.title, title);
    assertNeutralInviteCopy(lang, {
      heading: card.querySelector('h1').textContent,
      body: card.querySelector('p').textContent,
    });
    assert.equal(destination(), null);
  });
}
