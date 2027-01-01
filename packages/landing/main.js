import { initAnalytics, track, trackError, newAttemptId } from './analytics.js';
import { detectEnvironment, androidIntentUrl } from './webview.js';
import { parseInviteCode, parseInviteCodeRaw, fetchPreview, requestContextQuery } from './preview.js';
import { startEmailMagicLink, startTestLogin } from './auth.js';
import {
  parseInviteEntryInput,
  invitePathForCode,
  inviteCodeHadTrailingDash,
  INVITE_CODE_PATTERN,
} from './invite_entry.js';
import { startAppPreload } from './app_preload.js';
import { installBfcacheRefresh } from './bfcache.js';
import {
  isNewSignupReturn,
  isOnboardingDone,
  fetchMyProfile,
  renderPostSignup,
  shouldRunPostSignup,
  inviteLandingCopy,
  RECOVER_SEED_LINK_LABEL,
  authErrorMessage,
  urlWithoutAuthError,
  inviterDisplayName,
  initLocale,
  getLocale,
  SUPPORTED_LOCALES,
  t,
  withPreservedLocale,
  withAppLocaleHandoff,
} from './onboarding.js';
import { changingText, el, localize, refreshLocale, screen, sceneUrl } from './ui.js';
import { needsExpand, beaconBodyText } from './beacon_overlay.js';

const LANDING_CONFIG = window.TENTURA || {};
const GOOGLE_ENABLED = Boolean(
  LANDING_CONFIG.googleEnabled && !LANDING_CONFIG.emailOnlyQa,
);
const TELEGRAM_ENABLED = Boolean(
  LANDING_CONFIG.telegramEnabled && !LANDING_CONFIG.emailOnlyQa,
);
const QA_TEST_LOGIN = Boolean(LANDING_CONFIG.qaTestLogin);
const API_BASE = (window.TENTURA || {}).apiBase || '';
const PRIVACY_EMAIL = 'privacy@tentura.io';
const requestId = new URLSearchParams(location.search).get('r');

// #663: pick the reader's language (and set <html lang>) before any render.
initLocale();
languagePicker();

const app = document.getElementById('app');
const card = document.getElementById('card');
const env = detectEnvironment();

function languagePicker() {
  const menu = document.querySelector('.lang');
  if (!menu) return;
  const close = () => {
    menu.open = false;
    menu.querySelector('summary').focus();
  };
  const names = { en: 'English', ru: 'Русский' };
  const home = document.querySelector('#home');
  localize(home, () => { home.href = withPreservedLocale('/'); });
  for (const lang of SUPPORTED_LOCALES) {
    const button = el('button', {
      type: 'button', lang,
      'aria-pressed': () => String(getLocale() === lang),
      onclick: () => {
        const url = new URL(location.href);
        url.searchParams.set('lang', lang);
        history.replaceState(history.state, '', url);
        initLocale();
        refreshLocale(document);
        close();
      },
    }, names[lang]);
    menu.querySelector('.languages').append(button);
  }
  document.addEventListener('keydown', (event) => {
    if (event.key === 'Escape' && menu.open) close();
  });
  document.addEventListener('click', (event) => {
    if (!menu.contains(event.target)) menu.open = false;
  });
}

const setState = (name) => {
  app.className = `state-${name}`;
};

let pageTitle;
localize(card, () => { if (pageTitle) document.title = pageTitle(); });
function setPageTitle(title) {
  pageTitle = title;
  document.title = title();
}

const inviterName = (p) => inviterDisplayName(p.inviter?.displayName);

