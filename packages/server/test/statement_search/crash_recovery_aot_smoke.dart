/// The compiled server and its operator command after native crashes.
///
/// `scripts/statement_search/crash_recovery.sh` compiles both and runs this
/// file. The name keeps it out of every ordinary test selection.
@Tags(['pg', 'multi-connection', 'toolchain'])
@Timeout(Duration(minutes: 5))
library;

import 'dart:io';

import 'package:test/test.dart';

import '../support/disposable_pg_target.dart';
import 'crash_recovery_fixture.dart';

typedef _Contract = CrashRecoveryContract;

const _marker = 'zqmarker81c4';

void main() {
  late CrashRecoveryFixture f;

  setUpAll(() async {
    final build = await Directory.systemTemp.createTemp('crash_build_');
    addTearDown(() => build.delete(recursive: true));
    final library = buildCrashingEncoder(build);
    final session = await setUpDisposablePgWriter(
      target: CrashRecoveryFixture.newTarget('crash_recovery_aot'),
      createPgmer2Extension: true,
    );
    addTearDown(() => tearDownDisposablePgWriter(session: session));
    f = await CrashRecoveryFixture.prepare(
      session,
      server: [Platform.environment['TENTURA_CRASH_SMOKE_SERVER']!],
      command: [Platform.environment['TENTURA_CRASH_SMOKE_COMMAND']!],
      library: library,
    );
    addTearDown(f.people.db.close);
  });

  setUp(() => f.reset());

  void expectPrivate(EncoderServer server) {
    expect(server.output, isNot(contains(_marker)));
    expect(
      coreFiles(server.process.pid, Directory('${f.directory.path}/files')),
      isEmpty,
      reason: 'core files allowed by ulimit -c unlimited',
    );
  }

  test('AOT server quarantines a crashing revision and indexes the '
      'others', () async {
    await f.statement('$aborts $_marker');
    final healthy = await f.request('Lend a ladder');
    final crashing = await f.launch(coreFiles: true);
    await f.expectCrash(crashing);
    expectPrivate(crashing);

    final server = await f.startReady(coreFiles: true);
    final metrics = await f.metrics(server);
    expect(metrics[_Contract.quarantinedRevisions], 1);
    expect(metrics[_Contract.recentCrashes], 1);
    await f.passTime(const Duration(days: 1));
    await f.awaitIndexed([healthy], server);
    await f.stop(server);
    expect(f.attempts(aborts), 1);
    expectPrivate(server);
  });

  test('AOT server stops loading the encoder after two crashes in queries, '
      'until the operator command', () async {
    final servers = <EncoderServer>[];
    for (var i = 0; i < 2; i++) {
      final server = await f.startReady(coreFiles: true);
      servers.add(server);
      await f.crashByQuery(server, _marker);
    }
    final waiting = await f.statement('Waiting story');
    final safe = await f.start(coreFiles: true);
    servers.add(safe);
    await safe.awaitState('degraded');
    expect((await f.metrics(safe))[_Contract.safeMode], isTrue);
    for (final worker in probedWorkers) {
      expect(await safe.encode(worker, 'any'), isUnavailable);
    }
    await f.stop(safe);
    expect(f.opens, 2);
    expect(await f.indexed(), isNot(contains(waiting)));

    await f.operate(_Contract.recovery);
    final recovered = await f.startReady(coreFiles: true);
    servers.add(recovered);
    await f.awaitIndexed([waiting], recovered);
    expect(await recovered.encode('Worker #0', 'any'), contains('vector'));
    await f.stop(recovered);
    expect(f.opens, 3);
    servers.forEach(expectPrivate);
  });
}
