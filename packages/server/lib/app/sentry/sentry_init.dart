import 'dart:async';

import 'package:sentry/sentry.dart';

import 'package:tentura_server/env.dart';

import 'sentry_benign_filter.dart';
import 'sentry_event_scrub.dart';
import 'sentry_log_bridge.dart';

Future<void> initSentry({
  required Env env,
  required FutureOr<void> Function() appRunner,
}) async {
  if (!env.isSentryEnabled) {
    configureServerLogSink(sentryEnabled: false);
    await appRunner();
    return;
  }

  await Sentry.init(
    (options) => configureServerSentryOptions(options, env),
    appRunner: () async {
      configureServerLogSink(sentryEnabled: true);
      await appRunner();
    },
    // Deliberate: the SDK exposes no public zone-error hook.
    // ignore: invalid_use_of_internal_member
    runZonedGuardedOnError: _onZoneError,
  );
}

void configureServerSentryOptions(SentryOptions options, Env env) {
  options
    ..dsn = env.sentryDsn
    ..environment = env.environment
    ..sendDefaultPii = false
    ..enableLogs = false
    ..tracesSampleRate = env.sentryTracesSampleRate
    ..debug = env.isDebugModeOn
    ..beforeBreadcrumb = scrubPrivatePersonBreadcrumb
    ..beforeSendTransaction = scrubSentryTransaction
    ..ignoreErrors = [
      'SocketException',
    ];
  if (env.sentryRelease.isNotEmpty) {
    options.release = env.sentryRelease;
  }
  if (env.sentryDist.isNotEmpty) {
    options.dist = env.sentryDist;
  }
  options.beforeSend = scrubAndFilterSentryEvent;
}

void _onZoneError(Object error, StackTrace stackTrace) {
  print(error);
  print(stackTrace);
  if (isBenignServerThrowable(error)) {
    return;
  }
  unawaited(Sentry.captureException(error, stackTrace: stackTrace));
}
