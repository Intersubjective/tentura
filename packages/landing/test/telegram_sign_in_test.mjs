// "Continue with Telegram" on the landing: where the button shows and where it
// must not, where it leads, what a cancelled or failed Telegram sign-in says,
// and that Google sign-in stays as it was.
import assert from 'node:assert/strict';
import test from 'node:test';
import vm from 'node:vm';
import { readFileSync } from 'node:fs';

import { resetAnalyticsForTests } from '../analytics.js';
import { installBrowserFake } from './landing_browser_fake.mjs';

const origin = 'https://tentura.test';
const code = 'Iabc123';
const invitePath = `/invite/${code}`;
// Reserved characters make a lost or double URL encoding observable.
const requestId = 'Brequest+one&two#three';
const anonymous = {
  codeStatus: 'available',
  callerStatus: 'anonymous',
  suggestedAction: 'accept-as-new',
  inviter: { id: 'U1', displayName: 'Morgan' },
};

const labels = {
  en: {
    google: 'Continue with Google',
    telegram: 'Continue with Telegram',
    existing: 'I already have an account',
  },
  ru: {
    google: 'Продолжить через Google',
    telegram: 'Продолжить через Telegram',
    existing: 'У меня уже есть аккаунт',
  },
};

let renders = 0;

/** Loads main.js for one address, optionally with another user agent. */
async function render(pathname, { search = '', config = {}, userAgent } = {}) {
  const card = installBrowserFake({
    pathname,
    search,
    config,
    preview: anonymous,
  });
  if (userAgent) {
    Object.defineProperty(globalThis, 'navigator', {
      value: { userAgent, language: 'en-US', languages: ['en-US'] },
      configurable: true,
    });
  }
  renders += 1;
  await import(`../main.js?telegram-sign-in-${renders}`);
  for (let i = 0; i < 100 && card.children.length === 0; i += 1) {
    await new Promise((resolve) => setTimeout(resolve, 5));
  }
  assert.ok(card.querySelector('h1'), `${pathname} rendered no page`);
  return card;
}

const elements = (card, tag) => card.querySelectorAll(tag);
const visible = (card, tag, text) =>
  elements(card, tag).filter(
    (node) => node.textContent === text && node.isShownIn(card),
  );

function oneVisible(card, tag, text) {
  const found = visible(card, tag, text);
  assert.equal(found.length, 1, `expected one visible <${tag}> "${text}"`);
  return found[0];
}

const linkUrl = (card, text) =>
  new URL(oneVisible(card, 'a', text).getAttribute('href'), origin);

/** Any link to a provider, shown or hidden, under any label. */
const providerLinks = (card, slug) =>
  elements(card, 'a').filter((a) =>
    String(a.getAttribute('href')).includes(`/api/auth/${slug}/`),
  );

/** The element rendered directly after `node` under the same parent. */
function neighbours(card, node) {
  let found;
  card.walk((parent) => {
    const siblings = parent.children.filter((c) => c.nodeType === 1);
    const i = siblings.indexOf(node);
    if (i >= 0) found = { before: siblings[i - 1], after: siblings[i + 1] };
  });
  assert.ok(found, 'the element is not on the page');
  return found;
}

/** The three places that offer sign-in buttons. */
const places = [
  { name: 'the start page', path: '/', open: false },
  { name: 'the invite page', path: invitePath, open: false },
  { name: 'the existing-account options', path: invitePath, open: true },
];

async function renderPlace(place, lang, config) {
  const card = await render(place.path, { search: `?lang=${lang}`, config });
  if (place.open) oneVisible(card, 'button', labels[lang].existing).click();
  return card;
}

/** Guards an "is absent" check: the button must exist when nothing hides it. */
async function assertOfferedInAnOrdinaryBrowser() {
  for (const path of ['/', invitePath]) {
    const card = await render(path, { config: { telegramEnabled: true } });
    oneVisible(card, 'a', labels.en.telegram);
  }
}

