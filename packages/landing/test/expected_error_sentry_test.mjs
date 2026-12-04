// #762 / #788: an expected 4xx validation failure on the landing (a display
// name the server rejects with 400, a QA test login on a domain the server
// refuses with 400) is shown to the person but must not open a Sentry issue. The
// funnel breadcrumb stays; captureException is skipped. Unexpected failures
// (other 4xx such as 403/404/429, 5xx, network) still reach Sentry.
import test from 'node:test';
import assert from 'node:assert/strict';

import { installBrowserFake } from './landing_browser_fake.mjs';

globalThis.window = globalThis;
globalThis.TENTURA = {
  sentryDsn: 'https://example.com/1',
  sentryEnvironment: 'dev',
  sentryRelease: 'landing@1.0.0',
  apiBase: '',
};
const storage = new Map();
globalThis.sessionStorage = {
  getItem: (k) => storage.get(k) ?? null,
  setItem: (k, v) => storage.set(k, v),
  removeItem: (k) => storage.delete(k),
};

const exceptions = [];
const breadcrumbs = [];
globalThis.Sentry = {
  browserTracingIntegration: () => ({}),
  replayIntegration: () => ({}),
  init: () => {},
  getCurrentScope: () => ({ setTag: () => {} }),
  addBreadcrumb: (b) => breadcrumbs.push(b),
  captureMessage: () => {},
  captureException: (err) => exceptions.push(err),
  setUser: () => {},
};

const { initAnalytics, trackError, resetAnalyticsForTests } = await import(
  '../analytics.js'
);
const { saveDisplayName } = await import('../onboarding.js');
const { startTestLogin } = await import('../auth.js');

function reset() {
  exceptions.length = 0;
  breadcrumbs.length = 0;
  resetAnalyticsForTests();
  initAnalytics();
}

function respond(status, body = {}) {
  globalThis.fetch = async () => ({
    ok: status >= 200 && status < 300,
    status,
    json: async () => body,
  });
}

async function rejection(promise) {
  try {
    await promise;
  } catch (err) {
    return err;
  }
  assert.fail('expected a rejection');
}

test('trackError skips captureException for an error marked expected', () => {
  reset();
  const err = new Error('shown to the person');
  err.expected = true;
  trackError('some_error', err);
  assert.equal(exceptions.length, 0);
  assert.equal(breadcrumbs.length, 1);
  assert.equal(breadcrumbs[0].message, 'some_error');
  trackError('some_error', new Error('a fault'));
  assert.equal(exceptions.length, 1);
});

// #762
test('a 400 from the display-name save shows the message without a Sentry issue', async () => {
  reset();
  respond(400, { error: 'displayName must be 3..32 chars' });
  const err = await rejection(saveDisplayName('x'));
  assert.equal(
    err.message,
    'That name could not be saved. Use 3 to 32 characters and try again.',
  );
  trackError('signup_name_error', err);
  assert.equal(exceptions.length, 0);
  assert.equal(breadcrumbs.length, 1);
  assert.equal(breadcrumbs[0].message, 'signup_name_error');
});

test('a 5xx from the display-name save is still a Sentry issue', async () => {
  reset();
  respond(500);
  const err = await rejection(saveDisplayName('Valid name'));
  assert.equal(err.message, 'Could not save your name. Try again.');
  trackError('signup_name_error', err);
  assert.equal(exceptions.length, 1);
});

test('a network failure on the display-name save is still a Sentry issue', async () => {
  reset();
  globalThis.fetch = async () => {
    throw new TypeError('Failed to fetch');
  };
  const err = await rejection(saveDisplayName('Valid name'));
  trackError('signup_name_error', err);
  assert.equal(exceptions.length, 1);
});

// #788: only 400 (refused QA domain or malformed address) is the expected
// answer. 404 means QA_SIMPLE_LOGIN_MODE is off on a server whose landing
// shows the button (config mismatch), 403/429/other 4xx are faults too.
test('a 400 from QA test login shows the message without a Sentry issue', async () => {
  reset();
  respond(400, { error: 'domain_not_allowed' });
  const err = await rejection(startTestLogin({ email: 'u@example.com' }));
  assert.equal(err.name, 'EmailLinkError');
  assert.equal(
    err.message,
    'Test login failed. Check the email domain and try again.',
  );
  const { setLocale } = await import('../onboarding.js');
  setLocale('ru');
  const errRu = await rejection(startTestLogin({ email: 'u@example.com' }));
  assert.equal(
    errRu.message,
    'Тестовый вход не удался. Проверьте домен почты и попробуйте ещё раз.',
  );
  setLocale('en');
  trackError('qa_test_login_error', err);
  assert.equal(exceptions.length, 0);
  assert.equal(breadcrumbs.length, 1);
  assert.equal(breadcrumbs[0].message, 'qa_test_login_error');
});