// Shared beacon context — shown above the CTA in EVERY state when present.
function beaconOverlay(p) {
  if (!p.beacon) return null;

  const bodyId = 'beacon-body';
  const canExpand = needsExpand(p.beacon.snippet, p.beacon.description);
  const initialBody = beaconBodyText(p.beacon, false);

  const body = el(
    'div',
    {
      class: 'beacon-snippet',
      id: bodyId,
    },
    initialBody,
  );

  const children = [
    el('div', { class: 'beacon-label' }, () => t('{name} shared', { name: inviterName(p) })),
    el(
      'div',
      { class: 'beacon-title' },
      () => p.beacon.title || (p.beacon.kind === 'post' ? t('a chat') : t('a request')),
    ),
  ];
  if (initialBody) children.push(body);

  if (canExpand) {
    let expanded = false;
    const toggle = el(
      'button',
      {
        class: 'beacon-expand',
        type: 'button',
        'aria-expanded': 'false',
        'aria-controls': bodyId,
      },
      () => expanded ? t('Show less') : t('Show more'),
    );
    toggle.addEventListener('click', () => {
      expanded = !expanded;
      body.textContent = beaconBodyText(p.beacon, expanded);
      body.classList.toggle('is-expanded', expanded);
      toggle.setAttribute('aria-expanded', expanded ? 'true' : 'false');
      refreshLocale(toggle);
      track('beacon_snippet_toggled');
    });
    children.push(toggle);
  }

  return el('div', { class: 'beacon' }, ...children);
}

function header(p) {
  const frag = document.createDocumentFragment();
  if (p.inviter?.image) {
    frag.append(el('img', { class: 'avatar', src: p.inviter.image, alt: '' }));
  }
  return frag;
}

// --- CTAs ------------------------------------------------------------------
function appHashUrl(path) {
  const normalized = path.startsWith('/') ? path : `/${path}`;
  return withAppLocaleHandoff(`${location.origin}/#${normalized}`);
}

function openProductUrl() {
  return withAppLocaleHandoff(`${location.origin}/`);
}

function openAcceptInviteUrl(code) {
  return appHashUrl(`/accept-invite/${encodeURIComponent(code)}`) + requestContextQuery(requestId);
}

function appRecoverUrl(inviteCode) {
  const attemptId = newAttemptId('seed');
  const url = new URL('/recover', location.origin);
  url.hash = '/recover-seed';
  url.searchParams.set('auth_attempt_id', attemptId);
  if (inviteCode) {
    url.searchParams.set('invite', inviteCode);
    if (requestId) url.searchParams.set('r', requestId);
  }
  return url.toString();
}

function ctaRecoverSeed(inviteCode) {
  return el(
    'a',
    {
      // A rare recovery path: a text link, not a second full-weight button
      // under "Email me a sign-in link".
      class: 'hint-link',
      href: appRecoverUrl(inviteCode),
      onclick: () => track('seed_recovery_clicked'),
    },
    () => t(RECOVER_SEED_LINK_LABEL),
  );
}

function ctaOpenApp(label = () => t('Continue to Tentura')) {
  return el(
    'a',
    {
      class: 'btn btn-primary',
      href: openProductUrl,
      onclick: () => track('cta_open_app'),
    },
    label,
  );
}

function ctaOpenAcceptInvite(label = () => t('Open Tentura to accept')) {
  const code = parseInviteCode();
  return el(
    'a',
    {
      class: 'btn btn-primary',
      href: () => openAcceptInviteUrl(code),
      onclick: () => track('cta_open_accept_invite'),
    },
    label,
  );
}

// Tier 2 escape. Android -> intent://; iOS -> copy link + coach to Safari
// (no clean programmatic iOS escape, Risk #2).
function ctaOpenInBrowser() {
  if (env.isAndroid) {
    return el(
      'a',
      {
        class: 'btn btn-primary',
        href: () => androidIntentUrl(location.href),
        onclick: () => track('cta_open_browser'),
      },
      () => t('Open in your browser'),
    );
  }
  return el(
    'button',
    {
      class: 'btn btn-primary',
      type: 'button',
      onclick: async () => {
        track('cta_open_browser');
        try {
          await navigator.clipboard.writeText(location.href);
        } catch (_) {
          /* clipboard blocked in some webviews */
        }
        alert(t('Link copied. Open Safari and paste to continue.'));
      },
    },
    () => t('Copy link & open in Safari'),
  );
}

