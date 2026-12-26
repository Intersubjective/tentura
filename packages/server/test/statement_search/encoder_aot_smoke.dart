/// The compiled server without, and with, the mounted model.
///
/// `scripts/statement_search/isolate.sh` compiles the server and runs these
/// tests. The name keeps them out of every ordinary test selection.
@Tags(['pg', 'multi-connection', 'toolchain'])
@Timeout(Duration(minutes: 5))
library;

import 'dart:io';
import 'dart:math';

import 'package:test/test.dart';

import '../support/disposable_pg_target.dart';
import 'encoder_server_fixture.dart';
import 'statement_contract_fixture.dart';

final _server = Platform.environment['TENTURA_ENCODER_SMOKE_SERVER']!;

double _dot(List<num> a, List<num> b) {
  var sum = 0.0;
  for (var i = 0; i < a.length; i++) {
    sum += a[i] * b[i];
  }
  return sum;
}

void main() {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_ENCODER_SMOKE_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_encoder_smoke',
  );

  setUpAll(() async {
    final session = await setUpDisposablePgWriter(
      target: target,
      createPgmer2Extension: true,
    );
    addTearDown(() => tearDownDisposablePgWriter(session: session));
    await prepareServerDatabase(session.writer);
  });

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