for (const lang of ['en', 'ru']) {
  for (const place of places) {
    test(`Telegram comes directly after Google on ${place.name} (${lang})`, async () => {
      const card = await renderPlace(place, lang, { telegramEnabled: true });
      const google = oneVisible(card, 'a', labels[lang].google);
      const telegram = oneVisible(card, 'a', labels[lang].telegram);
      assert.equal(neighbours(card, google).after, telegram);
    });

    test(`with Google off, Telegram takes its place on ${place.name} (${lang})`, async () => {
      const card = await renderPlace(place, lang, {
        googleEnabled: false,
        telegramEnabled: true,
      });
      const telegram = oneVisible(card, 'a', labels[lang].telegram);
      const emailForm = elements(card, '.email-auth').find((f) => f.isShownIn(card));
      assert.ok(emailForm, 'no visible email form');
      assert.equal(neighbours(card, telegram).after, emailForm);
      assert.equal(providerLinks(card, 'google').length, 0);
    });
  }
}

for (const [name, config] of [
  ['turned off', { telegramEnabled: false }],
  ['not configured', {}],
  ['suppressed by email-only QA', { telegramEnabled: true, emailOnlyQa: true }],
]) {
  test(`no Telegram button anywhere when Telegram sign-in is ${name}`, async () => {
    await assertOfferedInAnOrdinaryBrowser();
    for (const place of places) {
      const card = await renderPlace(place, 'en', config);
      assert.equal(visible(card, 'a', labels.en.telegram).length, 0, place.name);
      assert.equal(providerLinks(card, 'telegram').length, 0, place.name);
    }
  });
}

const iphone =
  'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko)';
const android =
  'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Mobile Safari/537.36';
const safariEscape = ['button', 'Copy link & open in Safari'];
const androidEscape = ['a', 'Open in your browser'];

for (const { name, userAgent, globals = [], escape } of [
  {
    name: "Instagram's browser",
    userAgent: `${iphone} Mobile/15E148 Instagram 300.0`,
    escape: safariEscape,
  },
  {
    name: "Telegram's Android user agent",
    userAgent: `${android} Telegram-Android/11.0`,
    escape: androidEscape,
  },
  {
    name: "Telegram's injected Android global",
    userAgent: android,
    globals: ['TelegramWebview'],
    escape: androidEscape,
  },
  {
    name: "Telegram's injected iOS globals",
    userAgent: `${iphone} Version/18.0 Mobile/15E148 Safari/604.1`,
    globals: ['TelegramWebviewProxy', 'TelegramWebviewProxyProto'],
    escape: safariEscape,
  },
]) {
  test(`${name} gets email and the browser escape, not provider buttons`, async () => {
    await assertOfferedInAnOrdinaryBrowser();
    for (const global of globals) globalThis[global] = {};
    try {
      for (const place of places) {
        const card = await render(place.path, {
          userAgent,
          config: { telegramEnabled: true },
        });
        if (place.open) oneVisible(card, 'button', labels.en.existing).click();
        for (const slug of ['telegram', 'google']) {
          assert.equal(providerLinks(card, slug).length, 0, `${place.name} ${slug}`);
          assert.equal(visible(card, 'a', labels.en[slug]).length, 0, place.name);
        }
        assert.ok(
          elements(card, '.email-auth').some((f) => f.isShownIn(card)),
          `${place.name} has no email form`,
        );
        assert.ok(visible(card, ...escape).length > 0, `${place.name} has no escape`);
      }
    } finally {
      for (const global of globals) delete globalThis[global];
    }
  });
}

function assertTelegramAttempt(url) {
  const attempt = url.searchParams.get('auth_attempt_id') ?? '';
  assert.match(attempt, /^[A-Za-z0-9_-]{8,64}$/);
  assert.doesNotMatch(attempt, /^[GS]/);
  return attempt;
}