// Server-redirect sign-in through `/api/auth/<slug>/start`.
function ctaProviderSignIn(slug, label, inviteCode) {
  const origin = API_BASE
    ? new URL(API_BASE, window.location.href).origin
    : window.location.origin;
  const attemptId = newAttemptId(slug);
  const url = new URL(`/api/auth/${slug}/start`, origin);
  url.searchParams.set('auth_attempt_id', attemptId);
  const href = () => {
    if (inviteCode) {
      url.searchParams.set('invite', inviteCode);
      const returnUrl = new URL(withPreservedLocale(
        `${origin}/invite/${encodeURIComponent(inviteCode)}${requestContextQuery(requestId)}`,
      ));
      returnUrl.searchParams.set('auth_attempt_id', attemptId);
      url.searchParams.set('returnTo', returnUrl.toString());
    }
    return url.toString();
  };
  return el(
    'a',
    {
      class: slug === 'google' || !GOOGLE_ENABLED ? 'btn btn-primary' : 'btn',
      href,
      onclick: () => track(`${slug}_start_clicked`),
    },
    el('img', { alt: '', src: `/invite/images/${slug}.svg` }),
    label,
  );
}

// Keep one set of controls (including QA) across invite/sign-in mode changes.
// Seed recovery is created only on request, never inside an in-app browser.
function createSignInReveal(inviteCode) {
  let existing = false;
  const recovery = el('div', { class: 'secondary' });
  const toggle = el('button', {
    class: 'hint-link', type: 'button',
    'aria-controls': 'signin-options',
    'aria-expanded': () => String(existing),
    onclick: () => {
      existing = !existing;
      track(existing ? 'cta_existing' : 'cta_invite_mode');
      recovery.replaceChildren();
      if (existing && !env.inApp) recovery.append(ctaRecoverSeed(inviteCode));
      refreshLocale(options);
      options.querySelector('a, button, input')?.focus();
    },
  }, () => existing ? t('Have an invite link?') : t('I already have an account'));
  const options = el('div', { class: 'options', id: 'signin-options' },
    el('h2', {}, () => existing ? t('Sign in') : t('Get started')),
    ...renderInviteAuthOptions(inviteCode),
    recovery,
    toggle,
  );
  return options;
}

function renderInviteAuthOptions(inviteCode) {
  const items = [];
  if (env.inApp) {
    items.push(ctaOpenInBrowser());
  } else {
    if (GOOGLE_ENABLED) items.push(ctaProviderSignIn('google', () => t('Continue with Google'), inviteCode));
    if (TELEGRAM_ENABLED) items.push(ctaProviderSignIn('telegram', () => t('Continue with Telegram'), inviteCode));
  }
  items.push(renderEmailMagicLinkForm(items.length === 0));
  if (!inviteCode) items.push(renderInviteEntryForm());
  if (QA_TEST_LOGIN) items.push(renderQaTestLoginForm(inviteCode));
  return items;
}

function renderEmailMagicLinkForm(primary) {
  const emailInput = el('input', {
    class: 'input',
    type: 'email',
    id: 'email-signin',
    // Avoid `name="email"` — paired with any text field on the page, Firefox
    // treats the form as username+password and offers saved site secrets.
    name: 'identifier',
    placeholder: 'your@email.com',
    autocomplete: 'section-signin email',
    inputmode: 'email',
  });
  const errorEl = el('p', { class: 'error', role: 'alert', id: 'email-signin-error' });
  const setError = changingText(errorEl);
  const successEl = el('div', {
    class: 'email-success',
    role: 'status',
    hidden: 'hidden',
  });
  const submit = el(
    'button',
    { class: primary ? 'btn btn-primary' : 'btn tonal', type: 'submit' },
  );
  localize(submit, () => {
    submit.textContent = !successEl.hidden ? t('Link sent — check your email')
      : submit.disabled ? t('Sending…') : t('Email me a sign-in link');
  });

  const onSubmit = async (e) => {
    e.preventDefault();
    setError();
    emailInput.removeAttribute('aria-invalid');
    emailInput.removeAttribute('aria-describedby');
    successEl.replaceChildren();
    successEl.hidden = true;
    submit.disabled = true;
    refreshLocale(submit);
    track('email_start_clicked');
    try {
      await startEmailMagicLink({
        email: emailInput.value,
        code: parseInviteCode(),
      });
      track('email_start_accepted');
      successEl.replaceChildren(
        el('p', { class: 'email-success-title' }, () => t('Check your email')),
        el(
          'p',
          { class: 'email-success-body' },
          () => t(
            'If that address can sign in, we sent a link. Open the message and tap the link to continue.',
          ),
        ),
        el(
          'button',
          { class: 'btn', type: 'button', onclick: useDifferentAddress },
          () => t('Use a different address'),
        ),
      );
      successEl.hidden = false;
      emailInput.disabled = true;
      submit.disabled = true;
      refreshLocale(submit);
      card.querySelector('.scene').src = sceneUrl('mail');
      successEl.scrollIntoView({ block: 'nearest', behavior: 'smooth' });
    } catch (err) {
      trackError('email_start_error', err);
      setError(err.label ?? (() => err.message || t('Could not send link. Try again.')));
      submit.disabled = false;
      refreshLocale(submit);
      if (err?.userInput) {
        emailInput.setAttribute('aria-invalid', 'true');
        emailInput.setAttribute('aria-describedby', errorEl.id);
        emailInput.focus();
      }
    }
  };

  // After a real send the field is locked; a typo that passed the format
  // check (me@gmial.com) must not require a page reload (#385).
  const useDifferentAddress = () => {
    successEl.replaceChildren();
    successEl.hidden = true;
    emailInput.disabled = false;
    submit.disabled = false;
    refreshLocale(submit);
    card.querySelector('.scene').src = sceneUrl(currentScene);
    emailInput.focus();
    emailInput.select();
  };

  return el(
    'form',
    {
      class: 'email-auth',
      onsubmit: onSubmit,
      autocomplete: 'on',
      novalidate: '',
      'data-lpignore': 'true',
    },
    el('label', { class: 'divider', for: 'email-signin' }, () => t('Email')),
    emailInput,
    submit,
    errorEl,
    successEl,
    el(
      'p',
      { class: 'field-hint' },
      () => t('We never confirm whether an account exists for this address.'),
    ),
  );
}

