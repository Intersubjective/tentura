// Post-signup flow on the static landing: display-name step + 3-page
// onboarding pager. Shown when auth redirects back with `?signed_in=1&new=1`
// (brand-new account). While the user reads these pages, app_preload.js keeps
// warming WASM assets in the background, so "Open Tentura" boots from cache.
//
// Profile reads/writes use the cookie-auth REST endpoint
// (`/api/v2/accounts/me/profile`, `credentials: 'include'`); landing JS never
// handles JWTs.

import { changingText, el, localize, screen, sceneUrl } from './ui.js';
import { trackError } from './analytics.js';

// --- Landing copy in the reader's language (#663) ---------------------------
// Kept in this module (not its own file) because every deployed landing
// file must be listed in the CI tar; main.js, auth.js and invite_entry.js
// import t() from here.
// The landing is plain static
// JS (no build step), so strings stay as English literals in the code and
// `t()` looks them up in a per-locale table; a missing entry falls back to
// the English text. The locale comes from `?lang=` when it names a supported
// locale, else the first supported entry of `navigator.languages` — the same
// way the app picks its language — else English.

export const SUPPORTED_LOCALES = ['en', 'ru'];
export const DEFAULT_LOCALE = 'en';

/** English text → Russian text. Keys are the exact English literals. */
const RU = {
  // Invite card and states (main.js)
  Someone: 'Кто-то',
  'A friend': 'Друг',
  '{name} shared': '{name} делится',
  'a post': 'пост',
  'a request': 'запрос',
  'Show more': 'Показать полностью',
  'Show less': 'Свернуть',
  'Continue to Tentura': 'Перейти в Tentura',
  'Open Tentura to accept': 'Открыть Tentura и принять',
  'Open in your browser': 'Открыть в браузере',
  'Link copied. Open Safari and paste to continue.':
    'Ссылка скопирована. Откройте Safari и вставьте её, чтобы продолжить.',
  'Copy link & open in Safari': 'Скопировать ссылку и открыть в Safari',
  'Continue with Google': 'Продолжить через Google',
  'Continue with Telegram': 'Продолжить через Telegram',
  'Sign in': 'Вход',
  'Have an invite link?': 'Есть ссылка-приглашение?',
  'I already have an account': 'У меня уже есть аккаунт',
  'Get started': 'Начать',
  'Sending…': 'Отправляем…',
  'Check your email': 'Проверьте почту',
  'If that address can sign in, we sent a link. Open the message and tap the link to continue.':
    'Если с этим адресом можно войти, мы отправили на него ссылку. Откройте письмо и нажмите на ссылку, чтобы продолжить.',
  'Use a different address': 'Указать другой адрес',
  'Link sent — check your email': 'Ссылка отправлена — проверьте почту',
  'Could not send link. Try again.':
    'Не удалось отправить ссылку. Попробуйте ещё раз.',
  'Email me a sign-in link': 'Прислать ссылку для входа',
  Email: 'Электронная почта',
  'We never confirm whether an account exists for this address.':
    'Мы никогда не сообщаем, есть ли аккаунт с этим адресом.',
  'Iabc123 or https://…/invite/Iabc123': 'Iabc123 или https://…/invite/Iabc123',
  'Invite link or code': 'Ссылка или код приглашения',
  'New here? Paste the invite link a friend sent you.':
    'Впервые здесь? Вставьте ссылку-приглашение, которую прислал друг.',
  'Continue with invite': 'Продолжить по приглашению',
  'You are signed in. Open Tentura below to continue.':
    'Вы вошли. Чтобы продолжить, откройте Tentura ниже.',
  'Invite unavailable — Tentura': 'Приглашение недоступно — Tentura',
  'Invite unavailable': 'Приглашение недоступно',
  'This invite is unavailable to you.': 'Это приглашение недоступно для вас.',
  "This invite can't be opened": 'Это приглашение не удалось открыть',
  'Invite link invalid — Tentura': 'Ссылка-приглашение недействительна — Tentura',
  'This invite has already been used.': 'Это приглашение уже использовано.',
  'This invite has expired.': 'Срок действия этого приглашения истёк.',
  "This invite isn't available.": 'Это приглашение недоступно.',
  'This invite link is no longer valid':
    'Эта ссылка-приглашение больше не действует',
  'This link ends with a hyphen. Remove any trailing "-" and try again.':
    'Ссылка заканчивается дефисом. Удалите «-» в конце и попробуйте ещё раз.',
  'Try another invite': 'Попробуйте другое приглашение',
  'Back to invite entry': 'Назад к вводу приглашения',
  'Your invite — Tentura': 'Ваше приглашение — Tentura',
  'This is your own invite': 'Это ваше собственное приглашение',
  'Share this link with someone you want to connect with.':
    'Отправьте эту ссылку тому, кого хотите добавить в свою сеть.',
  'Link copied': 'Ссылка скопирована',
  'Copy invite link': 'Скопировать ссылку-приглашение',
  'You’re all set — Tentura': 'Всё готово — Tentura',
  'You’re all set': 'Всё готово',
  'Your account is ready, and {name} is connected with you. Open Tentura to continue.':
    'Ваш аккаунт готов, и {name} уже в вашей сети. Откройте Tentura, чтобы продолжить.',
  'Connected with {name} — Tentura': '{name} в вашей сети — Tentura',
  'You’re connected with {name}': '{name} уже в вашей сети',
  'Open Tentura to continue.': 'Откройте Tentura, чтобы продолжить.',
  '{name} invited you — Tentura': '{name} приглашает вас — Tentura',
  '{name} shared a request with you': '{name} поделился с вами запросом',
  'Accepting the invite in the app only gives you access to this request.':
    'Принятие приглашения в приложении даст вам доступ только к этому запросу.',
  '{name} shared a post with you': '{name} делится с вами постом',
  'Accept the invite in the app to open the post.':
    'Примите приглашение в приложении, чтобы открыть пост.',
  "Accept the invitation and you'll be on {name}'s map.":
    'Примите приглашение, и вы будете на карте пользователя {name}.',
  '{name} wants to connect': '{name} хочет добавить вас в свою сеть',
  'Accept the invite in the app to become friends.':
    'Примите приглашение в приложении, чтобы стать друзьями.',
  '{name} invited you to Tentura': '{name} приглашает вас в Tentura',
  '{name} invited you to «{requestTitle}», but it has already closed.':
    '{name} пригласил вас в запрос «{requestTitle}», но он уже закрыт.',
  "You're still welcome on Tentura.": 'Вам по-прежнему рады в Тентуре.',
  "You're still welcome on Tentura, and you're now connected with {name}.":
    'Вам по-прежнему рады в Тентуре, и теперь вы на связи с {name}.',
  'Something went wrong — Tentura': 'Что-то пошло не так — Tentura',
  'Something went wrong': 'Что-то пошло не так',
  'Please try opening this link again.':
    'Попробуйте открыть эту ссылку ещё раз.',
  'Join with a personal invite from someone you know.':
    'Присоединяйтесь по личному приглашению от знакомого человека.',
  'Tentura is invite-only': 'В Tentura можно попасть только по приглашению',
  'Sign in — Tentura': 'Вход — Tentura',
  'Tentura — invite-only': 'Tentura — только по приглашению',
  'Sign in to Tentura': 'Вход в Tentura',
  'Private coordination network': 'Закрытая сеть для координации',
  'Privacy policy': 'Политика конфиденциальности',
  'AI assistant terms': 'Условия для ИИ-помощников',
  'Connect an AI assistant': 'Подключить ИИ-ассистента',
  'For privacy requests, email': 'По вопросам конфиденциальности пишите на',
  // QA-only test login (dev/staging)
  'Test login': 'Тестовый вход',
  'Signing in…': 'Входим…',
  'Test login failed. Try again.':
    'Тестовый вход не удался. Попробуйте ещё раз.',
  'Test login failed. Check the email domain and try again.':
    'Тестовый вход не удался. Проверьте домен почты и попробуйте ещё раз.',
  'QA only — immediate sign-in for test email domains.':
    'Только для QA — мгновенный вход для тестовых доменов почты.',
  'Test email': 'Тестовый адрес',
  Loading: 'Загрузка',

  // Invite copy, auth errors, name step and pager (onboarding.js). The
  // pager reuses the app's intro pages (introPage*), so both read the same.
  'Get things done through people you trust':
    'Решайте задачи через людей, которым доверяете',
  'Tentura is where you ask for help and offer yours — no public feed, no likes, no noise. Just real needs moving through real people.':
    'Tentura — это место, где вы просите о помощи и помогаете сами: без общей ленты, лайков и шума. Только настоящие запросы, которые передаются от человека к человеку.',
  'Post a request, friends pass it on':
    'Опубликуйте запрос — друзья передадут его дальше',
  "Describe what you need — that's a request. Friends forward it to someone who can help, and you coordinate in the request's discussion until it's done.":
    'Опишите, что вам нужно, — это запрос. Друзья перешлют его тому, кто может помочь, а вы договоритесь обо всём в обсуждении запроса, пока дело не будет сделано.',
  'Everyone here is vouched for': 'Здесь за каждого кто-то поручился',
  'You joined by a personal invite, like everyone else — the friend who invited you is already in your network. Add people you trust, and post a request when you need a hand.':
    'Вы пришли по личному приглашению, как и все остальные: пригласивший вас друг уже в вашей сети. Добавляйте людей, которым доверяете, и публикуйте запрос, когда нужна помощь.',
  'Tentura is where you ask for help and offer yours — no public feed, no likes, no noise.':
    'Tentura — это место, где вы просите о помощи и помогаете сами: без общей ленты, лайков и шума.',
  '{name} shared the post above with you. Join to read it and reply in its chat.':
    '{name} делится с вами постом выше. Присоединяйтесь, чтобы прочитать его и ответить в чате.',
  '{name} wants your help with the request above. Join to see it, offer help or pass it on.':
    '{name} просит вашей помощи с запросом выше. Присоединяйтесь, чтобы увидеть его, предложить помощь или передать дальше.',
  '{name} wants you in their network, so you can ask each other for a hand.':
    '{name} зовёт вас в свою сеть, чтобы вы могли просить друг друга о помощи.',
  'Open this link in your browser, or create an account with email.':
    'Откройте эту ссылку в браузере или создайте аккаунт по электронной почте.',
  'Google sign-in was cancelled.': 'Вход через Google отменён.',
  'Google sign-in failed. Please try again.':
    'Не удалось войти через Google. Попробуйте ещё раз.',
  'Telegram sign-in was cancelled.': 'Вход через Telegram отменён.',
  'Telegram sign-in failed. Please try again.':
    'Не удалось войти через Telegram. Попробуйте ещё раз.',
  'Could not reach the server ({error}).':
    'Не удалось связаться с сервером ({error}).',
  'Could not reach the server. Check your connection and try again.':
    'Не удалось связаться с сервером. Проверьте подключение и попробуйте ещё раз.',
  'That name could not be saved. Use 3 to 32 characters and try again.':
    'Не удалось сохранить это имя. Используйте от 3 до 32 символов и попробуйте ещё раз.',
  'Could not save your name. Try again.':
    'Не удалось сохранить имя. Попробуйте ещё раз.',
  'Try again': 'Попробовать ещё раз',
  'Continue without a name': 'Продолжить без имени',
  'Welcome to Tentura': 'Добро пожаловать в Tentura',
  'e.g. Anna K.': 'например, Анна К.',
  'Save & continue': 'Сохранить и продолжить',
  'Enter a name.': 'Введите имя.',
  'Saving…': 'Сохраняем…',
  'Account created': 'Аккаунт создан',
  'What should people call you?': 'Как к вам обращаться?',
  'Your name': 'Ваше имя',
  "People who have my email can see I'm on Tentura":
    'Люди, у которых есть мой адрес электронной почты, могут узнать, что я в Тентуре',
  Yes: 'Да',
  No: 'Нет',
  'Choose Yes or No to continue.': 'Выберите «Да» или «Нет», чтобы продолжить.',
  'You can change your name any time in Profile.':
    'Имя можно изменить в любой момент в профиле.',
  Back: 'Назад',
  Next: 'Далее',
  'Skip — open Tentura': 'Пропустить — открыть Tentura',
  'Step {n} of {total}': 'Шаг {n} из {total}',

  // Email sign-in (auth.js) and invite entry (invite_entry.js)
  'Please enter your email.': 'Введите адрес электронной почты.',
  'Please enter a valid email address.':
    'Введите корректный адрес электронной почты.',
  'Something went wrong. Please try again.':
    'Что-то пошло не так. Попробуйте ещё раз.',
  'Enter an invite link or code.': 'Введите ссылку или код приглашения.',
  'That invite link does not look valid.':
    'Эта ссылка-приглашение выглядит неправильной.',
  'Enter a valid invite link or code (starts with I).':
    'Введите корректную ссылку или код приглашения (код начинается с I).',
};

