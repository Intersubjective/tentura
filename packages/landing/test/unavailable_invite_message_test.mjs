import assert from 'node:assert/strict';
import test from 'node:test';

import { assertNeutralInviteCopy } from './fixtures/neutral_invite_copy.mjs';
import { landingReplaceTo, renderLanding } from './landing_browser_fake.mjs';

const invalidPreview = {
  codeStatus: 'invalid',
  callerStatus: 'anonymous',
  suggestedAction: 'invalid',
  inviter: null,
};

async function openInvite(code, language, preview, { signedInReturn = false } = {}) {
  const pathname = `/invite/${code}`;
  const requests = [];
  const card = await renderLanding({
    pathname,
    search: signedInReturn ? '?signed_in=1' : '',
    languages: [language],
    storage: signedInReturn ? {
      getItem: (key) => key === 'tentura_post_signup_done' ? '1' : null,
      setItem() {},
      removeItem() {},
    } : undefined,
    fetchResponse: async (url, options) => {
      if (url === '/wasm-preload-manifest.json') return { ok: false, status: 404 };
      requests.push([url, options.credentials]);
      return { ok: true, status: 200, json: async () => preview };
    },
  }, `plain-invite-${code}-${language}-${preview.callerStatus}-${signedInReturn}`);
  assert.deepEqual(requests, [[`/api/v2${pathname}/preview`, 'include']]);
  assert.equal(landingReplaceTo(card), null);
  return card;
}

function copy(card) {
  const heading = card.querySelector('h1');
  const body = card.querySelector('p');
  assert.ok(heading?.isShownIn(card), 'the invite heading is visible');
  assert.ok(body?.isShownIn(card), 'the invite explanation is visible');
  return {
    heading: heading.textContent,
    body: body.textContent,
  };
}

for (const language of ['en', 'ru']) {
  for (const [callerStatus, visitor] of [
    ['anonymous', 'an anonymous visitor'],
    ['existing-user', 'a signed-in visitor'],
  ]) {
    test(`plain invite failures show the same neutral page to ${visitor} in ${language}`, async () => {
      const preview = { ...invalidPreview, callerStatus };
      const rendered = [];
      // Neither direction of a block can be distinguished from an unknown
      // code at the preview boundary.
      const codes = {
        inviterBlockedCaller: 'I806d29daebbe',
        callerBlockedInviter: 'I806d29daebbd',
        unknown: 'I806d29daebbf',
      };
      for (const code of Object.values(codes)) {
        const card = await openInvite(code, language, preview);
        assert.doesNotMatch(card.textContent, /Morgan Gardener|Help plant the community garden/);
        assert.ok(document.title.trim(), 'the invite page has a title');
        rendered.push({ ...copy(card), title: document.title });
      }
      const [inviterBlockedCaller, callerBlockedInviter, unknown] = rendered;
      assert.deepEqual(inviterBlockedCaller, unknown);
      assert.deepEqual(callerBlockedInviter, unknown);
      assertNeutralInviteCopy(language, unknown);
    });
  }

  test(`returning from sign-in keeps the neutral plain invite copy in ${language}`, async () => {
    const preview = { ...invalidPreview, callerStatus: 'existing-user' };
    const code = 'I806d29daebc0';
    const direct = copy(await openInvite(code, language, preview));
    const returned = copy(await openInvite(code, language, preview, { signedInReturn: true }));
    assert.deepEqual(returned, direct);
    assertNeutralInviteCopy(language, returned);
  });
}

for (const [language, heading, used, expired] of [
  ['en', 'This invite link is no longer valid', 'This invite has already been used.', 'This invite has expired.'],
  ['ru', 'Эта ссылка-приглашение больше не действует', 'Это приглашение уже использовано.', 'Срок действия этого приглашения истёк.'],
]) {
  test(`used and expired invites explain why they cannot be opened in ${language}`, async () => {
    for (const [code, codeStatus, body] of [
      ['I806d29daeb01', 'consumed', used],
      ['I806d29daeb02', 'expired', expired],
    ]) {
      const card = await openInvite(code, language, {
        ...invalidPreview,
        codeStatus,
        suggestedAction: codeStatus,
      });
      assert.deepEqual(copy(card), { heading, body }, codeStatus);
    }
  });
}