function renderQaTestLoginForm(inviteCode) {
  const emailInput = el('input', {
    class: 'input',
    type: 'email',
    id: 'email-qa-test-login',
    name: 'qa-test-login-identifier',
    placeholder: 'user@test.tentura.local',
    autocomplete: 'section-qa-test-login email',
    inputmode: 'email',
  });
  const errorEl = el('p', { class: 'error', role: 'alert' });
  const setError = changingText(errorEl);
  const submit = el(
    'button',
    { class: 'btn', type: 'submit' },
  );
  localize(submit, () => {
    submit.textContent = submit.disabled ? t('Signing in…') : 'Test login';
  });

  const onSubmit = async (e) => {
    e.preventDefault();
    setError();
    submit.disabled = true;
    refreshLocale(submit);
    track('qa_test_login_clicked');
    try {
      const { redirectUrl } = await startTestLogin({
        email: emailInput.value,
        code: inviteCode ?? parseInviteCode(),
      });
      track('qa_test_login_accepted');
      if (redirectUrl) {
        location.assign(withPreservedLocale(redirectUrl));
        return;
      }
      throw new Error('missing redirect');
    } catch (err) {
      trackError('qa_test_login_error', err);
      setError(err.label ?? (() => err.message || t('Test login failed. Try again.')));
      submit.disabled = false;
      refreshLocale(submit);
    }
  };

  return el(
    'form',
    {
      class: 'qa-test-login',
      onsubmit: onSubmit,
      autocomplete: 'on',
      novalidate: '',
      'data-lpignore': 'true',
    },
    el('p', { class: 'hint' }, () => t('QA only — immediate sign-in for test email domains.')),
    el('label', { class: 'field-label', for: 'email-qa-test-login' }, () => t('Test email')),
    emailInput,
    submit,
    errorEl,
  );
}

function renderInviteEntryForm(prefill) {
  const errorEl = el('p', { class: 'error', role: 'alert' });
  const setError = changingText(errorEl);
  const input = el('input', {
    class: 'input',
    type: 'text',
    id: 'invite-entry',
    name: 'invite-code',
    placeholder: () => t('Iabc123 or https://…/invite/Iabc123'),
    autocomplete: 'section-invite off',
    autocapitalize: 'none',
    spellcheck: 'false',
    'data-lpignore': 'true',
  });
  if (prefill != null && String(prefill) !== '') {
    input.value = String(prefill);
  }

  const onSubmit = (e) => {
    e.preventDefault();
    setError();
    const result = parseInviteEntryInput(input.value);
    if (!result.ok) {
      setError(() => result.error);
      input.focus();
      return;
    }
    track('cta_invite_entry');
    location.assign(withPreservedLocale(invitePathForCode(result.code)));
  };

  return el(
    'form',
    {
      class: 'invite-entry',
      onsubmit: onSubmit,
      autocomplete: 'off',
      'data-lpignore': 'true',
    },
    el('label', { class: 'field-label', for: 'invite-entry' }, () => t('Invite link or code')),
    input,
    el(
      'button',
      { type: 'submit', class: prefill ? 'btn btn-primary' : 'btn' },
      () => t('Continue with invite'),
    ),
    errorEl,
  );
}

