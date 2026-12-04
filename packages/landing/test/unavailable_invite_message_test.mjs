import assert from 'node:assert/strict';
import test from 'node:test';

import { renderLanding } from './landing_browser_fake.mjs';

const invalidPreview = {
  codeStatus: 'invalid',
  callerStatus: 'anonymous',
  suggestedAction: 'invalid',
  inviter: null,
};

async function openInvite(code, language, preview) {
  const pathname = `/invite/${code}`;
  const requests = [];
  const card = await renderLanding({
    pathname,
    languages: [language],
    fetchResponse: async (url, options) => {
      if (url === '/wasm-preload-manifest.json') return { ok: false, status: 404 };
      requests.push([url, options.credentials]);
      return { ok: true, status: 200, json: async () => preview };
    },
  }, `${code}-${language}`);
  assert.deepEqual(requests, [[`/api/v2${pathname}/preview`, 'include']]);
  return card;
}

function copy(card) {
  return {
    heading: card.querySelector('h1')?.textContent,
    body: card.querySelector('p')?.textContent,
  };
}

for (const [language, heading, body] of [
  ['en', "This invite can't be opened", /^(?:We couldn['’]t find this invite\.)$/],
  ['ru', 'Это приглашение не удалось открыть', /^Мы не нашли это приглашение\.$/],
]) {
  test(`unavailable invite copy is neutral in ${language}`, async () => {
    // The preview endpoint returns this same wire payload for either block
    // direction and for an unknown code.
    const blocked = copy(await openInvite('I806d29daebbe', language, invalidPreview));
    const reverseBlock = copy(await openInvite('I806d29daebbd', language, invalidPreview));
    const unknown = copy(await openInvite('I806d29daebbf', language, invalidPreview));
    assert.deepEqual(blocked, unknown);
    assert.deepEqual(reverseBlock, unknown);
    assert.match(unknown.body, body);
    assert.equal(unknown.heading, heading);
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
