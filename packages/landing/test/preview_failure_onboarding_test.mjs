import assert from 'node:assert/strict';
import test from 'node:test';

import { installBrowserFake } from './landing_browser_fake.mjs';

const pathname = '/invite/I806d29daebbe';

async function openInvite(tag, { previewOk, onboardingDone = false, search = '?signed_in=1' }) {
  const card = installBrowserFake({
    pathname,
    search,
    fetchResponse: async (url) => {
      if (url === '/wasm-preload-manifest.json') return { ok: false, status: 404 };
      if (String(url).includes('/accounts/me/profile')) {
        return {
          ok: true,
          status: 200,
          json: async () => ({ id: 'U1', displayName: 'New member' }),
        };
      }
      if (String(url).includes('/preview')) {
        return previewOk
          ? { ok: true, status: 200, json: async () => ({ codeStatus: 'available', callerStatus: 'new-user' }) }
          : { ok: false, status: 500, json: async () => ({}) };
      }
      return { ok: false, status: 404 };
    },
  });
  if (onboardingDone) sessionStorage.setItem('tentura_post_signup_done', '1');
  await import(`../main.js?${tag}`);
  for (let frame = 0; frame < 50; frame += 1) {
    await new Promise((resolve) => setTimeout(resolve, 5));
    if (card.children.length) break;
  }
  return card;
}

test('a failed invite preview does not block name onboarding for a signed-in return', async () => {
  const card = await openInvite('preview-500-onboarding', { previewOk: false });
  assert.doesNotMatch(card.textContent, /Something went wrong/);
  assert.match(card.textContent, /name/i);
});

test('a failed invite preview still shows the error without onboarding', async () => {
  const card = await openInvite('preview-500-error', { previewOk: false, onboardingDone: true });
  assert.match(card.textContent, /Something went wrong/);
});