function isSignedInReturn() {
  return new URLSearchParams(location.search).get('signed_in') === '1';
}

// #601: the `?auth_error=` banner is shown once; drop the flag from the
// address bar after rendering so a reload does not show it again.
function clearAuthErrorFromUrl() {
  const clean = urlWithoutAuthError(location);
  if (clean == null) return;
  try {
    history.replaceState(history.state, '', clean);
  } catch (_) {
    /* sandboxed or old browser: the banner just shows again on reload */
  }
}

function signedInFlash() {
  if (!isSignedInReturn()) return null;
  return el(
    'p',
    { class: 'hint' },
    () => t('You are signed in. Open Tentura below to continue.'),
  );
}

// --- State renderers -------------------------------------------------------
function renderInvalid(p) {
  setState('invalid');
  if (p.inviter && p.beacon?.lapsed) {
    setPageTitle(() => t('{name} invited you — Tentura', { name: inviterName(p) }));
    return inviteScreen(p, 'pause', [el('h1', {}, () => lapsedRequestNotice(p))]);
  }
  let title = 'Invite unavailable — Tentura';
  let heading = "This invite can't be opened";
  let message = "This invite isn't available.";
  switch (p.codeStatus) {
    case 'blocked':
      heading = 'Invite unavailable';
      message = 'This invite is unavailable to you.';
      break;
    case 'consumed':
    case 'expired':
      title = 'Invite link invalid — Tentura';
      heading = 'This invite link is no longer valid';
      message = p.codeStatus === 'consumed'
        ? 'This invite has already been used.'
        : 'This invite has expired.';
      break;
  }
  setPageTitle(() => t(title));
  const rawCode = parseInviteCodeRaw();
  const showDashHint =
    inviteCodeHadTrailingDash(rawCode) ||
    (rawCode && !INVITE_CODE_PATTERN.test(rawCode) && rawCode.endsWith('-'));
  return inviteScreen(p, 'pause', [
    el('h1', {}, () => t(heading)),
    el('p', {}, () => t(message)),
  ], [
    showDashHint ? el('p', { class: 'notice' },
      () => t('This link ends with a hyphen. Remove any trailing "-" and try again.')) : null,
    el('h2', {}, () => t('Try another invite')),
    renderInviteEntryForm(rawCode),
    el('a', {
      class: 'hint-link',
      href: () => withPreservedLocale('/invite/'),
      onclick: () => track('cta_invalid_back_to_entry'),
    }, () => t('Back to invite entry')),
  ]);
}

function renderIsInviter(p) {
  setState('is-inviter');
  setPageTitle(() => t('Your invite — Tentura'));
  let copied = false;
  return inviteScreen(p, 'mail', [
    el('h1', {}, () => t('This is your own invite')),
    el('p', {}, () => t('Share this link with someone you want to connect with.')),
  ], [
    el(
      'button',
      {
        class: 'btn',
        type: 'button',
        onclick: async (e) => {
          track('cta_copy_own_invite');
          try {
            await navigator.clipboard.writeText(location.href);
            copied = true;
            refreshLocale(e.target);
          } catch (_) {
            /* clipboard blocked in some webviews */
          }
        },
      },
      () => copied ? t('Link copied') : t('Copy invite link'),
    ),
    ctaOpenApp(),
  ]);
}

