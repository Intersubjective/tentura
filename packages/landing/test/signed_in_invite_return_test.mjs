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

const availableInvite = {
  ...usedInvite,
  codeStatus: 'available',
  suggestedAction: 'accept-as-existing',
  beacon: { ...request, lapsed: false },
};
const profileUrl = '/api/v2/accounts/me/profile';
const previewUrl = `/api/v2${pathname}/preview?r=${request.id}`;
const inviteCode = pathname.split('/').at(-1);

function busy(retryAfter) {
  return new Response(null, {
    status: 503,
    headers: retryAfter === undefined ? {} : { 'Retry-After': retryAfter },
  });
}

async function renderRequestInvite(t, {
  lang = 'en',
  signedInReturn = false,
  previews = [Response.json(availableInvite)],
  profiles = [new Response(null, { status: 401 })],
} = {}) {
  const calls = [];
  const previewWaits = [];
  let previewCalls = 0;
  let profileCalls = 0;
  let waitingForPreviewRetry = false;
  const realSetTimeout = globalThis.setTimeout;
  // Record the requested backoff and immediately advance its timer. Even a
  // regression that schedules 120 seconds cannot keep this test running.
  t.mock.method(globalThis, 'setTimeout', (callback, delay, ...args) => {
    if (waitingForPreviewRetry) previewWaits.push(delay);
    return realSetTimeout(callback, 0, ...args);
  });
  const card = installBrowserFake({
    pathname,
    search: `?r=${request.id}&lang=${lang}` +
      (signedInReturn ? `&code=${inviteCode}&signed_in=1` : ''),
    fetchResponse: async (url, init) => {
      if (url === '/wasm-preload-manifest.json') return new Response(null, { status: 404 });
      const method = init?.method ?? 'GET';
      calls.push([method, url]);
      if (url === profileUrl && method === 'PATCH') {
        return Response.json({ id: 'U1', displayName: 'Anna K.' });
      }
      if (url === profileUrl && method === 'GET') {
        return profiles[profileCalls++] ?? new Response(null, { status: 500 });
      }
      if (url === previewUrl && method === 'GET') {
        const response = previews[previewCalls++] ?? new Response(null, { status: 500 });
        waitingForPreviewRetry = previewCalls === 1 && response.status === 503;
        return response;
      }
      throw new Error(`Unexpected request: ${method} ${url}`);
    },
  });
  await import(`../main.js?${encodeURIComponent(t.name)}`);
  for (let frame = 0; frame < 50 && !card.children.length && !landingReplaceTo(card); frame += 1) {
    await new Promise((resolve) => realSetTimeout(resolve, 5));
  }
  return { card, calls, previewWaits };
}

for (const [retryAfter, expectedWait] of [
  ['1', 1000],
  ['120', 5000],
  [undefined, 1000],
  ['invalid', 1000],
]) {
  test(`invite preview recovery renders the Request after one retry with Retry-After ${retryAfter ?? 'absent'}`, { timeout: 6000 }, async (t) => {
    const { card, calls, previewWaits } = await renderRequestInvite(t, {
      previews: [busy(retryAfter), Response.json(availableInvite)],
    });
    assert.deepEqual({
      reads: calls.filter(([, url]) => url === previewUrl),
      wait: previewWaits.reduce((total, delay) => total + delay, 0),
      title: card.querySelector('.beacon-title')?.textContent,
      heading: card.querySelector('h1')?.textContent,
    }, {
      reads: [['GET', previewUrl], ['GET', previewUrl]],
      wait: expectedWait,
      title: request.title,
      heading: 'Morgan shared a request with you',
    });
  });
}

for (const [lang, heading, body] of [
  ['en', 'Something went wrong', 'Please try opening this link again.'],
  ['ru', 'Что-то пошло не так', 'Попробуйте открыть эту ссылку ещё раз.'],
]) {
  test(`invite preview recovery stops after two busy responses and shows the existing ${lang} error`, { timeout: 6000 }, async (t) => {
    const { card, calls } = await renderRequestInvite(t, {
      lang,
      previews: [busy('1'), busy('1')],
    });
    assert.equal(document.documentElement.lang, lang);
    assert.equal(card.querySelector('h1')?.textContent, heading);
    assert.equal(card.querySelector('p')?.textContent, body);
    assert.deepEqual(
      calls.filter(([, url]) => url === previewUrl),
      [['GET', previewUrl], ['GET', previewUrl]],
    );
  });
}

test('invite preview recovery leaves other HTTP failures on the existing error screen', { timeout: 6000 }, async (t) => {
  const { card, calls } = await renderRequestInvite(t, {
    previews: [new Response(null, { status: 500 }), Response.json(availableInvite)],
  });
  assert.equal(card.querySelector('h1')?.textContent, 'Something went wrong');
  assert.deepEqual(calls.filter(([, url]) => url === previewUrl), [['GET', previewUrl]]);
});

test('a signed-in invite return recovers the name step and carries the Request into Tentura', { timeout: 6000 }, async (t) => {
  const { card, calls } = await renderRequestInvite(t, {
    signedInReturn: true,
    profiles: [busy('1'), Response.json({ id: 'U1', displayName: 'New member' })],
  });
  assert.deepEqual({
    profileReads: calls.filter(([, url]) => url === profileUrl),
    showsNameStep: Boolean(card.querySelector('#display-name')),
  }, {
    profileReads: [['GET', profileUrl], ['GET', profileUrl]],
    showsNameStep: true,
  });

  card.querySelector('#display-name').value = 'Anna K.';
  card.querySelectorAll('input').find((input) => input.getAttribute('value') === 'no').checked = true;
  const form = card.querySelector('form');
  await Promise.all(form.listeners.submit.map((submit) => submit({ preventDefault() {} })));

  const continueLink = card.querySelector('a');
  assert.ok(continueLink?.isShownIn(card), 'the name step offers a visible handoff');
  continueLink.click();
  const handoff = new URL(landingReplaceTo(card) ?? continueLink.getAttribute('href'), origin);
  const [route, query] = handoff.hash.split('?');
  assert.equal(handoff.origin, origin);
  assert.equal(route, `#/accept-invite/${inviteCode}`);
  assert.equal(new URLSearchParams(query).get('r'), request.id);
  assert.ok(calls.every(([, url]) => !url.includes('/accept-as-existing')));
  assert.deepEqual(calls.filter(([method]) => method !== 'GET'), [['PATCH', profileUrl]]);
});
