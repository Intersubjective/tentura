import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:tentura/consts.dart';

import 'drift_worker_error.dart';
import 'js_error_details.dart';
import 'sentry_benign_filter.dart';

const sentryDsn = String.fromEnvironment('SENTRY_DSN');
const sentryEnvironment = String.fromEnvironment(
  'SENTRY_ENVIRONMENT',
  defaultValue: 'development',
);
const sentryRelease = String.fromEnvironment('SENTRY_RELEASE');
const sentryDist = String.fromEnvironment('SENTRY_DIST');

/// Expected UX / network errors are not Sentry issues: `No Internet connection`
/// (offline), `Description is required` (validation), `Id not found` (missing
/// id) and screen-load diagnostics with `kind=network`. They are dropped in
/// `beforeSend` and at the `reportUserFacingError` / `reportSentryMessage`
/// seams; the full rules live in `sentry_benign_filter.dart`. Real failures
/// still report.
void configureSentryOptions(SentryFlutterOptions options) {
  options
    ..dsn = sentryDsn
    ..environment = sentryEnvironment
    ..sendDefaultPii = false
    ..enableLogs = false
    // Sentry's Flutter enricher reads LicenseRegistry to list package names.
    // That loads the web `NOTICES` asset; a failed/transient fetch becomes an
    // uncaught secondary error (TENTURA-CLIENT-2E). Versions are always
    // "unknown" anyway — skip the expensive/fragile package scan.
    ..reportPackages = false
    ..tracesSampleRate = 0.1
    ..captureFailedRequests = false
    ..debug = false
    ..ignoreErrors = [
      'SocketException',
    ];

  if (sentryRelease.isNotEmpty) {
    options.release = sentryRelease;
  }
  if (sentryDist.isNotEmpty) {
    options.dist = sentryDist;
  }

  _configureTracePropagation(options);

  options
    ..beforeSend = (event, hint) {
      if (isBenignSentryEvent(event, hint)) {
        return null;
      }
      annotateJsErrorEvent(event, readJsErrorDetails);
      if (event.exceptions case [final exception]) {
        final diagnostic = driftWorkerErrorDiagnostic(
          type: exception.type,
          value: exception.value,
          mechanism: exception.mechanism?.type,
          framePaths: () =>
              exception.stackTrace?.frames.map((frame) => frame.absPath) ??
              const [],
        );
        if (diagnostic != null) {
          exception.value = diagnostic;
        }
      }
      _scrubUser(event);
      return event;
    }
    ..beforeSendTransaction = (transaction, _) {
      _scrubUser(transaction);
      return transaction;
    };
}

void _scrubUser(SentryEvent event) {
  if (event.user case final user?) {
    event.user = SentryUser(id: user.id, username: user.username);
  }
}

void _configureTracePropagation(SentryFlutterOptions options) {
  if (kServerName.isEmpty) {
    return;
  }
  final origin = Uri.parse(kServerName).origin;
  options.tracePropagationTargets
    ..clear()
    ..addAll([
      origin,
      '$origin$kPathGraphQLEndpoint',
      '$origin$kPathGraphQLEndpointV2',
    ]);
}