/** Translation tables by locale; English is the source text itself. */
export const TRANSLATIONS = { ru: RU };

let current = DEFAULT_LOCALE;

/** Set in [initLocale] when the visit URL had an explicit supported `?lang=`. */
let localeExplicitFromQuery = false;

/** Supported locale for one BCP 47 tag (`ru-RU` → `ru`), or null. */
function supportedLocaleOf(tag) {
  const primary = String(tag ?? '')
    .trim()
    .toLowerCase()
    .split(/[-_]/)[0];
  return SUPPORTED_LOCALES.includes(primary) ? primary : null;
}

/**
 * Locale for this visit: `?lang=` when supported, else the first supported
 * browser language, else English.
 * @param {{ languages?: readonly string[], language?: string, search?: string }} args
 */
export function pickLocale({ languages, language, search = '' } = {}) {
  const override = supportedLocaleOf(
    new URLSearchParams(search || '').get('lang'),
  );
  if (override) return override;
  const list = languages?.length ? languages : [language];
  for (const tag of list) {
    const locale = supportedLocaleOf(tag);
    if (locale) return locale;
  }
  return DEFAULT_LOCALE;
}

export function getLocale() {
  return current;
}

/**
 * Adds `?lang=` (or merges it) when the reader uses a non-English locale or explicitly chose English,
 * so redirects and links keep the landing in that language.
 * @param {string} urlString absolute or relative URL
 * @param {string} [base] optional base for relative paths
 */
