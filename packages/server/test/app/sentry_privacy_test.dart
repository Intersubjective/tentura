import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:sentry/sentry.dart';
import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/sentry/sentry_event_scrub.dart';
import 'package:tentura_server/app/sentry/sentry_init.dart';
import 'package:tentura_server/app/sentry/sentry_request_context.dart';
import 'package:tentura_server/app/sentry/sentry_request_tracing.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/env.dart';

void main() {
  const dsn = 'https://public@example.invalid/1';

  test(
    'Sentry defaults disable PII and logs and sample 10% of traces',
    () async {
      // Leave the constructor rate unset, but isolate it from the test runner's
      // environment so this exercises the actual fallback.
      final packageConfig = await Isolate.packageConfig;
      final result = await Process.run(
        Platform.resolvedExecutable,
        [
          '--packages=${packageConfig!.toFilePath()}',
          'test/support/sentry_defaults_env_probe.dart',
        ],
        includeParentEnvironment: false,
      ).timeout(const Duration(seconds: 15));
      expect(result.exitCode, 0, reason: '${result.stderr}');
      final options =
          jsonDecode(result.stdout as String) as Map<String, Object?>;
      expect(options['sendDefaultPii'], isFalse);
      expect(options['enableLogs'], isFalse);
      expect(options['tracesSampleRate'], 0.1);
    },
  );

  test('Sentry honors the configured server trace sample rate', () {
    final options = SentryOptions();
    configureServerSentryOptions(
      options,
      Env(sentryDsn: dsn, sentryTracesSampleRate: 0.25),
    );
    expect(options.tracesSampleRate, 0.25);
  });

  test('Sentry error and trace envelopes omit scope and proxy PII', () async {
    final env = Env(sentryDsn: dsn, sentryTracesSampleRate: 1);
    final transport = _RecordingTransport();
    addTearDown(Sentry.close);
    late SentryOptions configured;
    await Sentry.init((options) {
      configureServerSentryOptions(options, env);
      configured = options;
      options.transport = transport;
    });
    expect(Sentry.isEnabled, isTrue);
    expect(configured.beforeSendTransaction, same(scrubSentryTransaction));

    const email = 'alice@example.invalid';
    const scopeIp = '192.0.2.10';
    const proxyIp = '198.51.100.20';
    const remoteAddr = '203.0.113.30';
    const backgroundAccountId = 'Uaccount1234';
    const requestAccountId = 'U0123456789ab';
    await Sentry.configureScope(
      (scope) => scope.setUser(
        SentryUser(
          id: backgroundAccountId,
          email: email,
          ipAddress: scopeIp,
        ),
      ),
    );
    await Sentry.captureException(StateError('background worker failed'));
    await Sentry.configureScope((scope) => scope.setUser(null));

    final failure = StateError('request handler failed');
    final handler = sentryRequestTracing(env: env)((request) async {
      final context = SentryRequestContext.from(request)!;
      await context.hub.configureScope(
        (scope) =>
            scope.addEventProcessor(const _RequestEnvironment(remoteAddr)),
      );
      throw failure;
    });
    await expectLater(
      handler(
        Request(
          'GET',
          Uri.parse('http://localhost/api/v2/session'),
          context: {kContextJwtKey: const JwtEntity(sub: requestAccountId)},
          headers: {
            'X-Forwarded-For': proxyIp,
            'X-Real-IP': proxyIp,
            'Forwarded': 'for="$proxyIp"',
            'Accept': 'application/json',
          },
        ),
      ),
      throwsA(same(failure)),
    );

    expect(transport.events, hasLength(3));
    final transaction = transport.events.whereType<SentryTransaction>().single;
    final background = transport.events.first;
    final requestError = transport.events
        .where(
          (event) => event != background && event is! SentryTransaction,
        )
        .single;
    expect(background.user?.id, backgroundAccountId);
    expect(
      background.exceptions?.single.value,
      contains('background worker failed'),
    );
    expect(
      requestError.exceptions?.single.value,
      contains('request handler failed'),
    );
    for (final event in transport.events) {
      expect(
        jsonEncode(event.toJson()),
        isNot(
          anyOf(
            contains(email),
            contains(scopeIp),
            contains(proxyIp),
            contains(remoteAddr),
            contains(RegExp('"remote_addr"', caseSensitive: false)),
            contains('{{auto}}'),
          ),
        ),
      );
    }
    for (final event in [requestError, transaction]) {
      expect(
        event.user?.id,
        requestAccountId,
        reason: '${event.runtimeType} must retain the JWT subject',
      );
      expect(
        event.request?.headers.map(
          (key, value) => MapEntry(key.toLowerCase(), value),
        ),
        containsPair('accept', 'application/json'),
        reason: '${event.runtimeType} must retain the Accept header',
      );
      expect(
        event.request?.env['SERVER_PROTOCOL'],
        'HTTP/1.1',
        reason: '${event.runtimeType} must retain the safe environment control',
      );
    }
  });
}

/// Supplies request environment data as an SDK integration would, after the
/// middleware attaches its request metadata and before the send hooks run.
class _RequestEnvironment implements EventProcessor {
  const _RequestEnvironment(this.remoteAddr);

  final String remoteAddr;

  @override
  SentryEvent apply(SentryEvent event, Hint hint) {
    final request = event.request!;
    return event
      ..request = SentryRequest(
        url: request.url,
        method: request.method,
        headers: request.headers,
        env: {'REMOTE_ADDR': remoteAddr, 'SERVER_PROTOCOL': 'HTTP/1.1'},
      );
  }
}

class _RecordingTransport implements Transport {
  final events = <SentryEvent>[];

  @override
  Future<SentryId?> send(SentryEnvelope envelope) async {
    events.addAll(
      envelope.items
          .map((item) => item.originalObject)
          .whereType<SentryEvent>(),
    );
    return envelope.header.eventId;
  }
}
