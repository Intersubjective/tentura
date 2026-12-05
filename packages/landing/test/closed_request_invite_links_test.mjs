import test from 'node:test';
import assert from 'node:assert/strict';
import { renderLanding } from './landing_browser_fake.mjs';

const closureNotice = 'Morgan invited you to «Help with the garden», but it has already closed.';
const failureNotice = /We couldn[’']t find this invite\.|This invite isn't available\.|This invite has already been used\./u;
const liveLink = process.env.TENTURA_CLOSED_REQUEST_INVITE_URL;

if (liveLink) {
  test('a signed-out invite fetched from the server names the closed Request', { timeout: 5000 }, async () => {
    const link = new URL(liveLink);
    const code = link.pathname.split('/').at(-1);
    const fetchPreview = globalThis.fetch;
    const requests = [];
    const card = await renderLanding({
      pathname: link.pathname,
      search: link.search,
      fetchResponse: async (url, options) => {
        if (url === '/wasm-preload-manifest.json') return { ok: false, status: 404 };
        const response = await fetchPreview(new URL(url, link), {
          ...options,
          signal: AbortSignal.timeout(2000),
        });
        requests.push([url, options?.method ?? 'GET', options?.credentials, response.status]);
        return response;
      },
    }, 'closed-request-from-server');
    assert.deepEqual(requests, [[`/api/v2/invite/${code}/preview${link.search}`, 'GET', 'include', 200]]);
    assert.deepEqual(observe(card), { closureNotice: true, failureNotice: null });
  });
} else {
  test('signed-out visitors see that a delivered Request has closed on every invite link', async () => {
    const beacon = {
      id: 'B000000000042',
      kind: 'request',
      title: 'Help with the garden',
      lapsed: true,
    };
    const links = [
      ['manual delivery with invalid code', 'invalid', 'invalid'],
      ['manual delivery with available code', 'available', 'accept-as-new'],
      ['manual delivery with consumed code', 'consumed', 'consumed'],
      ['used signup', 'consumed', 'consumed'],
      ['unused', 'available', 'accept-as-new'],
    ];
    const actual = [];
    for (const [index, [link, codeStatus, suggestedAction]] of links.entries()) {
      const card = await renderLanding({
        pathname: '/invite/I806d29daebbe',
        search: `?r=${beacon.id}`,
        preview: {
          codeStatus,
          callerStatus: 'anonymous',
          suggestedAction,
          phantomInvite: true,
          inviter: { id: 'U000000000003', displayName: 'Morgan' },
          beacon,
        },
      }, `closed-request-${index}`);
      actual.push({ link, ...observe(card) });
    }
    assert.deepEqual(actual, links.map(([link]) => ({
      link,
      closureNotice: true,
      failureNotice: null,
    })));
  });
}

function observe(card) {
  return {
    closureNotice: card.textContent.includes(closureNotice),
    failureNotice: card.textContent.match(failureNotice)?.[0] ?? null,
  };
}