export function withPreservedLocale(urlString, base) {
  if (current === DEFAULT_LOCALE && !localeExplicitFromQuery) return urlString;
  try {
    const url = new URL(
      urlString,
      base ??
        (typeof location !== 'undefined' ? location.href : 'https://localhost/'),
    );
    url.searchParams.set('lang', current);
    return url.toString();
  } catch {
    return urlString;
  }
}

export function isLocaleExplicitFromQuery() {
  return localeExplicitFromQuery;
}

/**
 * App hand-off (#875): pass `?lang=` only when the reader explicitly chose
 * a locale on the landing (`?lang=en|ru`), not when the locale came from the
 * browser alone.
 * @param {string} urlString
 * @param {string} [base]
 */
export function withAppLocaleHandoff(urlString, base) {
  if (!localeExplicitFromQuery) return urlString;
  try {
    const url = new URL(
      urlString,
      base ??
        (typeof location !== 'undefined' ? location.href : 'https://localhost/'),
    );
    url.searchParams.set('lang', current);
    return url.toString();
  } catch {
    return urlString;
  }
}

export function setLocale(locale) {
  current = supportedLocaleOf(locale) ?? DEFAULT_LOCALE;
  return current;
}

/**
 * Pick the locale from the browser and mark the page with it
 * (`<html lang>`, the loading spinner label). Returns the locale.
 */
