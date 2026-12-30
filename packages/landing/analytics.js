// Landing error reporting starts before the app boots. The error-only Sentry
// browser SDK is the landing's only external script (no npm or bundler).
let ready = false;

// Only these public landing scripts are useful in an error report. A frame's
// query, fragment and function name (or an inline frame on an invite URL) can
// contain user data.
const LANDING_SCRIPTS = new Set([
  '/analytics.js', '/app_preload.js', '/auth.js', '/beacon_overlay.js',
  '/bfcache.js', '/browser_compatibility.js', '/invite_entry.js', '/main.js',
  '/onboarding.js', '/preview.js', '/ui.js', '/webview.js',
]);

function safeFrame(frame) {
  const origin = window.location.origin;
  if (typeof frame.filename !== 'string' || !frame.filename.startsWith(`${origin}/`)) return [];
  const path = frame.filename.slice(origin.length).split(/[?#]/, 1)[0];
  if (!LANDING_SCRIPTS.has(path)) return [];
  return [{
    filename: origin + path,
    lineno: typeof frame.lineno === 'number' ? frame.lineno : undefined,
    colno: typeof frame.colno === 'number' ? frame.colno : undefined,
  }];
}

function errorReport(event, environment, release) {
  const frames = event.exception?.values?.[0]?.stacktrace?.frames?.flatMap(safeFrame);
  // Project the SDK event onto an allowlist, rather than trying to redact
  // emails, auth secrets, and IDs from arbitrary error and request strings.
  return {
    event_id: event.event_id,
    timestamp: event.timestamp,
    platform: 'javascript',
    environment,
    release,
    // Ask Sentry Relay not to infer the user IP from the transport connection.
    sdk: { settings: { infer_ip: 'never' } },
    breadcrumbs: event.breadcrumbs
      ?.filter((item) => item.category === 'funnel')
      .map(({ category, message }) => ({ category, message })),
    exception: { values: [{
      type: 'Error',
      value: event.extra?.funnel_event ?? 'Unhandled landing error',
      ...(frames?.length ? { stacktrace: { frames } } : {}),
    }] },
  };
}

function randomHex(byteCount) {
  const bytes = new Uint8Array(byteCount);
  crypto.getRandomValues(bytes);
  return Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
}

export function initAnalytics() {
  if (ready) return;
  const cfg = window.TENTURA || {};
  const dsn = cfg.sentryDsn || '';
  const sentryEnvironment = cfg.sentryEnvironment || '';
  const sentryRelease = cfg.sentryRelease || '';
  const Sentry = window.Sentry;
  if (!dsn || !Sentry) return;
  Sentry.init({
    dsn,
    environment: sentryEnvironment || undefined,
    release: sentryRelease || undefined,
    sendDefaultPii: false,
    sendClientReports: false,
    transportOptions: { fetchOptions: { referrerPolicy: 'no-referrer', credentials: 'omit' } },
    integrations: (defaults) => defaults.filter(({ name }) =>
      name === 'InboundFilters' || name === 'GlobalHandlers'),
    ignoreErrors: ['SocketException'],
    denyUrls: [/extensions\//i, /^chrome:\/\//i, /^moz-extension:/i],
    beforeSend: (event) => errorReport(event, sentryEnvironment || undefined, sentryRelease || undefined),
  });
  ready = true;
}

export function newAttemptId(kind) {
  const prefix = kind === 'google' ? 'G' : kind === 'seed' ? 'S' : 'A';
  return `${prefix}${randomHex(16)}`;
}

// `event` is an application-defined step name, never a user-provided value.
export function track(event) {
  if (!ready) return;
  window.Sentry.addBreadcrumb({ message: `funnel:${event}`, category: 'funnel', level: 'info' });
}

function isUserInputEmailError(err) {
  if (!err || err.name !== 'EmailLinkError') return false;
  return err.userInput === true;
}

/**
 * An expected failure the page shows to the person (a 4xx validation answer:
 * a display name the server rejects, a QA test-login domain it refuses). It
 * is not a fault, so trackError keeps the breadcrumb and opens no Sentry
 * issue (#762, #788). Throwers set `expected: true` on the Error.
 */
export function isExpectedError(err) {
  return Boolean(err) && (err.expected === true || isUserInputEmailError(err));
}

export function trackError(event, err) {
  if (!ready) return;
  const Sentry = window.Sentry;
  Sentry.addBreadcrumb({ category: 'funnel', message: event });
  // User-input validation (empty or malformed email, TENTURA-LANDING-E) and
  // other expected 4xx answers (#762, #788) must not become Sentry issues.
  // Keep breadcrumbs; skip captureException.
  if (isExpectedError(err)) return;
  Sentry.captureException(err, { extra: { funnel_event: event } });
}

export function resetAnalyticsForTests() {
  ready = false;
}

