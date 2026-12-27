@Tags(['pg', 'multi-connection'])
@Timeout(Duration(minutes: 2))
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/data/repository/encoder_run_repository.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_wait.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_ENCODER_RUN_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_encoder_run',
  );
  final skipReason = await pgSkipReason(target);

  group('EncoderRunRepository after its session broke', skip: skipReason, () {
    late Connection writer;
    late Connection other;
    late EncoderRunRepository run;

    Future<Object?> scalar(String sql) async =>
        (await writer.execute(sql)).single.single;

    Future<void> waitFor(String predicate) async {
      final clock = Stopwatch()..start();
      while (await scalar('SELECT $predicate') != true) {
        if (clock.elapsed > kStableStateWait) fail('Never true: $predicate');
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    String lockOfRun({required bool granted}) =>
        'EXISTS (SELECT FROM pg_locks WHERE locktype = '
        "'advisory' AND classid = 425 AND objid = ${run.id} "
        'AND database = (SELECT oid FROM pg_database '
        'WHERE datname = current_database()) '
        'AND ${granted ? '' : 'NOT '}granted)';

    Future<void> breakSession() async {
      await writer.execute(
        'SELECT pg_terminate_backend(pid, 10000) FROM pg_locks '
        "WHERE locktype = 'advisory' AND classid = 425 AND objid = ${run.id} "
        'AND database = (SELECT oid FROM pg_database '
        'WHERE datname = current_database())',
      );
      await waitFor('NOT ${lockOfRun(granted: true)}');
      // The client learns of the closed socket on its own time.
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }

    Future<bool> marked() async =>
        await scalar(
          'SELECT EXISTS (SELECT FROM public.semantic_encoder_run '
          'WHERE id = ${run.id} AND native_since IS NOT NULL)',
        ) ==
        true;

    setUpAll(() async {
      final session = await setUpDisposablePgWriter(
        target: target,
        createPgmer2Extension: true,
      );
      writer = session.writer;
      other = await Connection.open(
        target.databaseEnv.pgEndpoint,
        settings: target.databaseEnv.pgEndpointSettings,
      );
    });

    tearDownAll(() async {
      await other.close();
      await writer.close();
      await target.drop();
    });

    setUp(() async {
      run = (await EncoderRunRepository.start(target.databaseEnv))!..loaded();
      await waitFor(
        'EXISTS (SELECT FROM public.semantic_encoder_run '
        'WHERE id = ${run.id} AND native_since IS NULL)',
      );
    });

    tearDown(() => run.end());

    test('stays tracked when another server buries it meanwhile', () async {
      await breakSession();

      // The other server, as bury_semantic_encoder_runs does it: it holds the
      // lock of the run it found dead until its transaction ends.
      late Future<bool> guarded;
      await other.runTx((tx) async {
        await tx.execute('SELECT pg_advisory_xact_lock(425, ${run.id})');
        guarded = run.guard(marked, settled: () => false);
        await waitFor(lockOfRun(granted: false));
        await tx.execute(
          "SELECT public.bury_semantic_encoder_runs(NULL, interval '0')",
        );
      });

      expect(await guarded, isTrue);
    });

    test('holds no lock when it could not restore its row', () async {
      await breakSession();
      await writer.execute(r'''
CREATE FUNCTION public.refuse_run() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE 'refused'; END $$
''');
      await writer.execute(
        'CREATE TRIGGER refuse_run BEFORE INSERT ON public.semantic_encoder_run '
        'FOR EACH ROW EXECUTE FUNCTION public.refuse_run()',
      );
      var called = false;
      try {
        await expectLater(
          run.guard(() async => called = true, settled: () => false),
          throwsA(isA<ServerException>()),
        );
        expect(called, isFalse);
        await waitFor('NOT ${lockOfRun(granted: true)}');
      } finally {
        await writer.execute('DROP FUNCTION public.refuse_run() CASCADE');
      }

      expect(await run.guard(marked, settled: () => false), isTrue);
    });
  });
}
