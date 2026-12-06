import assert from 'node:assert/strict';
import test from 'node:test';

import { installBrowserFake, renderLanding } from './landing_browser_fake.mjs';

const origin = 'https://tentura.test';
const code = 'I806d29daebbe';
const request = { id: 'B000000000042', title: 'Fix the bike', kind: 'request', lapsed: false };
const pathname = `/invite/${code}`;
const search = `?r=${request.id}`;
const usedInvite = {
  codeStatus: 'consumed',
  callerStatus: 'existing-user',
  suggestedAction: 'consumed',
  inviter: { id: 'U000000000003', displayName: 'Morgan' },
  phantomInvite: true,
};

for (const language of ['en-US', 'ru-RU']) {
  test(`a signed-in viewer sees the closure on a used Request invite (${language})`, async () => {
    const wireInput = process.env.TENTURA_USED_REQUEST_INVITE;
    const wire = wireInput ? JSON.parse(wireInput) : null;
    const link = new URL(wire?.link ?? pathname, origin);
    const title = wire?.title ?? 'Fix the roof';
    const name = wire?.inviterName ?? 'Vadim';
    const english = `${name} invited you to «${title}», but it has already closed.`;
    const russian = `${name} пригласил вас в запрос «${title}», но он уже закрыт.`;
    const card = await renderLanding({
      pathname: link.pathname,
      search: link.search,
      languages: [language],
      preview: wire?.preview ?? {
        ...usedInvite,
        inviter: { displayName: name },
        beacon: { id: request.id, kind: 'request', title, lapsed: true },
      },
    }, `used-closed-request-${language}`);
    const isRussian = language === 'ru-RU';
    const rendered = card.textContent;
    assert.ok(rendered.includes(isRussian ? russian : english), rendered);
    assert.doesNotMatch(rendered, /This invite link is no longer valid|This invite has already been used\.|Это приглашение уже использовано\./u);
    if (isRussian) assert.ok(!rendered.includes(english), rendered);
  });
}

async function openUsedInvite(preview, tag) {
  const requests = [];
  const card = installBrowserFake({
    pathname,
    search,
    fetchResponse: async (url, options) => {
      if (url === '/wasm-preload-manifest.json') return { ok: false, status: 404 };
      requests.push([url, options?.method ?? 'GET', options?.credentials]);
      return { ok: true, status: 200, json: async () => preview };
    },
  });
  const originalUrl = location.href;
  let target;
  location.assign = location.replace = (url) => { target = String(url); };
  await import(`../main.js?${tag}`);
  for (let frame = 0; frame < 50; frame += 1) {
    await new Promise((resolve) => setTimeout(resolve, 5));
    if (target || location.href !== originalUrl || card.children.length) break;
  }
  assert.deepEqual(requests, [[`/api/v2${pathname}/preview${search}`, 'GET', 'include']]);
  return { card, target: target ?? (location.href === originalUrl ? null : location.href) };
}

test('the public landing hands off a used invite only with authorized Request context', async () => {
  const bystander = await openUsedInvite(usedInvite, 'used-request-bystander');
  assert.equal(bystander.target, null);
  assert.match(bystander.card.textContent, /This invite has already been used\./);
  assert.ok(!bystander.card.textContent.includes(request.title));

  const recipient = await openUsedInvite({ ...usedInvite, beacon: request }, 'used-request-recipient');
  assert.ok(recipient.target, 'The landing should hand off the delivered Request to Tentura');
  const app = new URL(recipient.target, origin);
  assert.equal(app.origin, origin);
  assert.equal(app.pathname, '/');
  const route = new URL(app.hash.slice(1), origin);
  // The landing may hand off the invite context or the resolved Request URL.
  // The Flutter router test checks the final screen and its rendered title.
  if (route.pathname === `/accept-invite/${code}`) {
    assert.equal(route.searchParams.get('r'), request.id);
  } else {
    assert.equal(route.pathname, `/beacon/view/${request.id}`);
  }
});