for (const [name, apiBase, apiOrigin] of [
  ['the landing origin', '', origin],
  ['a separate API origin', 'https://api.tentura.test', 'https://api.tentura.test'],
]) {
  for (const [context, query, expected] of [
    ['with a Request', `?r=${encodeURIComponent(requestId)}&lang=ru`, [requestId]],
    ['without a Request', '?lang=ru', []],
  ]) {
    test(`an invite's Telegram link on ${name} ${context} returns to that invite`, async () => {
      const card = await render(invitePath, {
        search: query,
        config: { telegramEnabled: true, apiBase },
      });
      const url = linkUrl(card, labels.ru.telegram);
      assert.equal(url.origin, apiOrigin);
      assert.equal(url.pathname, '/api/auth/telegram/start');
      assert.deepEqual(
        [...url.searchParams.keys()].sort(),
        ['auth_attempt_id', 'invite', 'returnTo'],
      );
      assert.equal(url.searchParams.get('invite'), code);
      const attempt = assertTelegramAttempt(url);
      const back = new URL(url.searchParams.get('returnTo'));
      assert.equal(back.origin, apiOrigin);
      assert.equal(back.pathname, invitePath);
      assert.equal(back.hash, '');
      assert.deepEqual(back.searchParams.getAll('r'), expected);
      assert.equal(back.searchParams.get('lang'), 'ru');
      assert.equal(back.searchParams.get('auth_attempt_id'), attempt);
    });
  }
}

test("the start page's Telegram link carries an attempt id and no invite", async () => {
  const card = await render('/', { config: { telegramEnabled: true } });
  const url = linkUrl(card, labels.en.telegram);
  assert.equal(url.origin, origin);
  assert.equal(url.pathname, '/api/auth/telegram/start');
  assert.equal(url.searchParams.get('invite'), null);
  assert.equal(url.searchParams.get('returnTo'), null);
  assertTelegramAttempt(url);
});

test("Google's sign-in link is the same whether or not Telegram is on", async () => {
  for (const telegramEnabled of [false, true]) {
    for (const path of ['/', invitePath]) {
      const card = await render(path, {
        search: `?r=${encodeURIComponent(requestId)}&lang=ru`,
        config: { telegramEnabled },
      });
      // The Telegram-on half only means something if Telegram is really there.
      assert.equal(
        visible(card, 'a', labels.ru.telegram).length,
        telegramEnabled ? 1 : 0,
      );
      const url = linkUrl(card, labels.ru.google);
      assert.equal(url.origin, origin);
      assert.equal(url.pathname, '/api/auth/google/start');
      assert.deepEqual(
        [...url.searchParams.keys()].sort(),
        path === '/' ? ['auth_attempt_id'] : ['auth_attempt_id', 'invite', 'returnTo'],
      );
      const attempt = url.searchParams.get('auth_attempt_id');
      assert.match(attempt, /^G[A-Za-z0-9_-]{7,63}$/);
      if (path === '/') continue;
      assert.equal(url.searchParams.get('invite'), code);
      const back = new URL(url.searchParams.get('returnTo'));
      assert.equal(back.origin, origin);
      assert.equal(back.pathname, invitePath);
      assert.equal(back.hash, '');
      assert.deepEqual(
        [...back.searchParams].sort(),
        [['auth_attempt_id', attempt], ['lang', 'ru'], ['r', requestId]],
      );
    }
  }
});

/** The non-empty error lines the reader sees. */
async function alerts(path, authError, lang) {
  const card = await render(path, {
    search: `?auth_error=${authError}&lang=${lang}`,
    config: { telegramEnabled: true },
  });
  const found = [];
  card.walk((node) => {
    if (node.attrs?.role !== 'alert' || !node.isShownIn(card)) return;
    if (node.textContent) found.push(node.textContent);
  });
  return found;
}

const messages = {
  telegram_cancelled: {
    en: 'Telegram sign-in was cancelled.',
    ru: 'Вход через Telegram отменён.',
  },
  telegram_failed: {
    en: 'Telegram sign-in failed. Please try again.',
    ru: 'Не удалось войти через Telegram. Попробуйте ещё раз.',
  },
};

for (const [authError, texts] of Object.entries(messages)) {
  for (const [lang, text] of Object.entries(texts)) {
    test(`${authError} is explained on the start and invite pages (${lang})`, async () => {
      for (const path of ['/', invitePath]) {
        assert.deepEqual(await alerts(path, authError, lang), [text], path);
      }
    });
  }
}

