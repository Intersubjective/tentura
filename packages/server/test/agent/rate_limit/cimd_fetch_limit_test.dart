@Tags(['pg'])
library;

import 'dart:async';
import 'dart:convert';

import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/port/cimd_document_fetcher.dart';

import '../../support/disposable_pg_target.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import 'oauth_rate_limit_fixture.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_CIMD_FETCH_LIMIT_TEST_DB',
    defaultNamePrefix: 'tentura_test_cimd_fetch_limit',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late OAuthAuthorizeFixture fixture;
  late _CimdFetcher fetcher;
  setUpAll(() async {
    fixture = await OAuthAuthorizeFixture.start(target);
    await getIt.unregister<CimdDocumentFetcher>();
    fetcher = _CimdFetcher();
    getIt.registerSingleton<CimdDocumentFetcher>(fetcher);
  });
  setUp(() async {
    fetcher.reset();
    await fixture.reset();
    await fixture.query("DELETE FROM public.agent_client WHERE kind = 'cimd'");
  });

  Future<Response> authorize(int client) => authorizeFromPeer(
    fixture,
    clientId: 'https://garden.example.test/client-$client.json',
  );

  test(
    'the twenty-first CIMD authorization returns a retry interval without fetching',
    () async {
      for (var i = 0; i < 20; i++) {
        await expectAuthorizeAccepted(await authorize(i));
      }
      expect(fetcher.calls, 20);

      final response = await authorize(20);
      expect(
        fetcher.calls,
        20,
        reason:
            'The refused authorization must not make an outbound fetch '
            '(HTTP ${response.statusCode})',
      );
      await expectRateLimited(response);
    },
  );

  // Five concurrent authorizations each run several short database scopes
  // around the held fetches. On the pool-size-1 CI run they queue for one
  // admission slot with its 250 ms deadline, so under shard load they were
  // refused as "busy" (1704) before the fourth fetch started. The verdict
  // also rests on a real one-second sleep ("the fifth has not started"):
  // `timing` keeps it out of bead gates, `multi-connection` runs it in CI
  // with the normal pool and `-j 1`.
  test(
    'at most four CIMD fetches from one IP can be in flight',
    tags: [
      'multi-connection',
      'timing',
    ],
    () async {
      const requestDeadline = Duration(seconds: 5);
      fetcher.hold = true;
      final requests = <Future<Response>>[];
      try {
        requests.addAll(List.generate(4, authorize));
        await fetcher.fourStarted.future.timeout(requestDeadline);
        expect(fetcher.inFlight, 4);

        final fifth = authorize(4);
        requests.add(fifth);
        final responseWhileFull = await Future.any<Response?>([
          fifth,
          fetcher.fifthStarted.future.then((_) => null),
          Future<Response?>.delayed(const Duration(seconds: 1), () => null),
        ]);
        expect(fetcher.peakInFlight, 4);
        if (responseWhileFull != null) {
          await expectRateLimited(responseWhileFull);
        } else {
          fetcher.releaseFirst();
          final responseAfterRelease = await Future.any<Response?>([
            fifth,
            fetcher.fifthStarted.future.then((_) => null),
          ]).timeout(requestDeadline);
          if (responseAfterRelease == null) {
            fetcher.releaseAll();
            await expectAuthorizeAccepted(await fifth.timeout(requestDeadline));
          } else {
            await expectRateLimited(responseAfterRelease);
          }
        }
        expect(fetcher.peakInFlight, 4);
      } finally {
        fetcher.releaseAll();
        final responses = await Future.wait(requests).timeout(requestDeadline);
        for (final response in responses.take(4)) {
          await expectAuthorizeAccepted(response);
        }
      }
    },
  );
}

final class _CimdFetcher implements CimdDocumentFetcher {
  final _held = <Completer<void>>[];
  Completer<void> fourStarted = Completer<void>();
  Completer<void> fifthStarted = Completer<void>();
  int calls = 0;
  int inFlight = 0;
  int peakInFlight = 0;
  bool hold = false;

  void reset() {
    fourStarted = Completer<void>();
    fifthStarted = Completer<void>();
    calls = 0;
    inFlight = 0;
    peakInFlight = 0;
  }

  void releaseFirst() => _held.removeAt(0).complete();

  void releaseAll() {
    hold = false;
    for (final pending in _held) {
      pending.complete();
    }
    _held.clear();
  }

  @override
  Future<CimdDocument> fetch(Uri url, {required int byteCap}) async {
    calls++;
    inFlight++;
    if (inFlight > peakInFlight) peakInFlight = inFlight;
    if (calls == 4) fourStarted.complete();
    if (calls == 5) fifthStarted.complete();

    try {
      if (hold) {
        final gate = Completer<void>();
        _held.add(gate);
        await gate.future;
      }
      return (
        bytes: utf8.encode(
          jsonEncode({
            'client_id': url.toString(),
            'client_name': 'Garden',
            'redirect_uris': [authorizeRedirect],
            'token_endpoint_auth_method': 'none',
          }),
        ),
        url: url,
        cacheControl: const ['max-age=3600'],
        age: const <String>[],
      );
    } finally {
      inFlight--;
    }
  }
}
