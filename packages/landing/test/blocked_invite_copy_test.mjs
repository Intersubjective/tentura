import assert from 'node:assert/strict';
import test from 'node:test';

import { assertNeutralInviteCopy } from './fixtures/neutral_invite_copy.mjs';
import { landingReplaceTo, renderLanding } from './landing_browser_fake.mjs';

const pathname = '/invite/I806d29daebbe';
const requestId = 'B000000000042';
const blockedPreview = {
  inviter: null,
  codeStatus: 'blocked',
  callerStatus: 'existing-user',
  suggestedAction: 'blocked',
};
const unknownPreview = {
  inviter: null,
  codeStatus: 'invalid',
  callerStatus: 'anonymous',
  suggestedAction: 'invalid',
};
const copyByLocale = {
  en: {
    invite: /\binvit(?:e|ation)\b/i,
    caller: /\b(?:you|your account|this account)\b/i,
    access: /unavailable|not available|isn['’]t available|can['’]t|cannot|unable|no access|don['’]t have access|do not have access|no permission|lack access|not permitted|not allowed|restricted/i,
    forbidden: /(?:couldn|can)['’]t find|cannot find|not found|blocked you|you (?:have |had )?blocked/i,
    blocked: { heading: 'Invite unavailable', body: 'This invite is unavailable to you.' },
    used: 'This invite has already been used.',
    expired: 'This invite has expired.',
  },
  ru: {
    invite: /приглашени/iu,
    caller: /(?:^|\s)(?:вам|вас|вы|ваш\S*|этот аккаунт|этого аккаунта)(?=[\s.,!?:;]|$)/iu,
    access: /недоступ|не доступ|не мож|нельзя|не уда|нет доступа|не смож|ограничен/iu,
    forbidden: /не нашли|не найден|не удалось найти|не можем найти|вас заблокировал|вы заблокировал|заблокировал\S* вас/iu,
    blocked: { heading: 'Приглашение недоступно', body: 'Это приглашение недоступно для вас.' },
    used: 'Это приглашение уже использовано.',
    expired: 'Срок действия этого приглашения истёк.',
  },
};

async function openInvite(language, preview, { signedInReturn = false, visit = 'direct' } = {}) {
  const requests = [];
  const query = new URLSearchParams();
  if (signedInReturn) query.set('signed_in', '1');
  const context = preview.codeStatus === 'blocked' ? `?r=${requestId}` : '';
  if (context) query.set('r', requestId);
  const card = await renderLanding({
    pathname,
    search: query.size ? `?${query}` : '',
    languages: [language],
    // The test-login return belongs to an existing account that has finished
    // onboarding and still carries its signed-in session.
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
  }, `blocked-invite-${language}-${preview.codeStatus}-${visit}`);
  assert.deepEqual(requests, [[`/api/v2${pathname}/preview${context}`, 'include']]);
  assert.equal(landingReplaceTo(card), null);
  return card;
}

function readCopy(card) {
  const heading = card.querySelector('h1');
  const body = card.querySelector('p');
  assert.ok(heading?.isShownIn(card), 'the invite heading is visible');
  assert.ok(body?.isShownIn(card), 'the explanation is visible');
  return { heading: heading.textContent, body: body.textContent };
}

function assertPrivateCopy(card, language) {
  const copy = readCopy(card);
  const { invite, caller, access, forbidden } = copyByLocale[language];
  assert.match(copy.heading, invite);
  assert.doesNotMatch(copy.heading, forbidden);
  assert.doesNotMatch(copy.body, forbidden);
  assert.match(`${copy.heading} ${copy.body}`, access);
  assert.match(copy.body, caller, 'the explanation addresses the signed-in caller');
  assert.doesNotMatch(card.textContent, /Morgan Gardener|Help plant the community garden/);
  return copy;
}

for (const [language, strings] of Object.entries(copyByLocale)) {
  test(`a blocked Request invite keeps its caller-specific explanation in ${language}`, async () => {
    const unknown = readCopy(await openInvite(language, unknownPreview));

    for (const [codeStatus, expected] of [['consumed', strings.used], ['expired', strings.expired]]) {
      const card = await openInvite(language, {
        ...unknownPreview,
        codeStatus,
        suggestedAction: codeStatus,
      });
      assert.equal(readCopy(card).body, expected);
    }

    const blocked = assertPrivateCopy(await openInvite(language, blockedPreview), language);
    assert.deepEqual(blocked, strings.blocked);
    assert.notEqual(blocked.body, unknown.body);
    assertNeutralInviteCopy(language, unknown);
  });
}

test('returning from sign-in keeps the caller-specific invite explanation on the page', async () => {
  const ordinaryOpen = readCopy(await openInvite('en', blockedPreview, { visit: 'before-return' }));
  const signedInReturn = await openInvite('en', blockedPreview, { signedInReturn: true, visit: 'after-sign-in' });
  assert.deepEqual(assertPrivateCopy(signedInReturn, 'en'), ordinaryOpen);
});