function renderAlreadyFriends(p) {
  setState('already-friends');
  const signed = isSignedInReturn();
  setPageTitle(() => signed ? t('You’re all set — Tentura')
    : t('Connected with {name} — Tentura', { name: inviterName(p) }));
  return inviteScreen(p, 'friends', [
    el('h1', {}, () => signed ? t('You’re all set')
      : t('You’re connected with {name}', { name: inviterName(p) })),
    el('p', {}, () => signed ? t(
      'Your account is ready, and {name} is connected with you. Open Tentura to continue.',
      { name: inviterName(p) },
    ) : t('Open Tentura to continue.')),
  ], [ctaOpenApp()]);
}

function lapsedRequestNotice(p) {
  return t('{name} invited you to «{requestTitle}», but it has already closed.', {
    name: inviterName(p),
    requestTitle: p.beacon.title,
  });
}

function renderExistingUser(p) {
  setState('existing-user');
  setPageTitle(() => t('{name} invited you — Tentura', { name: inviterName(p) }));
  let heading;
  let body;
  if (p.beacon?.lapsed === true) {
    heading = () => lapsedRequestNotice(p);
  } else if (p.beacon?.kind === 'request') {
    heading = () => t('{name} shared a request with you', { name: inviterName(p) });
    body = () => t('Accepting the invite in the app only gives you access to this request.');
  } else if (p.beacon?.kind === 'post') {
    heading = () => t('{name} shared a chat with you', { name: inviterName(p) });
    body = () => t('Accept the invite in the app to open the chat.');
  } else if (p.phantomInvite === true) {
    heading = () => t("Accept the invitation and you'll be on {name}'s map.", { name: inviterName(p) });
  } else {
    heading = () => t('{name} wants to connect', { name: inviterName(p) });
    body = () => t('Accept the invite in the app to become friends.');
  }
  return inviteScreen(p, 'invite', [
    el('h1', {}, heading),
    body ? el('p', {}, body) : null,
  ], [ctaOpenAcceptInvite()]);
}

function renderAnonymous(p) {
  setState('anonymous');
  setPageTitle(() => t('{name} invited you — Tentura', { name: inviterName(p) }));
  const copy = () => inviteLandingCopy({
    inviterName: inviterName(p),
    hasRequest: Boolean(p.beacon),
    isPost: p.beacon?.kind === 'post',
    inApp: env.inApp,
  });
  const closed = p.beacon?.lapsed === true;
  const signed = isSignedInReturn();
  const why = () => {
    if (!closed) return copy().why;
    return signed
      ? t("You're still welcome on Tentura, and you're now connected with {name}.", { name: inviterName(p) })
      : t("You're still welcome on Tentura.");
  };
  // Retain the reason for translation after clearAuthErrorFromUrl (#601).
  const search = location.search;
  const authError = signed ? null : authErrorMessage(location.search);
  return inviteScreen(p, 'invite', [
    el('h1', {}, () => closed ? lapsedRequestNotice(p)
      : t('{name} invited you to Tentura', { name: inviterName(p) })),
    el('p', { class: 'invite-about' }, () => copy().about),
  ], [
    signedInFlash(),
    authError ? el('p', { class: 'error', role: 'alert' }, () => authErrorMessage(search)) : null,
    createSignInReveal(parseInviteCode()),
  ], [
    el('p', { class: 'why' }, why),
    copy().signUp ? el('p', { class: 'signup' }, () => copy().signUp) : null,
  ]);
}

let currentScene;

function inviteScreen(p, scene, heading, actions, details) {
  if (p.beacon) scene = p.beacon.lapsed || p.beacon.kind === 'post' ? 'harvest' : 'pick';
  currentScene = scene;
  if (env.inApp && p.codeStatus === 'available' && p.suggestedAction !== 'accept-as-new') {
    actions?.push(ctaOpenInBrowser());
  }
  return screen({
    scene, preview: beaconOverlay(p), heading: [header(p), ...heading],
    actions, details, footer: footerLinks(),
  });
}

const POST_JOIN_BEACON_KEY = 'tentura_post_join_beacon';

