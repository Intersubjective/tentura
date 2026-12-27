/// How long a Field search takes on the compiled server with the mounted model.
///
/// Part of the release evidence, run by hand on an idle machine: it reports and
/// has no limit of its own. `docs/ci.md` has the command. Neither the runtime
/// gate nor the Pipeline runs it, and the name keeps it out of every ordinary
/// test selection.
@Tags(['pg', 'multi-connection', 'toolchain', 'timing'])
@Timeout(Duration(minutes: 5))
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../support/disposable_pg_target.dart';
import 'crash_recovery_fixture.dart';

const _searches = 100;

void main() {
  late CrashRecoveryFixture f;

  setUpAll(() async {
    final session = await setUpDisposablePgWriter(
      target: CrashRecoveryFixture.newTarget('field_search_latency'),
      createPgmer2Extension: true,
    );
    addTearDown(() => tearDownDisposablePgWriter(session: session));
    f = await CrashRecoveryFixture.prepare(
      session,
      server: [Platform.environment['TENTURA_ENCODER_SMOKE_SERVER']!],
      command: const [],
      library: Platform.environment['TENTURA_ENCODER_SMOKE_LIBRARY']!,
    );
    addTearDown(f.people.db.close);
    await f.reset();
  });

  test('reports the latency of Field search by meaning', () async {
    final request = await f.request('', title: 'Paint the lighthouse');
    final server = await f.start(
      settings: {
        'TENTURA_ENCODER_DIR': Platform.environment['TENTURA_ENCODER_DIR']!,
      },
    );
    await server.awaitState('ready');
    await soon(
      () async => (await f.index.current()).any((v) => v.key.$2 == request),
      'The Request never entered the active index.\n${server.output}',
    );
    final times = <int>[];
    for (var i = 0; i < _searches; i++) {
      final clock = Stopwatch()..start();
      final answer = await f.findRequests(
        server,
        webWorkers[i % webWorkers.length],
        'lighthouse number $i',
      );
      times.add(clock.elapsedMicroseconds);
      expect(answer['availability'], 'ready');
    }
    times.sort();
    double at(double share) =>
        times[(share * (times.length - 1)).round()] / 1000;
    print(
      jsonEncode({
        'fieldSearchLatencyMs': {
          'searches': times.length,
          'p50': at(0.5),
          'p95': at(0.95),
          'max': at(1),
        },
      }),
    );
  });
}
