@Tags(['pg'])
library;

import 'dart:convert';

import 'package:postgres/postgres.dart' show ServerException;
import 'package:sentry/sentry.dart';
import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/sentry/sentry_init.dart';
import 'package:tentura_server/app/sentry/sentry_request_tracing.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/env.dart';

import '../support/disposable_pg_target.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_SENTRY_REQUEST_PRIVACY_TEST_DB',
    defaultNamePrefix: 'tentura_test_sentry_request_privacy',
  );
  final unavailable = await pgSkipReason(target);
  late final DisposablePgWriterSession session;
  setUpAll(() async {
    session = await setUpDisposablePgWriter(target: target);
    addTearDown(() => tearDownDisposablePgWriter(session: session));
  });

  test(
    'Database-backed request errors and traces retain safe account and request metadata',
    () async {
      const accountId = 'U0123456789ab';
      const email = 'alice@example.invalid';
      const scopeIp = '192.0.2.10';
      const proxyIp = '198.51.100.20';
      final env = Env(
        sentryDsn: 'https://public@example.invalid/1',
        sentryTracesSampleRate: 1,
      );
      final transport = _RecordingTransport();
      addTearDown(Sentry.close);
      await Sentry.init((options) {
        configureServerSentryOptions(options, env);
        options.transport = transport;
      });
      expect(Sentry.isEnabled, isTrue);
      await Sentry.configureScope(
        (scope) => scope.setUser(
          SentryUser(email: email, ipAddress: scopeIp),
        ),
      );

      final handler = sentryRequestTracing(env: env)((_) async {
        // Force a real PostgreSQL error with a detail that must not be sent.
        await session.writer.execute('''
          DO \$\$ BEGIN
            RAISE check_violation USING MESSAGE = 'request write failed',
              DETAIL = 'row contained $email';
          END \$\$;
        ''');
        return Response.ok('unexpected success');
      });
      await expectLater(
        handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v2/session'),
            context: {kContextJwtKey: const JwtEntity(sub: accountId)},
            headers: {
              'X-Forwarded-For': proxyIp,
              'X-Real-IP': proxyIp,
              'Forwarded': 'for="$proxyIp"',
              'accept': 'application/json',
            },
          ),
        ),
        throwsA(
          isA<ServerException>()
              .having((error) => error.code, 'SQLSTATE', '23514')
              .having((error) => error.detail, 'raw detail', contains(email)),
        ),
      );

      expect(transport.errors, hasLength(1));
      expect(transport.transactions, hasLength(1));
      expect(transport.errors.single, contains('SQLSTATE=23514'));
      for (final (kind, wire) in [
        ('error', transport.errors.single),
        ('transaction', transport.transactions.single),
      ]) {
        expect(
          wire,
          isNot(
            anyOf(
              contains(email),
              contains(scopeIp),
              contains(proxyIp),
              contains('{{auto}}'),
            ),
          ),
          reason: '$kind must not serialize personal data',
        );
        expect(
          jsonDecode(wire),
          containsPair('user', containsPair('id', accountId)),
          reason: '$kind must retain the account ID',
        );
        expect(
          jsonDecode(wire),
          containsPair(
            'request',
            containsPair('headers', containsPair('accept', 'application/json')),
          ),
          reason: '$kind must retain the non-sensitive Accept header',
        );
      }
    },
    skip: unavailable,
  );
}

class _RecordingTransport implements Transport {
  final errors = <String>[];
  final transactions = <String>[];

  @override
  Future<SentryId?> send(SentryEnvelope envelope) async {
    for (final item in envelope.items) {
      final event = item.originalObject;
      if (event is SentryEvent) {
        final payload = utf8.decode(await item.dataFactory());
        (event is SentryTransaction ? transactions : errors).add(payload);
      }
    }
    return envelope.header.eventId;
  }
}