export function initLocale({
  navigator: nav = globalThis.navigator,
  location: loc = globalThis.location,
  document: doc = globalThis.document,
} = {}) {
  const search = loc?.search ?? '';
  localeExplicitFromQuery =
    supportedLocaleOf(new URLSearchParams(search).get('lang')) != null;
  const locale = setLocale(
    pickLocale({
      languages: nav?.languages,
      language: nav?.language,
      search,
    }),
  );
  if (doc?.documentElement) doc.documentElement.lang = locale;
  doc?.querySelector?.('.spinner')?.setAttribute('aria-label', t('Loading'));
  return locale;
}

/**
 * [text] (the English literal) in the current locale, with `{key}`
 * placeholders filled from [params].
 */
export function t(text, params) {
  const table = TRANSLATIONS[current];
  const out = (table && table[text]) ?? text;
  if (!params) return out;
  return out.replace(/\{(\w+)\}/g, (m, key) =>
    key in params ? String(params[key]) : m,
  );
}

// Preserve the original Error.message for diagnostics, while letting an
// already visible message follow locale changes without resending the form.
export class LocalizedError extends Error {
  constructor(label) {
    super(typeof label === 'function' ? label() : label);
    this.label = typeof label === 'function' ? label : () => this.message;
  }
}

// '' = same origin; window guard keeps the module importable under node:test.
const API_BASE =
  (typeof window !== 'undefined' && (window.TENTURA || {}).apiBase) || '';

const DONE_KEY = 'tentura_post_signup_done';
/** Per tab session: the account whose name step is behind it (holds its id). */
const NAME_DONE_KEY = 'tentura_post_signup_name_done';

export const ONBOARDING_PAGES = [
  {
    title: 'Get things done through people you trust',
    body:
      'Tentura is where you ask for help and offer yours — no public feed, ' +
      'no likes, no noise. Just real needs moving through real people.',
  },
  {
    title: 'Post a request, friends pass it on',
    body:
      "Describe what you need — that's a request. Friends forward it to " +
      "someone who can help, and you coordinate in the request's discussion until " +
      "it's done.",
  },
  {
    title: 'Everyone here is vouched for',
    body:
      'You joined by a personal invite, like everyone else — the friend who ' +
      'invited you is already in your network. Add people you trust, and ' +
      'post a request when you need a hand.',
  },
];

/** Label of the seed-recovery text link on the signed-out pages (U084). */
export const RECOVER_SEED_LINK_LABEL = 'I already have an account';

/** One sentence about Tentura for the invite landing: the first sentence of
 * the first onboarding page, so both say the same thing (U084). */
export const INVITE_ABOUT_SENTENCE =
  'Tentura is where you ask for help and offer yours — no public feed, ' +
  'no likes, no noise.';

/**
 * Copy for the invite landing a signed-out person sees (U084): one sentence
 * about what Tentura is and one about why the friend sent the link, without
 * leading with seed recovery. On a request-scoped invite the request card is
 * already above (inviter + title), so the why line points at it instead of
 * repeating it. `signUp` is only set inside an in-app browser, where the
 * person must be told to open the link elsewhere; otherwise the "Get started"
 * label and the buttons already say how to join.
 * A Post-scoped invite (`isPost`) points at the post card and never says
 * "request" (#501).
 * @param {{ inviterName: string, hasRequest?: boolean, isPost?: boolean, inApp: boolean }} args
 */