// #788 round 2 (TENTURA-LANDING-R on /invite/): a QA test login on an
// invite page whose invite is already used or expired. The server answers 409
// with the invite reason (it used to answer 500); the page shows the invite
// message and no Sentry issue opens.
for (const [error, message] of [
  ['invite_used', 'This invite has already been used.'],
  ['invite_expired', 'This invite has expired.'],
  ['invite_invalid', "This invite can't be opened"],
  [undefined, "This invite can't be opened"],
]) {
  test(`a 409 ${error ?? 'without a reason'} from QA test login shows the invite message without a Sentry issue`, async () => {
    reset();
    respond(409, { error });
    const err = await rejection(
      startTestLogin({ email: 'u@test.tentura.local', code: 'Iused' }),
    );
    assert.equal(err.name, 'EmailLinkError');
    assert.equal(err.message, message);
    trackError('qa_test_login_error', err);
    assert.equal(exceptions.length, 0);
    assert.equal(breadcrumbs.length, 1);
  });
}

for (const status of [403, 404, 429, 503]) {
  test(`a ${status} from QA test login is still a Sentry issue`, async () => {
    reset();
    respond(status);
    const err = await rejection(startTestLogin({ email: 'u@test.tentura.local' }));
    assert.equal(err.name, 'EmailLinkError');
    trackError('qa_test_login_error', err);
    assert.equal(exceptions.length, 1);
  });
}

test('a network failure on QA test login is still a Sentry issue', async () => {
  reset();
  globalThis.fetch = async () => {
    throw new TypeError('Failed to fetch');
  };
  const err = await rejection(startTestLogin({ email: 'u@test.tentura.local' }));
  trackError('qa_test_login_error', err);
  assert.equal(exceptions.length, 1);
});

for (const [label, formSelector, endpoint] of [
  ['email sign-in', '.email-auth', '/api/v2/auth/email/start'],
  ['QA test login', '.qa-test-login', '/api/v2/auth/email/test-login'],
]) {
  test(`invite conflicts appear inline without Sentry during ${label}`, async () => {
    const code = 'I806d29daebbe';
    let error;
    const posted = [];
    const card = installBrowserFake({
      pathname: `/invite/${code}`,
      fetchResponse: async (url, options) => {
        if (url === '/wasm-preload-manifest.json') return { ok: false, status: 404 };
        if (url === `/api/v2/invite/${code}/preview`) {
          return {
            ok: true,
            status: 200,
            json: async () => ({
              codeStatus: 'available',
              callerStatus: 'anonymous',
              suggestedAction: 'accept-as-new',
              inviter: { displayName: 'Morgan' },
            }),
          };
        }
        posted.push([url, options.method, JSON.parse(options.body)]);
        return { ok: false, status: 409, json: async () => ({ error }) };
      },
    });
    Object.assign(TENTURA, {
      qaTestLogin: true,
      sentryDsn: 'https://example.com/1',
      sentryEnvironment: 'dev',
      sentryRelease: 'landing@1.0.0',
    });
    reset();
    await import(`../main.js?invite-conflict-${formSelector.slice(1)}`);
    for (let frame = 0; frame < 50 && !card.querySelector(formSelector); frame += 1) {
      await new Promise((resolve) => setTimeout(resolve, 5));
    }
    const form = card.querySelector(formSelector);
    assert.ok(form, 'the invite page offers the sign-in form');
    const email = 'reader@test.tentura.local';
    form.querySelector('input').value = email;
    const results = [];
    const messages = [
      ['invite_used', 'This invite has already been used.'],
      ['invite_expired', 'This invite has expired.'],
      ['invite_invalid', "This invite can't be opened"],
      ['unknown_reason', "This invite can't be opened"],
    ];
    for (const [reason] of messages) {
      error = reason;
      await form.listeners.submit[0]({ preventDefault() {} });
      results.push(form.querySelector('.error').textContent);
    }

    assert.deepEqual(posted, messages.map(() => [
      endpoint, 'POST', { email, inviteCode: code },
    ]));
    assert.deepEqual(
      { messages: results, sentryEvents: exceptions.length },
      { messages: messages.map(([, message]) => message), sentryEvents: 0 },
    );
  });
}
