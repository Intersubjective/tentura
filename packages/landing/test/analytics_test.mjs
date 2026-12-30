import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

function installBrowserGlobals() {
  globalThis.window = globalThis;
  globalThis.location = { origin: 'https://dev.tentura.io' };
  globalThis.TENTURA = { sentryDsn: '' };
  globalThis.Sentry = undefined;
}

test('newAttemptId uses method prefix', async () => {
  installBrowserGlobals();
  const { newAttemptId, resetAnalyticsForTests } = await import('../analytics.js');
  resetAnalyticsForTests();
  assert.match(newAttemptId('google'), /^G[0-9a-f]+$/);
  assert.match(newAttemptId('seed'), /^S[0-9a-f]+$/);
});

test('track is no-op when Sentry is absent', async () => {
  installBrowserGlobals();
  const { track, resetAnalyticsForTests } = await import('../analytics.js');
  resetAnalyticsForTests();
  assert.equal(track('landing_view'), undefined);
});

test('trackError skips captureException for empty-email EmailLinkError', async () => {
  installBrowserGlobals();
  globalThis.TENTURA = {
    sentryDsn: 'https://example.com/1',
    sentryEnvironment: 'dev',
    sentryRelease: 'landing@1.0.0',
    apiBase: '',
  };
  const exceptions = [];
  globalThis.Sentry = {
    browserTracingIntegration: () => ({}),
    replayIntegration: () => ({}),
    init: () => {},
    getCurrentScope: () => ({ setTag: () => {} }),
    addBreadcrumb: () => {},
    captureMessage: () => {},
    captureException: (err) => exceptions.push(err),
    setUser: () => {},
  };
  const { initAnalytics, trackError, resetAnalyticsForTests } = await import(
    '../analytics.js'
  );
  resetAnalyticsForTests();
  initAnalytics();
  const err = new Error('Please enter your email.');
  err.name = 'EmailLinkError';
  err.userInput = true;
  trackError('qa_test_login_error', err);
  assert.equal(exceptions.length, 0);
  const real = new Error('Could not reach the server (x).');
  real.name = 'EmailLinkError';
  trackError('qa_test_login_error', real);
  assert.equal(exceptions.length, 1);
});