export function inviteLandingCopy({
  inviterName,
  hasRequest = false,
  isPost = false,
  inApp,
}) {
  const name = inviterName;
  let why;
  if (hasRequest && isPost) {
    why = t(
      '{name} shared the post above with you. Join to read it and reply in its chat.',
      { name },
    );
  } else if (hasRequest) {
    why = t(
      '{name} wants your help with the request above. Join to see it, offer help or pass it on.',
      { name },
    );
  } else {
    why = t(
      '{name} wants you in their network, so you can ask each other for a hand.',
      { name },
    );
  }
  return {
    about: t(INVITE_ABOUT_SENTENCE),
    why,
    signUp: inApp
      ? t('Open this link in your browser, or create an account with email.')
      : null,
    recoverLink: t(RECOVER_SEED_LINK_LABEL),
  };
}

/** `?signed_in=1` — session cookie set after email/OAuth auth. */
export function isSignedInReturn(search) {
  return new URLSearchParams(search || '').get('signed_in') === '1';
}

/**
 * `?auth_error=<google|telegram>_<cancelled|failed>` — the server sent a failed
 * provider sign-in back to the start page (#418). Returns the line to show, or
 * null. Only our own known values map to text; anything else shows nothing.
 */
export function authErrorMessage(search) {
  const reason = new URLSearchParams(search || '').get('auth_error');
  if (reason === 'google_cancelled') {
    return t('Google sign-in was cancelled.');
  }
  if (reason === 'google_failed') {
    return t('Google sign-in failed. Please try again.');
  }
  if (reason === 'telegram_cancelled') {
    return t('Telegram sign-in was cancelled.');
  }
  if (reason === 'telegram_failed') {
    return t('Telegram sign-in failed. Please try again.');
  }
  return null;
}

/**
 * #601: the current address (path + search + hash) with `auth_error` taken
 * out of the query, so a reload does not show the failed sign-in banner
 * again. Other params and the hash stay as they were. Returns null when there
 * is no `auth_error` param (nothing to rewrite).
 */
export function urlWithoutAuthError({ pathname = '/', search = '', hash = '' } = {}) {
  const params = new URLSearchParams(search || '');
  if (!params.has('auth_error')) return null;
  params.delete('auth_error');
  const rest = params.toString();
  return `${pathname || '/'}${rest ? `?${rest}` : ''}${hash || ''}`;
}

/** `?signed_in=1&new=1` — fresh account just created by email/provider auth. */
export function isNewSignupReturn(search) {
  const params = new URLSearchParams(search || '');
  return params.get('signed_in') === '1' && params.get('new') === '1';
}

/**
 * Name the server gives a new email account until the person picks one
 * (server kNewMemberDisplayName, #660). Older accounts may still carry an
 * email-derived name, matched by the heuristics below.
 */
const NEW_MEMBER_DISPLAY_NAME = 'New member';

/**
 * How the invite landing names the inviter: "Someone" when there is no name,
 * "A friend" for a placeholder ("New member", #660) or an older
 * email-derived name, else the name itself.
 */
export function inviterDisplayName(displayName) {
  const raw = String(displayName ?? '').trim();
  if (!raw) return t('Someone');
  if (raw === NEW_MEMBER_DISPLAY_NAME || isLikelyEmailDerivedDisplayName(raw)) {
    return t('A friend');
  }
  return raw;
}

/** Matches server displayNameFromEmail: lowercase alnum tokens separated by spaces. */
function isLikelyEmailDerivedDisplayName(name) {
  if (!name || name.length > 50 || /[A-Z]/.test(name)) return false;
  return /^[a-z0-9]+( [a-z0-9]+)*$/.test(name) && /\d/.test(name);
}

/**
 * Placeholder display names from email local-parts are lowercase and often
 * contain digits (e.g. agent-3c4703tb@test… → "agent 3c4703tb").
 */
export function isLikelyAutoDerivedDisplayName(displayName) {
  const t = String(displayName ?? '').trim();
  if (t.length === 0 || t === NEW_MEMBER_DISPLAY_NAME) return true;
  if (t !== t.toLowerCase()) return false;
  return /\d/.test(t);
}

/**
 * Server displayNameFromEmail output: the normalized (lowercase) email
 * local-part with [._+-] turned into spaces, so lowercase ASCII only, with
 * any other local-part characters (`_`, `%`, …) left in. Such a name is not
 * put in the name field (#422); a name with capitals or non-ASCII letters is
 * treated as chosen by the person and kept.
 */
