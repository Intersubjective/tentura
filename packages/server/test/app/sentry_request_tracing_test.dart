import 'package:sentry/sentry.dart';
import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/sentry/sentry_request_tracing.dart';
import 'package:tentura_server/env.dart';

const _nestedAvatarUri =
    'http://localhost/api/v2/auth/google'
    '?returnTo=%2Fapi%2Fv2%2Fprivate-avatars%3FobjectKey%3D'
    'private%252Fowner123%252Fphoto.jpg&y=2';

void main() {
  group('sentryShouldTraceRequest', () {
    test('excludes WebSocket, health, and graphiql paths', () {
      expect(
        sentryShouldTraceRequest(
          Request('GET', Uri.parse('http://localhost$kPathWebSocketEndpoint')),
        ),
        isFalse,
      );
      expect(
        sentryShouldTraceRequest(
          Request('GET', Uri.parse('http://localhost/health')),
        ),
        isFalse,
      );
      expect(
        sentryShouldTraceRequest(
          Request('GET', Uri.parse('http://localhost/graphiql')),
        ),
        isFalse,
      );
    });

    test('traces other API paths', () {
      expect(
        sentryShouldTraceRequest(
          Request('GET', Uri.parse('http://localhost/api/v2/session')),
        ),
        isTrue,
      );
    });
  });

  group('sentryRequestUri', () {
    test('hides an avatar key in a redirect while preserving the URI', () {
      final input = Uri.parse(_nestedAvatarUri);
      final uri = sentryRequestUri(input);

      expect(uri.path, input.path);
      expect(uri.queryParameters['y'], '2');
      expect(uri.toString(), isNot(contains(RegExp('owner123|photo[.]jpg'))));
    });

    test('hides the authorization code of a sign-in callback', () {
      final uri = sentryRequestUri(
        Uri.parse(
          'https://localhost/api/auth/telegram/callback'
          '?code=secret-code&state=opaque&x=1',
        ),
      );
      expect(uri.path, '/api/auth/telegram/callback');
      expect(uri.toString(), isNot(contains('secret-code')));
      expect(uri.queryParameters['x'], '1');
    });

    test('redacts private avatar object keys and QA tokens', () {
      final uri = sentryRequestUri(
        Uri.parse(
          'http://localhost/api/v2/private-avatars'
          '?objectKey=private%2Fowner%2Fphoto.jpg&_qa_token=secret&x=1',
        ),
      );
      expect(uri.toString(), isNot(contains('owner')));
      expect(uri.toString(), isNot(contains('secret')));
      expect(uri.queryParameters['x'], '1');
      expect(uri.path, '/api/v2/private-avatars');
    });
  });

  group('sentryRequestTracing', () {
    late List<SentryEvent> capturedEvents;
    SentryTransaction? capturedTransaction;

    setUp(() async {
      await Sentry.close();
      capturedEvents = [];
      capturedTransaction = null;
      await Sentry.init((options) {
        options
          ..dsn = 'https://public@o123.ingest.sentry.io/1'
          // Deliberate: rethrow exceptions in user closures during tests.
          // ignore: invalid_use_of_internal_member
          ..automatedTestMode = true
          ..tracesSampleRate = 1.0
          ..beforeSend = (event, hint) {
            capturedEvents.add(event);
            return null;
          }
          ..beforeSendTransaction = (transaction, hint) {
            capturedTransaction = transaction;
            return null;
          };
      });
    });

    tearDown(() async {
      await Sentry.close();
    });

    test('reports the failed request without its nested avatar key', () async {
      final input = Uri.parse(_nestedAvatarUri);
      final env = Env(sentryDsn: 'https://public@o123.ingest.sentry.io/1');
      final error = StateError('handler failed');
      final handler = sentryRequestTracing(env: env)((request) async {
        throw error;
      });

      await expectLater(handler(Request('GET', input)), throwsA(same(error)));

      final request = capturedEvents.single.request!;
      expect(request.queryString, contains('y=2'));
      expect(request.url, contains(input.path));
      expect(
        [request.queryString, request.url],
        everyElement(isNot(contains(RegExp('owner123|photo[.]jpg')))),
      );
    });

    test(
      'HijackException on traced path does not capture and finishes ok',
      () async {
        final env = Env(sentryDsn: 'https://public@o123.ingest.sentry.io/1');
        final middleware = sentryRequestTracing(env: env);
        final handler = middleware((request) async {
          throw const HijackException();
        });

        await expectLater(
          handler(Request('GET', Uri.parse('http://localhost/api/v2/session'))),
          throwsA(isA<HijackException>()),
        );

        expect(capturedEvents, isEmpty);
        expect(capturedTransaction?.contexts.trace?.status, SpanStatus.ok());
      },
    );
  });
}