test('only known sign-in errors show a message', async () => {
  for (const path of ['/', invitePath]) {
    assert.deepEqual(
      await alerts(path, 'telegram_failed', 'en'),
      [messages.telegram_failed.en],
      path,
    );
    for (const lang of ['en', 'ru']) {
      assert.deepEqual(await alerts(path, 'telegram_other', lang), [], `${path} ${lang}`);
    }
    assert.deepEqual(
      await alerts(path, 'google_cancelled', 'en'),
      ['Google sign-in was cancelled.'],
      path,
    );
    assert.deepEqual(
      await alerts(path, 'google_failed', 'en'),
      ['Google sign-in failed. Please try again.'],
      path,
    );
  }
});

test('each provider button records its own funnel step when clicked', async () => {
  const breadcrumbs = [];
  globalThis.Sentry = {
    init() {},
    addBreadcrumb: (b) => breadcrumbs.push(b.message),
    captureException() {},
    captureMessage() {},
  };
  resetAnalyticsForTests();
  try {
    for (const path of ['/', invitePath]) {
      const card = await render(path, {
        config: { telegramEnabled: true, sentryDsn: 'https://example.com/1' },
      });
      for (const [provider, other] of [['google', 'telegram'], ['telegram', 'google']]) {
        const link = oneVisible(card, 'a', labels.en[provider]);
        breadcrumbs.length = 0;
        link.click();
        assert.ok(breadcrumbs.includes(`funnel:${provider}_start_clicked`), provider);
        assert.ok(!breadcrumbs.includes(`funnel:${other}_start_clicked`), provider);
      }
    }
  } finally {
    delete globalThis.Sentry;
    resetAnalyticsForTests();
  }
});

const source = (name) => readFileSync(new URL(`../${name}`, import.meta.url), 'utf8');

test('the Telegram button uses only a local icon and loads no assets from Telegram', async () => {
  for (const path of ['/', invitePath]) {
    const card = await render(path, { config: { telegramEnabled: true } });
    oneVisible(card, 'a', labels.en.telegram);
    for (const tag of ['script', 'link', 'img']) {
      for (const node of elements(card, tag)) {
        if (tag === 'img' && node.attrs.src === '/invite/images/telegram.svg') continue;
        assert.doesNotMatch(JSON.stringify(node.attrs), /telegram|\/\/t\.me/i);
      }
    }
  }
  const telegramHost =
    /\/\/([\w-]+\.)*(telegram\.(org|me|dog)|t\.me|telegram-cdn\.org|telesco\.pe)\b/i;
  for (const name of ['index.html', 'main.js', 'onboarding.js', 'config.js', 'styles.css']) {
    assert.doesNotMatch(source(name), telegramHost, name);
  }
});

/** True when some line matching `a` sits directly beside one matching `b`. */
function adjacentLines(text, a, b) {
  const lines = text.split('\n');
  return lines.some(
    (line, i) => a.test(line) && (b.test(lines[i - 1] ?? '') || b.test(lines[i + 1] ?? '')),
  );
}

for (const name of ['config.js', 'config.local.example.js']) {
  test(`${name} ships with Telegram sign-in off, listed beside Google`, () => {
    const window = {};
    vm.runInNewContext(source(name), { window });
    assert.equal(window.TENTURA.telegramEnabled, false);
    assert.ok(
      adjacentLines(source(name), /^\s*telegramEnabled: false\b/, /^\s*googleEnabled:/),
    );
  });
}

test('the README documents telegramEnabled beside googleEnabled', () => {
  const readme = source('README.md');
  assert.ok(
    adjacentLines(readme, /^\s*telegramEnabled: false,/, /^\s*googleEnabled:/),
    'config snippet',
  );
  assert.ok(
    adjacentLines(
      readme,
      /^\|\s*`telegramEnabled`\s*\|.*\|\s*`false`\s*\|\s*$/,
      /^\|\s*`googleEnabled`/,
    ),
    'key table',
  );
});
