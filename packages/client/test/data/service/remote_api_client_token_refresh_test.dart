import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:ferry/ferry.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:tentura/data/service/remote_api_client/remote_api_client_base.dart';

void main() {
  group('RemoteApiClientBase.getAuthToken', () {
    for (final status in [200, 401, 426]) {
      test(
        'bounds refresh attempts for ${status == 200 ? "expired tokens" : status} across callers',
        () {
          fakeAsync((time) {
            final attempts = <Duration>[];
            final server = MockClient((request) async {
              attempts.add(time.elapsed);
              return http.Response(
                jsonEncode({
                  'subject': 'a',
                  'access_token': 'expired',
                  'expires_in': 0,
                }),
                status,
              );
            });
            final client = _TestClient();
            var rejected = 0;
            http.runWithClient(() {
              unawaited(client.setSessionAuth());
              for (var i = 0; i < 1400; i++) {
                unawaited(
                  client.getAuthToken().then<void>(
                    (_) {},
                    onError: (Object _) {
                      rejected++;
                    },
                  ),
                );
                time.elapse(const Duration(milliseconds: 100));
              }
            }, () => server);
            expect(attempts.length, inInclusiveRange(1, 20));
            expect(rejected, 1400);
            if (status == 426) {
              expect(attempts, [Duration.zero]);
            } else {
              expect(attempts.length, greaterThan(6));
              expect(
                attempts[3],
                greaterThanOrEqualTo(const Duration(milliseconds: 1750)),
              );
            }
            unawaited(client.close());
            time.flushMicrotasks();
          });
        },
      );
    }

    test(
      'concurrent callers share one slow session refresh instead of timing out',
      () async {
        var accessTokenCalls = 0;
        final slowServer = MockClient((request) async {
          accessTokenCalls++;
          // Longer than the old 1.5s lock poll that failed waiters.
          await Future<void>.delayed(const Duration(seconds: 2));
          return http.Response(
            jsonEncode({
              'subject': 'account-a',
              'access_token': 'token-a',
              'expires_in': 300,
            }),
            200,
          );
        });

        await http.runWithClient(() async {
          final client = _TestClient();
          await client.setSessionAuth();

          final results = await Future.wait([
            client.getAuthToken(),
            client.getAuthToken(),
            client.getAuthToken(),
          ]);

          expect(results.map((c) => c.accessToken), everyElement('token-a'));
          expect(accessTokenCalls, 1);
        }, () => slowServer);
      },
    );

    test(
      'a failed refresh can recover after the first short cooldown',
      () async {
        var accessTokenCalls = 0;
        final flakyServer = MockClient((request) async {
          accessTokenCalls++;
          if (accessTokenCalls == 1) {
            return http.Response('upstream timeout', 504);
          }
          return http.Response(
            jsonEncode({
              'subject': 'account-a',
              'access_token': 'token-a',
              'expires_in': 300,
            }),
            200,
          );
        });

        await http.runWithClient(() async {
          final client = _TestClient();
          await client.setSessionAuth();

          await expectLater(client.getAuthToken(), throwsA(anything));
          await expectLater(client.getAuthToken(), throwsA(anything));
          expect(accessTokenCalls, 1);
          final credentials = await withClock(
            Clock.fixed(clock.now().add(const Duration(milliseconds: 250))),
            client.getAuthToken,
          );

          expect(credentials.accessToken, 'token-a');
          expect(accessTokenCalls, 2);
        }, () => flakyServer);
      },
    );
  });
}

final class _TestClient extends RemoteApiClientBase {
  _TestClient()
    : super(
        userAgent: 'test',
        apiEndpointUrl: 'https://example.test/api/v1/graphql',
        apiEndpointUrlV2: 'https://example.test/api/v2/graphql',
        requestTimeout: const Duration(seconds: 10),
        authJwtExpiresIn: const Duration(minutes: 1),
      );

  @override
  Stream<OperationResponse<TData, TVars>> request<TData, TVars>(
    OperationRequest<TData, TVars> request, [
    Stream<OperationResponse<TData, TVars>> Function(
      OperationRequest<TData, TVars>,
    )?
    forward,
  ]) => const Stream.empty();
}
