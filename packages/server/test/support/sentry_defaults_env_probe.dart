import 'dart:convert';

import 'package:injectable/injectable.dart' show Environment;
import 'package:sentry/sentry.dart';

import 'package:tentura_server/app/sentry/sentry_init.dart';
import 'package:tentura_server/env.dart';

void main() {
  final options = SentryOptions();
  configureServerSentryOptions(
    options,
    Env(
      environment: Environment.test,
      sentryDsn: 'https://public@example.invalid/1',
      printEnv: false,
    ),
  );
  print(
    jsonEncode({
      'sendDefaultPii': options.sendDefaultPii,
      'enableLogs': options.enableLogs,
      'tracesSampleRate': options.tracesSampleRate,
    }),
  );
}