function persistPostJoinBeacon(p, { clear = false } = {}) {
  try {
    if (
      clear ||
      (isNewSignupReturn(location.search) &&
        new URLSearchParams(location.search).get('requestLapsed') === 'true')
    ) {
      sessionStorage.removeItem(POST_JOIN_BEACON_KEY);
      return;
    }
    if (!p?.beacon?.id || p.beacon.lapsed === true) return;
    sessionStorage.setItem(
      POST_JOIN_BEACON_KEY,
      JSON.stringify({
        id: p.beacon.id,
        title: p.beacon.title || '',
        kind: p.beacon.kind || 'request',
        inviterName: p.inviter?.displayName || '',
      }),
    );
  } catch (_) {
    /* blocked storage */
  }
}

function render(p) {
  if (p.codeStatus === 'consumed' && p.callerStatus === 'existing-user') {
    if (
      requestId &&
      p.phantomInvite === true &&
      p.beacon?.id === requestId &&
      p.beacon.kind === 'request' &&
      p.beacon.lapsed === false
    ) {
      location.replace(appHashUrl(`/beacon/view/${encodeURIComponent(requestId)}`));
      return;
    }
    if (isSignedInReturn()) {
      persistPostJoinBeacon(null, { clear: true });
      location.replace(openProductUrl());
      return;
    }
  }
  persistPostJoinBeacon(p);
  card.replaceChildren();
  let content;
  switch (p.suggestedAction) {
    case 'self':
      content = renderIsInviter(p);
      break;
    case 'already-friends':
      content = renderAlreadyFriends(p);
      break;
    case 'accept-as-existing':
      content = renderExistingUser(p);
      break;
    case 'accept-as-new':
      content = renderAnonymous(p);
      break;
    case 'invalid':
    case 'consumed':
    case 'expired':
    default:
      content = renderInvalid(p);
      break;
  }
  card.append(content);
}

function renderError() {
  setState('invalid');
  setPageTitle(() => t('Something went wrong — Tentura'));
  const rawCode = parseInviteCodeRaw();
  card.replaceChildren(screen({
    scene: 'pause',
    heading: [
      el('h1', {}, () => t('Something went wrong')),
      el('p', {}, () => t('Please try opening this link again.')),
    ],
    actions: rawCode ? [
      el('h2', {}, () => t('Try another invite')),
      renderInviteEntryForm(rawCode),
    ] : [],
    footer: footerLinks(),
  }));
}

function renderNoInvite() {
  setState('no-invite');
  setPageTitle(() => t('Sign in — Tentura'));
  const signed = isSignedInReturn();
  currentScene = signed ? 'depart' : null;
  const search = location.search;
  const authError = signed ? null : authErrorMessage(location.search);
  const actions = [
    signedInFlash(),
    authError ? el('p', { class: 'error', role: 'alert' }, () => authErrorMessage(search)) : null,
    signed ? ctaOpenApp() : null,
    ...renderInviteAuthOptions(''),
  ];
  if (!env.inApp) actions.push(ctaRecoverSeed(''));
  card.replaceChildren(screen({
    scene: currentScene,
    heading: [
      el('p', { class: 'eyebrow' }, () => t('Private coordination network')),
      el('h1', {}, () => t('Sign in to Tentura')),
      el('p', {}, () => t('Join with a personal invite from someone you know.')),
    ],
    actions, footer: footerLinks(),
  }));
}

function footerLinks() {
  const privacyContact = el(
    'p',
    {},
    () => t('For privacy requests, email'),
    ' ',
    el('a', { href: `mailto:${PRIVACY_EMAIL}` }, PRIVACY_EMAIL),
    '.',
  );
  return el(
    'footer',
    {},
    el(
      'p',
      {},
      el('a', { href: '/privacy' }, () => t('Privacy policy')),
      ' · ',
      el('a', { href: '/terms/ai-assistants' }, () => t('AI assistant terms')),
      ' · ',
      el('a', { href: '/connect-ai-assistant' }, () => t('Connect an AI assistant')),
    ),
    privacyContact,
  );
}

