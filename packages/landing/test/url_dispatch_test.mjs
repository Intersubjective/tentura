import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

import { inviterDisplayName } from '../onboarding.js';
import { renderLanding } from './landing_browser_fake.mjs';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const mainJs = readFileSync(join(root, 'main.js'), 'utf8');
const authJs = readFileSync(join(root, 'auth.js'), 'utf8');

test('existing-user CTA targets hash accept-invite route', () => {
  assert.match(mainJs, /function openAcceptInviteUrl\(code\)/);
  assert.match(mainJs, /appHashUrl\(`\/accept-invite\/\$\{encodeURIComponent\(code\)\}`\)/);
  assert.match(mainJs, /ctaOpenAcceptInvite/);
});

test('anonymous render does not offer generic open-app CTA or seed signup', () => {
  const anonymousBlock = mainJs.slice(
    mainJs.indexOf('function renderAnonymous'),
    mainJs.indexOf('function render(p)'),
  );
  assert.doesNotMatch(anonymousBlock, /ctaOpenApp\('Open the app'\)/);
  assert.doesNotMatch(mainJs, /signUpWithSeed/);
  assert.doesNotMatch(mainJs, /renderSignupForm/);
  assert.doesNotMatch(mainJs, /I'm new — sign up/);
});

test('anonymous render surfaces email and Google auth directly, seed link behind the existing-account toggle', () => {
  const anonymousBlock = mainJs.slice(
    mainJs.indexOf('function renderAnonymous'),
    mainJs.indexOf('function render(p)'),
  );
  assert.match(anonymousBlock, /renderInviteAuthOptions\(code\)/);
  assert.match(anonymousBlock, /createSignInReveal\(code/);
});

/** The Google links an anonymous visitor can see on an invite page. */
async function visibleGoogleLinks(tag) {
  const card = await renderLanding(
    {
      pathname: '/invite/Iabc123',
      preview: {
        codeStatus: 'available',
        callerStatus: 'anonymous',
        suggestedAction: 'accept-as-new',
        inviter: { id: 'U1', displayName: 'Morgan' },
      },
    },
    tag,
  );
  return card
    .querySelectorAll('a')
    .filter((a) => a.textContent === 'Continue with Google' && a.isShownIn(card))
    .map((a) => new URL(a.getAttribute('href')));
}

test('Google CTA uses full same-origin returnTo for invite', async () => {
  const [link] = await visibleGoogleLinks('url-dispatch-google-return');
  const returnTo = new URL(link.searchParams.get('returnTo'));
  assert.equal(returnTo.origin, 'https://tentura.test');
  assert.equal(returnTo.pathname, '/invite/Iabc123');
  assert.equal(
    returnTo.searchParams.get('auth_attempt_id'),
    link.searchParams.get('auth_attempt_id'),
  );
});

test('renderNoInvite shows sign-in expanded by default', () => {
  const block = mainJs.slice(
    mainJs.indexOf('function renderNoInvite'),
    mainJs.indexOf('async function main'),
  );
  assert.match(block, /setState\('no-invite'\)/);
  assert.match(block, /renderInviteEntryForm/);
  assert.match(block, /createSignInReveal\('', \{/);
  assert.match(block, /expandedByDefault: true/);
  assert.doesNotMatch(block, /hideOnReveal: \[inviteIntro, inviteForm\]/);
  assert.match(block, /signInBlock,\n  \];/);
  assert.doesNotMatch(block, /renderInviteAuthOptions\(''\)/);
  assert.doesNotMatch(block, /cta_open_app_no_invite/);
});

test('createSignInReveal uses buildSignInOptionItems with Sign in label', () => {
  const block = mainJs.slice(
    mainJs.indexOf('function buildSignInOptionItems'),
    mainJs.indexOf('function createSignInReveal'),
  );
  assert.match(block, /'Sign in'/);
  assert.match(block, /renderEmailMagicLinkForm/);
  assert.match(block, /ctaRecoverSeed\(inviteCode\)/);
});

test('createSignInReveal offers invite-mode undo', () => {
  const block = mainJs.slice(
    mainJs.indexOf('function createSignInReveal'),
    mainJs.indexOf('// Email, Google, and seed recovery for invite pages.'),
  );
  assert.match(block, /Have an invite link\?/);
  assert.match(block, /track\('cta_invite_mode'\)/);
  assert.match(block, /for \(const node of hideOnReveal\) node\.hidden = false/);
});

test('renderInvalid keeps the invite code in the recovery entry field', async () => {
  const card = await renderLanding(
    {
      pathname: '/invite/BADCODE123',
      preview: {
        codeStatus: 'invalid',
        callerStatus: 'anonymous',
        suggestedAction: 'invalid',
      },
    },
    'url-dispatch-invalid-prefill',
  );
  assert.equal(card.querySelector('#invite-entry')?.value, 'BADCODE123');
  assert.equal(card.querySelector('h1')?.textContent, "This invite can't be opened");
  assert.match(card.textContent, /Try another invite/i);
});

test('own-invite page offers a copy-link button', () => {
  const block = mainJs.slice(
    mainJs.indexOf('function renderIsInviter'),
    mainJs.indexOf('function renderAlreadyFriends'),
  );
  assert.match(block, /Copy invite link/);
  assert.match(block, /navigator\.clipboard\.writeText\(location\.href\)/);
  assert.match(block, /cta_copy_own_invite/);
});

test('email magic link shows in-page check-your-email confirmation', () => {
  const block = mainJs.slice(
    mainJs.indexOf('function renderEmailMagicLinkForm'),
    mainJs.indexOf('function renderInviteEntryForm'),
  );
  assert.match(block, /Check your email/);
  assert.match(block, /Link sent — check your email/);
  assert.match(block, /successEl\.scrollIntoView/);
  assert.match(block, /novalidate: ''/);
  assert.doesNotMatch(block, /submit\.hidden = true/);
});

test('inviterName hides email-derived display names', () => {
  assert.equal(inviterDisplayName('agent 3c4703tb'), 'A friend');
  assert.equal(inviterDisplayName('Nina'), 'Nina');
  assert.equal(inviterDisplayName('  '), 'Someone');
  assert.match(mainJs, /inviterDisplayName\(p\.inviter\?\.displayName\)/);
});

// #660 review: an invite from a brand-new member read "New member shared".
test('inviterName maps the server placeholder New member to A friend', () => {
  assert.equal(inviterDisplayName('New member'), 'A friend');
  assert.equal(inviterDisplayName(' New member '), 'A friend');
  assert.equal(inviterDisplayName('New member Anna'), 'New member Anna');
});

test('main redirects invite URLs with trailing dash', () => {
  assert.match(mainJs, /parseInviteCodeRaw/);
  assert.match(mainJs, /location\.replace\(next\)/);
});

test('renderNoInvite aligns title and heading with sign-in mode', () => {
  const block = mainJs.slice(
    mainJs.indexOf('function renderNoInvite'),
    mainJs.indexOf('async function main'),
  );
  assert.match(block, /onSignInModeChange: applyLandingMode/);
  assert.match(block, /Sign in — Tentura/);
  assert.match(block, /Sign in to Tentura/);
  assert.match(block, /applyLandingMode\(true\)/);
});

test('renderNoInvite shows Open Tentura when signed_in=1', () => {
  const block = mainJs.slice(
    mainJs.indexOf('function renderNoInvite'),
    mainJs.indexOf('async function main'),
  );
  assert.match(block, /isSignedInReturn\(\)/);
  assert.match(block, /ctaOpenApp\(\)/);
});

test('invite auth options include email and Google; the seed link lives behind the toggle', async () => {
  const links = await visibleGoogleLinks('url-dispatch-google-options');
  assert.equal(links.length, 1);
  assert.equal(links[0].searchParams.get('invite'), 'Iabc123');
  const block = mainJs.slice(
    mainJs.indexOf('function renderInviteAuthOptions'),
    mainJs.indexOf('function renderEmailMagicLinkForm'),
  );
  assert.match(block, /renderEmailMagicLinkForm/);
  assert.match(block, /if \(env\.inApp\)/);
  assert.match(block, /ctaOpenInBrowser/);
  assert.doesNotMatch(block, /ctaRecoverSeed/);
});

test('appRecoverUrl carries invite query and recover-seed hash route', () => {
  assert.match(mainJs, /function appRecoverUrl\(inviteCode\)/);
  assert.match(mainJs, /new URL\('\/recover', location\.origin\)/);
  assert.match(mainJs, /url\.hash = '\/recover-seed'/);
  assert.match(mainJs, /url\.searchParams\.set\('auth_attempt_id', attemptId\)/);
  assert.match(mainJs, /url\.searchParams\.set\('invite', inviteCode\)/);
});

test('email sign-in field avoids login/password autofill heuristics', () => {
  const block = mainJs.slice(
    mainJs.indexOf('function renderEmailMagicLinkForm'),
    mainJs.indexOf('function renderInviteEntryForm'),
  );
  assert.match(block, /name: 'identifier'/);
  assert.match(block, /autocomplete: 'section-signin email'/);
  assert.doesNotMatch(block, /name: 'email'/);
});

test('email magic link sends inviteCode when present', () => {
  assert.match(authJs, /if \(code\) payload\.inviteCode = code/);
  assert.doesNotMatch(authJs, /signUpWithSeed/);
});

test('invite entry field is scoped away from sign-in autofill', () => {
  const block = mainJs.slice(
    mainJs.indexOf('function renderInviteEntryForm'),
    mainJs.indexOf('function isSignedInReturn'),
  );
  assert.match(block, /autocomplete: 'section-invite off'/);
  assert.match(block, /name: 'invite-code'/);
});

test('Google CTA hidden in in-app browser', async () => {
  globalThis.TelegramWebview = {};
  try {
    assert.deepEqual(await visibleGoogleLinks('url-dispatch-google-in-app'), []);
  } finally {
    delete globalThis.TelegramWebview;
  }
});

test('email-only QA config suppresses Google without changing production config', () => {
  assert.match(
    mainJs,
    /LANDING_CONFIG\.googleEnabled && !LANDING_CONFIG\.emailOnlyQa/,
  );
});

test('already-friends uses completion copy after signed-in return', () => {
  assert.match(mainJs, /function isSignedInReturn\(\)/);
  const block = mainJs.slice(
    mainJs.indexOf('function renderAlreadyFriends'),
    mainJs.indexOf('function renderExistingUser'),
  );
  assert.match(block, /isSignedInReturn\(\)/);
  assert.match(block, /You’re all set/);
  assert.match(
    block,
    /t\(\s*'Your account is ready, and \{name\} is connected with you\./,
  );
  assert.match(block, /t\('You’re connected with \{name\}', \{ name \}\)/);
  assert.doesNotMatch(block, /already connected/i);
});

test('main starts app preload before invite preview fetch', () => {
  const preloadIdx = mainJs.indexOf('startAppPreload(');
  const previewIdx = mainJs.indexOf('fetchPreview(');
  assert.ok(preloadIdx >= 0, 'startAppPreload call missing');
  assert.ok(previewIdx >= 0, 'fetchPreview call missing');
  assert.ok(preloadIdx < previewIdx, 'preload must start before preview fetch');
  assert.doesNotMatch(mainJs, /await startAppPreload/);
});

test('main uses location.origin for app CTAs', () => {
  assert.match(mainJs, /`\$\{location\.origin\}\/#\$\{normalized\}`/);
  assert.match(mainJs, /`\$\{location\.origin\}\/`/);
  assert.doesNotMatch(mainJs, /APP_BASE|resolveAppBase|addAppPreconnect/);
});

test('QA test login button is gated on qaTestLogin config', () => {
  assert.match(mainJs, /const QA_TEST_LOGIN = Boolean\(LANDING_CONFIG\.qaTestLogin\)/);
  assert.match(mainJs, /function renderQaTestLoginForm/);
  assert.match(mainJs, /if \(QA_TEST_LOGIN\)/);
  assert.match(mainJs, /startTestLogin\(/);
  assert.match(authJs, /\/api\/v2\/auth\/email\/test-login/);
});

test('one sign-in link builder serves every provider', () => {
  assert.doesNotMatch(
    mainJs,
    /ctaGoogleSignIn|googleReturnTo|ctaTelegramSignIn|telegramReturnTo/,
  );
});