function isLikelyEmailLocalPartName(displayName) {
  const t = String(displayName ?? '').trim();
  if (t.length === 0 || t === NEW_MEMBER_DISPLAY_NAME) return true;
  return /^[a-z0-9 !#$%&'*/=?^_`{|}~]+$/.test(t);
}

/**
 * Resume the name step for a signed-in return or a reopened invite.
 */
export function shouldRunPostSignup(search, storage, profile, { reopenedInvite = false } = {}) {
  if (!profile || isOnboardingDone(storage)) return false;
  if (!isSignedInReturn(search)) {
    return reopenedInvite && profile.displayName === NEW_MEMBER_DISPLAY_NAME;
  }
  if (isNewSignupReturn(search)) return true;
  return isLikelyAutoDerivedDisplayName(profile.displayName);
}

/** One-shot guard: reload/back after finishing must not replay onboarding. */
export function isOnboardingDone(storage) {
  try {
    return storage.getItem(DONE_KEY) === '1';
  } catch {
    return false;
  }
}

export function markOnboardingDone(storage) {
  try {
    storage.setItem(DONE_KEY, '1');
  } catch {
    /* storage blocked — flow still works, may replay on reload */
  }
}

/**
 * Reload, or browser Back then Forward, reopens `?signed_in=1&new=1`; once
 * this account's name was saved or skipped, the flow resumes at the pager
 * instead of showing the saved name in the name form again (#522).
 */
export function isNameStepDone(storage, accountId) {
  try {
    return accountId != null && storage.getItem(NAME_DONE_KEY) === accountId;
  } catch {
    return false;
  }
}

export function markNameStepDone(storage, accountId) {
  try {
    storage.setItem(NAME_DONE_KEY, accountId);
  } catch {
    /* storage blocked — a reload shows the name step again */
  }
}

/** Retry an idempotent landing read once when the server is busy. */
export async function fetchLandingRead(url, headers = {}) {
  const options = {
    headers: { Accept: 'application/json', ...headers },
    credentials: 'include',
  };
  const response = await fetch(url, options);
  if (response.status !== 503) return response;

  const hint = response.headers?.get('Retry-After')?.trim() ?? '';
  const seconds = /^\d+$/.test(hint) ? Math.min(Number(hint), 5) : 1;
  await new Promise((resolve) => setTimeout(resolve, seconds * 1000));
  return fetch(url, options);
}

/**
 * Current profile via session cookie. Returns `{id, displayName}` or null on
 * 401/network failure — null means "render the normal landing instead"
 * (replayed or shared `new=1` URLs are harmless).
 */
export async function fetchMyProfile() {
  try {
    const res = await fetchLandingRead(`${API_BASE}/api/v2/accounts/me/profile`);
    if (!res.ok) return null;
    return await res.json();
  } catch {
    return null;
  }
}

/**
 * PATCH the signup choice and changed display name. A 400 is the server
 * rejecting the name (expected input). The user-facing Error carries
 * `expected: true` so analytics records a breadcrumb, not a Sentry issue
 * (#762). Network failures and other statuses stay faults.
 */
export async function saveDisplayName(name, discoverability) {
  let res;
  try {
    res = await fetch(`${API_BASE}/api/v2/accounts/me/profile`, {
      method: 'PATCH',
      headers: { 'Content-Type': 'application/json', Accept: 'application/json' },
      credentials: 'include',
      body: JSON.stringify({ displayName: name, discoverability }),
    });
  } catch {
    // The raw fetch error ("TypeError: Failed to fetch") means nothing to a
    // person (#660 review).
    throw new LocalizedError(
      () => t('Could not reach the server. Check your connection and try again.'),
    );
  }
  if (!res.ok) {
    // The server's error body is developer text ("displayName must be …"),
    // so it is not shown as is.
    if (res.status === 400) {
      const err = new LocalizedError(
        () => t('That name could not be saved. Use 3 to 32 characters and try again.'),
      );
      err.expected = true;
      throw err;
    }
    throw new LocalizedError(() => t('Could not save your name. Try again.'));
  }
  return res.json();
}

/**
 * Render name step → onboarding pager into [card].
 * @param {{
 *   card: HTMLElement,
 *   profile: { id: string, displayName?: string },
 *   setState: (name: string) => void,
 *   setPageTitle: (title: () => string) => void,
 *   track: (name: string, data?: object) => void,
 *   openProductUrl: () => string,
 *   storage: Storage,
 *   nameOnly?: boolean,
 * }} deps
 */
export function renderPostSignup({
  card,
  profile,
  setState,
  setPageTitle,
  track,
  openProductUrl,
  storage,
  nameOnly = false,
}) {
  setState('post-signup');
  setPageTitle(() => t('Welcome to Tentura'));

  let currentName = (profile.displayName || '').trim();

  const showPager = () => {
    card.replaceChildren(
      renderOnboardingPager({
        track,
        openProductUrl,
        storage,
      }),
    );
  };

  const finish = (savedName) => {
    if (typeof savedName === 'string') currentName = savedName;
    markNameStepDone(storage, profile.id);
    if (nameOnly) {
      markOnboardingDone(storage);
      card.replaceChildren(
        renderOpenAppPrompt({ openProductUrl, track, storage }),
      );
      return;
    }
    showPager();
  };

  if (!nameOnly && isNameStepDone(storage, profile.id)) {
    showPager();
    return;
  }
  card.replaceChildren(
    renderNameStep({
      prefill: isLikelyEmailLocalPartName(currentName) ? '' : currentName,
      track,
      onDone: finish,
    }),
  );
}

function renderOpenAppPrompt({ openProductUrl, track, storage }) {
  const openApp = el(
    'a',
    { class: 'btn btn-primary', href: openProductUrl },
    () => t('Continue to Tentura'),
  );
  openApp.addEventListener('click', () => {
    markOnboardingDone(storage);
    track('onboarding_done');
  });
  return screen({
    scene: 'depart',
    heading: [
      el('h1', {}, () => t('You’re all set')),
      el('p', {}, () => t('Open Tentura to continue.')),
    ],
    actions: [openApp],
  });
}

function renderNameStep({ prefill, track, onDone }) {
  track('signup_name_view');

  const input = el('input', {
    class: 'input',
    type: 'text',
    id: 'display-name',
    name: 'display-name',
    value: prefill,
    placeholder: () => t('e.g. Anna K.'),
    maxlength: '32',
    autocomplete: 'off',
    'data-lpignore': 'true',
    'aria-describedby': 'display-name-hint',
  });
  const errorEl = el('p', { class: 'error', role: 'alert' });
  const setError = changingText(errorEl);
  const yes = el('input', { type: 'radio', name: 'discoverability', value: 'yes' });
  const no = el('input', { type: 'radio', name: 'discoverability', value: 'no' });
  const submit = el(
    'button',
    { class: 'btn btn-primary', type: 'submit' },
  );
  const setSubmit = changingText(submit);
  setSubmit(() => t('Save & continue'));

  // Shown once a save fails: with Skip gone (#660) a person who is offline,
  // or whose name keeps being rejected, still has a way on. The account keeps
  // the server placeholder "New member" and the app asks for a name later.
  const continueWithoutName = el(
    'button',
    { class: 'btn btn-secondary name-continue', type: 'button' },
    () => t('Continue without a name'),
  );
  continueWithoutName.hidden = true;
  continueWithoutName.addEventListener('click', () => {
    track('signup_name_skipped');
    onDone();
  });

  const onSubmit = async (e) => {
    e.preventDefault();
    setError();
    const name = input.value.trim();
    // An empty Save used to move on like Skip, saving nothing (#421).
    if (name.length === 0) {
      setError(() => t('Enter a name.'));
      input.focus();
      return;
    }
    const discoverability = yes.checked ? true : no.checked ? false : null;
    if (discoverability === null) {
      setError(() => t('Choose Yes or No to continue.'));
      yes.focus();
      return;
    }
    submit.disabled = true;
    setSubmit(() => t('Saving…'));
    try {
      const nameChanged = name !== prefill;
      await saveDisplayName(nameChanged ? name : undefined, discoverability);
      if (!nameChanged) {
        track('signup_name_skipped');
      } else {
        track('signup_name_saved');
      }
      onDone(name);
    } catch (err) {
      trackError('signup_name_error', err);
      setError(err.label ?? (() => err.message));
      submit.disabled = false;
      setSubmit(() => t('Try again'));
      continueWithoutName.hidden = false;
    }
  };

  return screen({
    scene: 'profile',
    heading: [
      el('p', { class: 'eyebrow' }, () => t('Account created')),
      el('h1', {}, () => t('Welcome to Tentura')),
      el('p', {}, () => t('What should people call you?')),
    ],
    actions: [el(
      'form',
      { class: 'signup-form', onsubmit: onSubmit, autocomplete: 'off' },
      el(
        'label',
        { class: 'field-label', for: 'display-name' },
        () => t('Your name'),
      ),
      input,
      el(
        'p',
        { class: 'hint name-change-hint', id: 'display-name-hint' },
        () => t('You can change your name any time in Profile.'),
      ),
      el(
        'fieldset',
        { class: 'discoverability-options' },
        el('legend', {}, () => t("People who have my email can see I'm on Tentura")),
        el('label', {}, yes, () => t('Yes')),
        el('label', {}, no, () => t('No')),
      ),
      submit,
      errorEl,
      continueWithoutName,
    )],
  });
}

// #522: each pager step is its own session-history entry, so the browser
// Back/Forward buttons move between steps instead of leaving the flow.
const PAGER_HISTORY_KEY = 'tenturaOnboardingPage';
let detachPagerHistory = null;

function pagerHistory() {
  const h = globalThis.history;
  if (
    !h ||
    typeof h.pushState !== 'function' ||
    typeof globalThis.addEventListener !== 'function'
  ) {
    return null;
  }
  return h;
}

function pageFromHistoryState(state) {
  const page = state?.[PAGER_HISTORY_KEY];
  return Number.isInteger(page) ? page : null;
}

function writePagerHistory(nav, page, { push }) {
  const state = { ...(nav.state ?? {}), [PAGER_HISTORY_KEY]: page };
  try {
    if (push) {
      nav.pushState(state, '');
    } else {
      nav.replaceState(state, '');
    }
  } catch (_) {
    /* sandboxed or old browser: browser Back just leaves the flow */
  }
}

function renderOnboardingPager({ track, openProductUrl, storage }) {
  let page = 0;
  const nav = pagerHistory();
  // Set below when this pager listens to browser Back/Forward.
  let detachOwnHistory = null;
  // Leaving the flow (Continue or Skip) drops this pager's popstate
  // listener; a re-render drops it too (detachPagerHistory).
  const finishPagerHistory = () => {
    if (!detachOwnHistory) return;
    detachOwnHistory();
    if (detachPagerHistory === detachOwnHistory) detachPagerHistory = null;
    detachOwnHistory = null;
  };

  const title = el('h1', {});
  const body = el('p', {});
  const progress = el('p', { class: 'hint pager-progress' });
  const dots = el('div', { class: 'pager-dots' });
  const back = el(
    'button',
    { class: 'btn btn-secondary pager-back', type: 'button' },
    () => t('Back'),
  );
  const next = el('button', { class: 'btn btn-primary', type: 'button' });

  const openApp = el(
    'a',
    { class: 'btn btn-primary', href: openProductUrl },
    () => t('Continue to Tentura'),
  );
  openApp.addEventListener('click', () => {
    markOnboardingDone(storage);
    finishPagerHistory();
    track('onboarding_done');
  });

  const skip = el(
    'button',
    { class: 'hint hint-link', type: 'button' },
    () => t('Skip — open Tentura'),
  );
  skip.addEventListener('click', () => {
    markOnboardingDone(storage);
    finishPagerHistory();
    track('onboarding_skipped');
    location.assign(openProductUrl());
  });

  const content = screen({
    pager: true,
    heading: [title, body],
    actions: [el('div', { class: 'row pager-row' }, progress, dots), next, openApp, back, skip],
  });
  const scenes = ['help', 'relay', 'friends'];
  const updateCopy = () => {
    const p = ONBOARDING_PAGES[page];
    title.textContent = t(p.title);
    body.textContent = t(p.body);
    progress.textContent = t('Step {n} of {total}', {
      n: page + 1,
      total: ONBOARDING_PAGES.length,
    });
    next.textContent = t('Next');
  };
  localize(content, updateCopy);

  const show = (index) => {
    const focused = globalThis.document?.activeElement;
    // Clamp: defense against a stray click on a control that should be
    // hidden — never step past the last page.
    page = Math.max(0, Math.min(index, ONBOARDING_PAGES.length - 1));
    updateCopy();
    content.querySelector('.scene').src = sceneUrl(scenes[page]);
    dots.replaceChildren(
      ...ONBOARDING_PAGES.map((_, i) =>
        el('span', { class: i === page ? 'pager-dot active' : 'pager-dot' }),
      ),
    );
    const isLast = page === ONBOARDING_PAGES.length - 1;
    // U085: the name is already saved, and the name step says it can be
    // changed in Profile — so step 1 has nothing to go back to.
    back.hidden = page === 0;
    next.hidden = isLast;
    openApp.hidden = !isLast;
    // On the last page Continue is the exit; a Skip beside it did the same.
    skip.hidden = isLast;
    // Hiding the focused control drops focus to <body>; keep keyboard and
    // screen-reader users on the step's forward control instead.
    if (
      (focused === back && back.hidden) ||
      (focused === next && next.hidden) ||
      (focused === skip && skip.hidden)
    ) {
      (isLast ? openApp : next).focus();
    }
    track('onboarding_view');
  };

  back.addEventListener('click', () => {
    // Our own entry for this step sits on top of the previous step's: go
    // back through history so browser Back/Forward stay in step.
    if (nav && page > 0 && pageFromHistoryState(nav.state) === page) {
      nav.back();
      return;
    }
    show(page - 1);
  });
  next.addEventListener('click', () => {
    show(page + 1);
    if (nav) writePagerHistory(nav, page, { push: true });
  });

  if (nav) {
    detachPagerHistory?.();
    const onPopState = (e) => {
      const target = pageFromHistoryState(e.state);
      // Not one of our entries: leave it to the page.
      if (target != null) show(target);
    };
    globalThis.addEventListener('popstate', onPopState);
    detachOwnHistory = () =>
      globalThis.removeEventListener?.('popstate', onPopState);
    detachPagerHistory = detachOwnHistory;
    // Reload keeps the entry's state: resume at that step.
    show(pageFromHistoryState(nav.state) ?? 0);
    writePagerHistory(nav, page, { push: false });
  } else {
    show(0);
  }

  return content;
}