/** Legacy app hash routes on `/` → canonical `/invite/:code` (keeps query + locale). */
function redirectAppHashInviteToPath() {
  const path = location.pathname;
  if (path !== '/' && path !== '') return false;
  const hash = (location.hash || '').replace(/^#/, '');
  const m = hash.match(/^\/?(?:invite|sign\/up|accept-invite)\/([^/?#]+)/);
  if (!m) return false;
  let seg;
  try {
    seg = decodeURIComponent(m[1]).trim();
  } catch {
    return false;
  }
  if (!seg) return false;
  const next = withPreservedLocale(
    `/invite/${encodeURIComponent(seg)}${location.search}`,
  );
  location.replace(next);
  return true;
}

// A long name, translated copy or Request preview can consume the whole
// viewport. Move the panel up only when necessary; keep every word accessible
// in the page scroll, even when the full preview is expanded.
let stopFitting;
function keepGoogleInView() {
  stopFitting?.();
  const google = card.querySelector('a[href*="/google/start"]');
  if (!google) return;
  const content = card.querySelector('.content');
  const intro = card.querySelector('.intro');
  const panel = card.querySelector('.panel');
  const fit = () => {
    const style = getComputedStyle(content);
    const top = content.offsetTop + parseFloat(style.paddingTop);
    const before = style.display === 'flex'
      ? intro.offsetHeight + parseFloat(style.rowGap)
      : Math.max(0, (intro.offsetHeight - panel.offsetHeight) / 2);
    const buttonBottom = google.getBoundingClientRect().bottom - panel.getBoundingClientRect().top;
    content.classList.toggle('panel-first', top + before + buttonBottom > innerHeight);
  };
  const observer = new ResizeObserver(fit);
  observer.observe(content);
  observer.observe(intro);
  observer.observe(panel);
  window.addEventListener('resize', fit);
  stopFitting = () => {
    observer.disconnect();
    window.removeEventListener('resize', fit);
    stopFitting = null;
  };
  fit();
}

async function main() {
  try {
    initAnalytics();
    if (redirectAppHashInviteToPath()) return;
    const rawCode = parseInviteCodeRaw();
    const code = parseInviteCode();
    startAppPreload({ env, track });
    track('landing_view');

    const signedInReturn = isSignedInReturn();
    const newSignup = isNewSignupReturn(location.search);
    const onboardingPending = !isOnboardingDone(sessionStorage);
    if (signedInReturn) persistPostJoinBeacon();

    if (rawCode && code && rawCode !== code && INVITE_CODE_PATTERN.test(code)) {
      const next = withPreservedLocale(
        invitePathForCode(code) + location.search + location.hash,
      );
      location.replace(next);
      return;
    }

    let profile = signedInReturn && onboardingPending ? await fetchMyProfile() : null;
    if (newSignup && onboardingPending && !profile) track('post_signup_fallback');

    try {
      let preview;
      let previewFailure;
      // A brand-new signup already redeemed the invite. Its Request context
      // comes from the preview saved in this tab before signing in.
      if (code && !(newSignup && profile)) {
        try {
          preview = await fetchPreview(code, requestId);
          track('preview_loaded');
        } catch (e) {
          // A failed preview must not block name onboarding for a signed-in
          // return; it still ends in the error state on every other path.
          previewFailure = e;
        }
      }

      // Used links keep their existing direct handoff or closure message.
      const reopenedInvite = !signedInReturn && preview?.codeStatus === 'available' &&
        ['existing-user', 'already-friends', 'is-inviter'].includes(preview.callerStatus);
      if (reopenedInvite && onboardingPending) profile = await fetchMyProfile();

      if (shouldRunPostSignup(location.search, sessionStorage, profile, { reopenedInvite })) {
        if (preview) persistPostJoinBeacon(preview);
        const nameOnly = !newSignup;
        track('post_signup_view');
        renderPostSignup({
          card,
          profile,
          setState,
          setPageTitle,
          track,
          openProductUrl: preview?.suggestedAction === 'accept-as-existing'
            ? () => openAcceptInviteUrl(code)
            : openProductUrl,
          storage: sessionStorage,
          nameOnly,
        });
        return;
      }

      if (previewFailure) throw previewFailure;

      if (!preview) {
        renderNoInvite();
        clearAuthErrorFromUrl();
        return;
      }
      render(preview);
    } catch (e) {
      trackError('preview_error', e);
      renderError();
    }
    clearAuthErrorFromUrl();
  } catch (e) {
    const Sentry = window.Sentry;
    if (Sentry) Sentry.captureException(e);
    trackError('landing_boot_error', e);
    renderError();
  } finally {
    keepGoogleInView();
  }
}

installBfcacheRefresh(window, main);
main();
