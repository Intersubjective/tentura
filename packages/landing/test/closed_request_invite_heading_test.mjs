import test from 'node:test';
import assert from 'node:assert/strict';
import { renderLanding } from './landing_browser_fake.mjs';

test('closed Request links lead with the closure notice for every code status', async () => {
  const requestId = 'B000000000042';
  const code = 'I806d29daebbe';
  const closed = 'Morgan invited you to «Help with the garden», but it has already closed.';
  const inviteError = /We couldn[’']t find this invite|This invite (?:isn[’']t available|is unavailable|has already been used)|This invite link is no longer valid|This invite can[’']t be opened/iu;
  const outcomes = [];
  for (const [codeStatus, suggestedAction] of [
    ['invalid', 'invalid'],
    ['consumed', 'consumed'],
    ['available', 'accept-as-new'],
  ]) {
    for (const search of ['', `?r=${requestId}`]) {
      const requests = [];
      const card = await renderLanding({
        pathname: `/invite/${code}`,
        search,
        async fetchResponse(url, options) {
          if (url === '/wasm-preload-manifest.json') return { ok: false, status: 404 };
          requests.push([url, options?.method ?? 'GET']);
          return {
            ok: true,
            json: async () => ({
              codeStatus,
              suggestedAction,
              callerStatus: 'anonymous',
              phantomInvite: true,
              inviter: { id: 'U000000000003', displayName: 'Morgan' },
              beacon: { id: requestId, kind: 'request', lapsed: true, title: 'Help with the garden' },
            }),
          };
        },
      }, `closed-heading-${codeStatus}-${search ? 'scoped' : 'plain'}`);
      assert.deepEqual(requests, [[`/api/v2/invite/${code}/preview${search}`, 'GET']]);
      outcomes.push({
        codeStatus,
        search,
        heading: card.querySelector('h1')?.textContent,
        error: card.textContent.match(inviteError)?.[0] ?? null,
      });
    }
  }

  assert.deepEqual(outcomes, ['invalid', 'consumed', 'available'].flatMap((codeStatus) =>
    ['', `?r=${requestId}`].map((search) => ({ codeStatus, search, heading: closed, error: null })),
  ));
});
