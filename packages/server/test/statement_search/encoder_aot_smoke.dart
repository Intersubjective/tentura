/// The compiled server without, and with, the mounted model.
///
/// `scripts/statement_search/runtime_ci.sh` compiles the server and runs these
/// tests, `isolate.sh` there runs them alone. The name keeps them out of every ordinary test selection.
@Tags(['pg', 'multi-connection', 'toolchain'])
@Timeout(Duration(minutes: 5))
library;

import 'dart:io';
import 'dart:math';

import 'package:test/test.dart';

import '../support/disposable_pg_target.dart';
import '../support/search_index_maintenance.dart';
import 'crash_recovery_fixture.dart';
import 'statement_contract_fixture.dart';

final _server = Platform.environment['TENTURA_ENCODER_SMOKE_SERVER']!;

double _dot(List<num> a, List<num> b) {
  var sum = 0.0;
  for (var i = 0; i < a.length; i++) {
    sum += a[i] * b[i];
  }
  return sum;
}

Matcher found(IndexSource request, String availability) => equals({
  'ids': [request.id],
  'availability': availability,
});

void main() {
  final target = CrashRecoveryFixture.newTarget('encoder_smoke');
  late CrashRecoveryFixture f;

  setUpAll(() async {
    final session = await setUpDisposablePgWriter(
      target: target,
      createPgmer2Extension: true,
    );
    addTearDown(() => tearDownDisposablePgWriter(session: session));
    // For its database and its searches: the servers here are started without
    // the crashing library.
    f = await CrashRecoveryFixture.prepare(
      session,
      server: [_server],
      command: const [],
      library: '',
    );
    addTearDown(f.people.db.close);
  });

  setUp(() => f.reset());

  test('Disabled AOT server runs without a library or bundle', () async {
    // The flag stays unset, as in an installation that never heard of it.
    final running = await EncoderServer.start([_server], target);
    for (final worker in webWorkers) {
      expect(await running.semanticState(worker), 'disabled');
    }
    for (final worker in probedWorkers) {
      expect(await running.encode(worker, 'any'), isUnavailable);
    }
    expect(
      running.mappedFiles,
      isNot(matches('statement_encoder|onnxruntime')),
    );
    running.terminate();
    await running.expectCleanExit();
  });

  test('Disabled AOT server finds a Request by keyword', () async {
    final request = await f.request('', title: 'Paint the lighthouse');
    await f.request('', title: 'Lend a ladder');
    final running = await EncoderServer.start([_server], target);
    for (final worker in webWorkers) {
      expect(
        await f.findRequests(running, worker, 'lighthouse'),
        found(request, 'disabled'),
      );
    }
    expect(await running.semanticState(webWorkers.first), 'disabled');
    expect(
      running.mappedFiles,
      isNot(matches('statement_encoder|onnxruntime')),
    );
  });

  group('Enabled AOT server', () {
    late String library;

    setUpAll(() async {
      final directory = await Directory.systemTemp.createTemp('encoder_stub_');
      addTearDown(() => directory.delete(recursive: true));
      library = buildEncoderStub(
        Platform.environment['TENTURA_ENCODER_SMOKE_LIBRARY']!,
        directory,
      );
    });

    Future<EncoderServer> start(
      Map<String, String> deadline, {
      String? bundle,
    }) => EncoderServer.start(
      [_server],
      target,
      settings: {
        ...deadline,
        'SEMANTIC_SEARCH_ENABLED': 'true',
        'TENTURA_ENCODER_DIR':
            bundle ?? Platform.environment['TENTURA_ENCODER_DIR']!,
      },
      library: library,
    );

    test(
      'shares one model, stays responsive and cleans up on SIGTERM',
      () async {
        final running = await start(noDeadline);
        await running.awaitState('ready');
        final references = rows(contract('model/reference'), 'queries');
        for (final (index, worker) in probedWorkers.indexed) {
          final reference = references[index];
          final answer = await running.encode(
            worker,
            reference['text']! as String,
          );
          expect(answer, contains('vector'), reason: running.output);
          final vector = (answer['vector']! as List<Object?>).cast<num>();
          final expected = (reference['vector']! as List<Object?>).cast<num>();
          expect(vector, hasLength(expected.length));
          final cosine =
              _dot(vector, expected) /
              sqrt(_dot(vector, vector) * _dot(expected, expected));
          expect(cosine, closeTo(1, 0.01), reason: worker);
        }
        // Every worker got a vector, and only one session was ever opened.
        expect(running.events, ['open']);

        running.switchOn('hold-encode');
        final question = running.ask('Worker #0', ['Who repairs bicycles?']);
        expect(await running.semanticState('Worker #0'), 'ready');
        final route = await running.get(
          'Worker #0',
          '/firebase-messaging-sw.js',
        );
        expect(route.status, 200);
        expect(question.isPending, isTrue);

        running.terminate();
        expect((await question.answers).single, isUnavailable);
        await running.expectCleanExit();
        expect(running.events, ['open', 'closed']);
      },
    );

    test('gives up on a query at its deadline and answers the next', () async {
      final running = await start({'SEMANTIC_SEARCH_TIMEOUT_MS': '3000'});
      await running.awaitState('ready');
      running.switchOn('hold-encode');
      expect(await running.encode('Worker #1', 'late'), isUnavailable);
      running.switchOff('hold-encode');
      expect(await running.semanticState('Worker #1'), 'ready');
      expect(await running.encode('Worker #1', 'next'), contains('vector'));
    });

    test('answers a search by keyword while the encoder is held past the '
        'deadline, and by meaning again afterwards', () async {
      final request = await f.request('', title: 'Paint the lighthouse');
      final running = await start({'SEMANTIC_SEARCH_TIMEOUT_MS': '3000'});
      await running.awaitState('ready');
      await soon(
        () async => (await f.index.current()).any((v) => v.key.$2 == request),
        'The Request never entered the active index.\n${running.output}',
      );

      running.switchOn('hold-encode');
      final held = f.findRequests(running, webWorkers.first, 'lighthouse');
      // Asserts HTTP 200 on both workers, one of which has the held search.
      for (final worker in webWorkers) {
        await running.semanticState(worker);
      }
      expect(await held, found(request, 'degraded'));

      running.switchOff('hold-encode');
      await soon(
        () async =>
            (await f.findRequests(
              running,
              webWorkers.first,
              'lighthouse',
            ))['availability'] ==
            'ready',
        'Search by meaning never came back.\n${running.output}',
      );
      expect(
        await f.findRequests(running, webWorkers.first, 'lighthouse'),
        found(request, 'ready'),
      );
    });

    test('stays healthy and answers by keyword with a library of another ABI '
        'version', () async {
      final request = await f.request('', title: 'Paint the lighthouse');
      final running = await start({
        ...noDeadline,
        'STUB_ABI_VERSION': '999',
      });
      await running.awaitState('degraded');
      for (final worker in webWorkers) {
        expect(
          await f.findRequests(running, worker, 'lighthouse'),
          found(request, 'degraded'),
        );
      }
      expect(running.events, isEmpty, reason: 'no session was opened');
    });

    test('serves without the model when the bundle is missing', () async {
      final running = await start(noDeadline, bundle: '/nonexistent/bundle');
      await running.awaitState('degraded');
      for (final worker in probedWorkers) {
        expect(await running.encode(worker, 'any'), isUnavailable);
      }
      expect(running.count('open'), lessThanOrEqualTo(1));
      running.terminate();
      await running.expectCleanExit();
    });
  });
}