test('trackError skips captureException for a malformed-email EmailLinkError', async () => {
  installBrowserGlobals();
  globalThis.TENTURA = {
    sentryDsn: 'https://example.com/1',
    sentryEnvironment: 'dev',
    sentryRelease: 'landing@1.0.0',
    apiBase: '',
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
  let calls = 0;
  globalThis.fetch = async () => {
    calls++;
    return { ok: true, json: async () => ({ ok: true }) };
  };
  const { initAnalytics, trackError, resetAnalyticsForTests } = await import(
    '../analytics.js'
  );
  const { startEmailMagicLink, EmailLinkError } = await import('../auth.js');
  resetAnalyticsForTests();
  initAnalytics();
  // The error main.js actually receives for a typo like "nope".
  const typo = await startEmailMagicLink({ email: 'nope' }).catch((e) => e);
  assert.ok(typo instanceof EmailLinkError);
  assert.equal(typo.userInput, true);
  trackError('email_start_error', typo);
  const empty = await startEmailMagicLink({ email: '  ' }).catch((e) => e);
  trackError('email_start_error', empty);
  assert.equal(exceptions.length, 0);
  assert.equal(breadcrumbs.length, 2);
  assert.equal(calls, 0);
  // Server/network failures are still real issues.
  trackError('email_start_error', new EmailLinkError('Something went wrong. Please try again.'));
  assert.equal(exceptions.length, 1);
});

test('initAnalytics wires Sentry when DSN present', async () => {
  installBrowserGlobals();
  globalThis.TENTURA = {
    sentryDsn: 'https://example.com/1',
    sentryEnvironment: 'dev',
    sentryRelease: 'landing@1.0.0',
    apiBase: '',
  };
  const messages = [];
  const breadcrumbs = [];
  globalThis.Sentry = {
    browserTracingIntegration: () => ({}),
    replayIntegration: () => ({}),
    init: (opts) => {
      globalThis.__sentryInit = opts;
    },
    getCurrentScope: () => ({
      setTag: () => {},
    }),
    addBreadcrumb: (b) => breadcrumbs.push(b),
    captureMessage: (m) => messages.push(m),
    captureException: () => {},
    setUser: () => {},
  };
  const { initAnalytics, track, resetAnalyticsForTests } = await import('../analytics.js');
  resetAnalyticsForTests();
  initAnalytics();
  track('landing_view');
  assert.equal(messages.length, 0);
  assert.equal(breadcrumbs.length, 1);
  assert.equal(breadcrumbs[0].message, 'funnel:landing_view');
  assert.equal(breadcrumbs[0].category, 'funnel');
  assert.equal(globalThis.__sentryInit.sendDefaultPii, false);
});

test('landing loads the error-only SDK without a page referrer', () => {
  const html = readFileSync(new URL('../index.html', import.meta.url), 'utf8');
  const sdk = html.match(/<script\b[^>]*browser\.sentry-cdn\.com[^>]*>/g);
  assert.equal(sdk.length, 1);
  assert.match(sdk[0], /\/bundle\.min\.js"/);
  assert.match(sdk[0], /referrerpolicy="no-referrer"/);
});

test('Sentry keeps error capture without replay, tracing, logs or session tracking', async () => {
  installBrowserGlobals();
  globalThis.TENTURA = { sentryDsn: 'https://example.com/1' };
  let options;
  let replayCalls = 0;
  globalThis.Sentry = {
    init: (opts) => { options = opts; },
    replayIntegration: () => { replayCalls += 1; return {}; },
    browserTracingIntegration: () => ({}),
  };
  const { initAnalytics, resetAnalyticsForTests } = await import('../analytics.js');
  resetAnalyticsForTests();
  initAnalytics();
  assert.equal(replayCalls, 0);
  assert.ok(!options.replaysSessionSampleRate && !options.replaysOnErrorSampleRate);
  assert.ok(!options.tracesSampleRate && !options.enableLogs);
  assert.equal(options.sendClientReports, false);
  const defaults = ['InboundFilters', 'GlobalHandlers', 'Breadcrumbs', 'HttpContext', 'BrowserSession'];
  assert.deepEqual(options.integrations(defaults.map((name) => ({ name }))), [
    { name: 'InboundFilters' }, { name: 'GlobalHandlers' },
  ]);
  assert.deepEqual(options.transportOptions.fetchOptions, {
    referrerPolicy: 'no-referrer', credentials: 'omit',
  });
});

test('the error hook sends only safe diagnostics, even for an SDK-enriched event', async () => {
  installBrowserGlobals();
  globalThis.TENTURA = { sentryDsn: 'https://example.com/1', sentryEnvironment: 'dev', sentryRelease: 'landing@1.0.0' };
  let options;
  globalThis.Sentry = {
    init: (opts) => { options = opts; },
    browserTracingIntegration: () => ({}),
    replayIntegration: () => ({}),
  };
  const { initAnalytics, resetAnalyticsForTests } = await import('../analytics.js');
  resetAnalyticsForTests();
  initAnalytics();
  const privateData = '198.51.100.11 someone@example.com invite-secret';
  const inviteUrl = `${location.origin}/invite/invite-secret?email=someone@example.com`;
  const frame = { filename: `${location.origin}/main.js`, lineno: 31, colno: 9 };
  const uiFrame = { ...frame, filename: `${location.origin}/ui.js` };
  const event = options.beforeSend({
    event_id: 'a'.repeat(32), timestamp: 123, platform: 'javascript',
    user: { id: 'account-id', ip_address: '198.51.100.11', email: 'someone@example.com' },
    request: { url: inviteUrl, headers: { Cookie: privateData } },
    contexts: { browser: { name: privateData } },
    tags: { auth_attempt_id: 'attempt-id', visit_id: 'visit-id' },
    extra: { funnel_event: 'preview_error', response: privateData },
    transaction: inviteUrl,
    message: privateData,
    breadcrumbs: [
      { category: 'funnel', message: 'funnel:landing_view', data: { details: privateData } },
      { category: 'fetch', message: inviteUrl },
    ],
    exception: { values: [{
      type: privateData, value: privateData, mechanism: { data: { details: privateData } },
      stacktrace: { frames: [
        { filename: inviteUrl },
        { ...frame, filename: `${frame.filename}?token=invite-secret#private`, function: privateData },
        { ...uiFrame, filename: `${uiFrame.filename}?token=invite-secret` },
        { ...frame, filename: 'https://third-party.test/main.js' },
      ] },
    }] },
  });
  assert.deepEqual(event, {
    event_id: 'a'.repeat(32), timestamp: 123, platform: 'javascript',
    environment: 'dev', release: 'landing@1.0.0',
    sdk: { settings: { infer_ip: 'never' } },
    breadcrumbs: [{ category: 'funnel', message: 'funnel:landing_view' }],
    exception: { values: [{ type: 'Error', value: 'preview_error', stacktrace: { frames: [frame, uiFrame] } }] },
  });
  const uncaught = options.beforeSend({ message: privateData });
  assert.deepEqual(uncaught.exception.values, [{ type: 'Error', value: 'Unhandled landing error' }]);
  assert.doesNotMatch(JSON.stringify(uncaught), /someone@example\.com/);
});
