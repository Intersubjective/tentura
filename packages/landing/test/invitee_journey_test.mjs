// The invitee's side of a Request link on the landing page, in English and
// Russian: who invited them and to what, how they sign up or accept without
// any AI assistant, and that dead links (expired, deleted) offer no way in.
import assert from 'node:assert/strict';
import test from 'node:test';

import { assertNeutralInviteCopy } from './fixtures/neutral_invite_copy.mjs';
import { landingReplaceTo, renderLanding } from './landing_browser_fake.mjs';

const origin = 'https://tentura.test';
const code = 'I0b13a0000001';
const requestId = 'B0b13a0000001';
const inviter = { id: 'U0b13a0000001', displayName: 'Rowan Organiser' };
const beacon = {
  id: requestId,
  kind: 'request',
  title: 'Repaint the community hall',
  description: 'Bring rollers on Sunday.',
  lapsed: false,
};
const anonymous = {
  codeStatus: 'available',
  callerStatus: 'anonymous',
  suggestedAction: 'accept-as-new',
  inviter,
  beacon,
};
const existing = {
  ...anonymous,
  callerStatus: 'existing-user',
  suggestedAction: 'accept-as-existing',
};
const dead = (codeStatus) => ({
  codeStatus,
  callerStatus: 'anonymous',
  suggestedAction: codeStatus,
  inviter: null,
});

const labels = {
  en: {
    google: 'Continue with Google',
    accept: 'Open Tentura to accept',
    expired: {
      heading: 'This invite link is no longer valid',
      body: 'This invite has expired.',
    },
  },
  ru: {
    google: 'Продолжить через Google',
    accept: 'Открыть Tentura и принять',
    expired: {
      heading: 'Эта ссылка-приглашение больше не действует',
      body: 'Срок действия этого приглашения истёк.',
    },
  },
};
const assistantWords = /assistant|ассистент|\bAI\b|(?<![А-Яа-яЁё])ИИ(?![А-Яа-яЁё])|\bMCP\b/u;

async function openRequestLink(language, preview, tag) {
  const requests = [];
  const card = await renderLanding({
    pathname: `/invite/${code}`,
    search: `?r=${requestId}`,
    languages: [language],
    fetchResponse: async (url) => {
      if (url === '/wasm-preload-manifest.json') return { ok: false, status: 404 };
      requests.push(new URL(url, origin));
      return { ok: true, status: 200, json: async () => preview };
    },
  }, `invitee-journey-${tag}-${language}`);
  const previews = requests.filter((url) => url.pathname === `/api/v2/invite/${code}/preview`);
  assert.equal(previews.length, 1);
  assert.equal(previews[0].searchParams.get('r'), requestId);
  assert.equal(landingReplaceTo(card), null);
  return card;
}

function visible(card, tag, label) {
  return card.querySelectorAll(tag).filter(
    (node) => node.textContent === label && node.isShownIn(card),
  );
}

/** Everything the page shows outside its standing footer links. */
function journeyText(card) {
  const footer = card.querySelector('footer');
  const footerText = footer?.textContent ?? '';
  return card.textContent.replace(footerText, '');
}

function assertNoWayIn(card, language) {
  const { google, accept } = labels[language];
  assert.deepEqual(visible(card, 'a', google), [], 'no sign-up on a dead link');
  assert.deepEqual(visible(card, 'button', google), []);
  assert.deepEqual(visible(card, 'a', accept), [], 'no accept on a dead link');
  assert.deepEqual(
    card.querySelectorAll('input').filter(
      (node) => node.isShownIn(card) && node.getAttribute('type') === 'email',
    ),
    [],
    'no email sign-up field on a dead link',
  );
  assert.doesNotMatch(card.textContent, /Rowan Organiser|Repaint the community hall/);
}

for (const language of ['en', 'ru']) {
  test(`a signed-out visitor sees the inviter and the Request, and can sign up without an assistant (${language})`, async () => {
    const card = await openRequestLink(language, anonymous, 'anonymous');
    const text = journeyText(card);
    assert.match(text, /Rowan Organiser/);
    assert.match(text, /Repaint the community hall/);
    assert.doesNotMatch(text, assistantWords, 'joining never asks for an AI assistant');

    const [google] = visible(card, 'a', labels[language].google);
    assert.ok(google, 'the sign-up choice is shown');
    // Sign-up carries this invite and comes back to this Request, whatever
    // the parameters are called.
    const start = new URL(google.getAttribute('href'), origin);
    const carried = [...start.searchParams.values()];
    assert.ok(carried.includes(code), 'sign-up redeems this invite');
    const comesBack = carried
      .filter((value) => /^https?:|^\//.test(value))
      .map((value) => new URL(value, origin))
      .find((url) => url.pathname === `/invite/${code}`);
    assert.ok(comesBack, 'sign-up returns to this invite');
    assert.ok(
      [...comesBack.searchParams.values()].includes(requestId),
      'sign-up returns to the Request',
    );
  });

  test(`a signed-in visitor is sent to accept the same Request in the app (${language})`, async () => {
    const card = await openRequestLink(language, existing, 'existing');
    const text = journeyText(card);
    assert.match(text, /Rowan Organiser/);
    assert.match(text, /Repaint the community hall/);
    assert.doesNotMatch(text, assistantWords);
    const [accept] = visible(card, 'a', labels[language].accept);
    assert.ok(accept, 'the accept choice is shown');
    const href = new URL(accept.getAttribute('href'), origin);
    const route = new URL(href.hash.slice(1), origin);
    assert.equal(route.pathname, `/accept-invite/${code}`);
    assert.equal(route.searchParams.get('r'), requestId);
  });

  test(`an expired Request link explains it has expired and offers no way in (${language})`, async () => {
    const card = await openRequestLink(language, dead('expired'), 'expired');
    const heading = card.querySelector('h1');
    const body = card.querySelector('p');
    assert.deepEqual(
      { heading: heading?.textContent, body: body?.textContent },
      labels[language].expired,
    );
    assertNoWayIn(card, language);
  });

  test(`a Request link the inviter deleted shows the neutral unavailable page and offers no way in (${language})`, async () => {
    const card = await openRequestLink(language, dead('invalid'), 'deleted');
    assertNeutralInviteCopy(language, {
      heading: card.querySelector('h1').textContent,
      body: card.querySelector('p').textContent,
    });
    assertNoWayIn(card, language);
  });
}
