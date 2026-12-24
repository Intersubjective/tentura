@Tags(['pg', 'multi-connection'])
library;

import 'dart:async';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide ConstellationAnchor, isNotNull;
import 'package:tentura_server/data/repository/constellation_layout_snapshot_repository.dart';
import 'package:tentura_server/data/repository/constellation_tag_magnet_repository.dart';
import 'package:tentura_server/data/repository/owner_graph_unit_of_work.dart';
import 'package:tentura_server/domain/entity/constellation_layout_snapshot.dart';
import 'package:tentura_server/domain/entity/constellation_tag_magnet.dart';

import '../../support/constellation_anchor_batch_fixture.dart';
import '../../support/disposable_pg_target.dart';
import '../../support/pg_wait.dart';

const _viewer = 'Ulsretry00001';
const _person = 'Ulsretry00002';
const _gateClass = 91351;
const _gateObject = 1;
const _gateKey = '$_gateClass, $_gateObject';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_LAYOUT_SNAPSHOT_RETRY_TEST_DB',
    defaultNamePrefix: 'tentura_test_layout_retry',
  );
  final skipReason = await pgSkipReason(target);
  if (skipReason != null) {
    test('Postgres unavailable', () {}, skip: skipReason);
    return;
  }

  late DisposablePgWriterSession session;
  late TenturaDb db;
  setUpAll(() async {
    // The fixture and the two saves use independent pools and executors.
    final previous = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    addTearDown(
      () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = previous,
    );
    session = await setUpDisposablePgWriter(target: target);
    db = openDisposablePgDatabase(target);
    addTearDown(() => tearDownDisposablePgWriter(session: session, drift: db));
    await session.writer.execute('''
CREATE FUNCTION public.layout_snapshot_retry_gate() RETURNS void
LANGUAGE plpgsql VOLATILE AS \$\$
BEGIN
  PERFORM pg_advisory_xact_lock($_gateKey);
END;
\$\$
''');
    await session.writer.execute('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES ('$_viewer', 'Viewer', 'pk-$_viewer'), ('$_person', 'Person', 'pk-$_person')
''');
  });

  Future<void> pin(double x, double y) async {
    final result = await constellationAnchorRepositoryFor(db).applyAnchorUpsert(
      viewerId: _viewer,
      context: '',
      target: ConstellationAnchorTarget.person(_person),
      position: ConstellationAnchorPosition(
        xUnits: x,
        yUnits: y,
        coordinateSpaceVersion: 1,
      ),
    );
    expect(
      (result.anchor.position.xUnits, result.anchor.position.yUnits),
      (x, y),
    );
  }

  setUp(() async {
    await session.writer.execute(
      'TRUNCATE public.constellation_layout_snapshot',
    );
    await pin(1, 2);
  });

  group('Layout snapshot magnets', () {
    test('replaying a restore keeps a later move and its revision', () async {
      Future<void> ownerSql(String sql) => OwnerGraphUnitOfWork(db).run(
        {_viewer},
        _viewer,
        (_) => db.customStatement(sql),
      );
      await ownerSql('''
INSERT INTO public.person_tag (id, owner_id, name, glyph, color, ord)
VALUES ('T1', '$_viewer', 'One', 'A', 0, 0)
''');
      addTearDown(
        () => ownerSql("DELETE FROM public.person_tag WHERE id = 'T1'"),
      );
      final magnets = ConstellationTagMagnetRepository(db);
      Future<ConstellationTagMagnet> move(double x, double y, String op) =>
          magnets.upsert(
            viewerId: _viewer,
            tagId: 'T1',
            xUnits: x,
            yUnits: y,
            clientOpId: op,
          );

      await move(10, -5, 'initial');
      final saved = await ConstellationLayoutSnapshotRepository(db).save(
        viewerId: _viewer,
        kind: ConstellationLayoutSnapshotKind.history,
        reason: ConstellationLayoutSnapshotReason.manual,
        clientOpId: 'before-replay',
      );
      Future<void> restore(TenturaDb connection) =>
          ConstellationLayoutSnapshotRepository(connection).restore(
            viewerId: _viewer,
            snapshotId: saved.id,
            clientOpId: 'same-op',
          );

      await move(35, 35, 'before-restore');
      await restore(db);
      final first = (await magnets.list(_viewer)).single;
      final later = await move(-3, 7, 'after-restore');

      // A retry can reach a different connection after the first commit.
      final retryDb = openDisposablePgDatabase(target);
      addTearDown(retryDb.close);
      await restore(retryDb);

      final replayed = (await magnets.list(_viewer)).single;
      expect(
        (replayed.tagId, replayed.xUnits, replayed.yUnits),
        ('T1', -3.0, 7.0),
      );
      expect(replayed.revision, later.revision);
      expect(
        (first.tagId, first.xUnits, first.yUnits),
        ('T1', 10.0, -5.0),
        reason: 'The original restore must have applied the saved magnet',
      );
    });
  });

  for (final (kind, operationId, description) in [
    (
      ConstellationLayoutSnapshotKind.history,
      'gap-op',
      'an overlapping history save retry returns the original snapshot once',
    ),
    (
      ConstellationLayoutSnapshotKind.favourite,
      'gap-fav',
      'an overlapping favourite save retry keeps the pins originally saved',
    ),
  ]) {
    test(description, () async {
      final originalAtCommit = Completer<void>();
      final commitOriginal = Completer<void>();
      final firstDb = TenturaDb(
        target.databaseEnv,
        scopeInterceptor: () => _HoldCommit(originalAtCommit, commitOriginal),
      );
      addTearDown(firstDb.close);
      final retryGate = _PauseOwnerLock();
      final retryDb = TenturaDb(
        target.databaseEnv,
        scopeInterceptor: () => retryGate,
      );
      addTearDown(retryDb.close);

      Future<ConstellationLayoutSnapshot> save(TenturaDb database, String op) =>
          ConstellationLayoutSnapshotRepository(database).save(
            viewerId: _viewer,
            kind: kind,
            reason: ConstellationLayoutSnapshotReason.manual,
            clientOpId: op,
          );

      final observer = session.writer;
      await observer.execute('SELECT pg_advisory_lock($_gateKey)');
      final first = save(firstDb, operationId)..ignore();
      late Future<ConstellationLayoutSnapshot> retry;
      late ConstellationLayoutSnapshot original;
      try {
        await Future.any([
          originalAtCommit.future,
          first.then<void>(
            (_) => fail('The first save did not pause at commit'),
          ),
        ]).timeout(kCompletionWait);

        var retryFinished = false;
        retry = save(
          retryDb,
          operationId,
        ).whenComplete(() => retryFinished = true)..ignore();
        if (!await _waitForRetryGate(observer, () => retryFinished)) {
          await retry;
          fail('The retry completed without pausing before locking');
        }
        commitOriginal.complete();
        original = await first.timeout(kCompletionWait);
        if (kind == ConstellationLayoutSnapshotKind.favourite) {
          await pin(8, 9);
        }
      } finally {
        if (!commitOriginal.isCompleted) commitOriginal.complete();
        await observer.execute('SELECT pg_advisory_unlock($_gateKey)');
      }

      final replayed = await retry.timeout(kCompletionWait);
      expect(replayed.id, original.id);
      expect(replayed.kind, kind);
      expect(replayed.anchorCount, 1);
      expect(_positions(replayed), {_person: (1.0, 2.0)});

      final rows = await observer.execute(
        Sql.named('''
SELECT id, client_op_id, kind FROM public.constellation_layout_snapshot
WHERE viewer_id = @viewer
'''),
        parameters: {'viewer': _viewer},
      );
      expect(rows.map((row) => row.toList()), [
        [original.id, operationId, kind.index],
      ]);
      final stored = await ConstellationLayoutSnapshotRepository(
        db,
      ).list(_viewer);
      expect(stored.map((snapshot) => snapshot.id), [original.id]);
      expect(_positions(stored.single), {_person: (1.0, 2.0)});

      if (kind == ConstellationLayoutSnapshotKind.history) {
        final next = await save(db, 'another-history-save');
        expect(next.id, isNot(original.id));
        expect(
          (await ConstellationLayoutSnapshotRepository(
            db,
          ).list(_viewer)).map((snapshot) => snapshot.id),
          unorderedEquals([original.id, next.id]),
        );
      }
    });
  }
}

Map<String, (double, double)> _positions(
  ConstellationLayoutSnapshot snapshot,
) => {
  for (final anchor in snapshot.anchors) anchor.targetId: (anchor.x, anchor.y),
};

Future<bool> _waitForRetryGate(
  Connection observer,
  bool Function() retryFinished,
) async {
  final clock = Stopwatch()..start();
  while (clock.elapsed < kStableStateWait) {
    if (retryFinished()) return false;
    final waiting = await observer.execute('''
SELECT EXISTS (
  SELECT 1 FROM pg_locks
  WHERE locktype = 'advisory' AND NOT granted AND objsubid = 2
    AND classid = $_gateClass AND objid = $_gateObject
    AND database = (SELECT oid FROM pg_database WHERE datname = current_database())
)
''');
    if (waiting.single.single! as bool) return true;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('The retry never reached the advisory gate');
}

final class _HoldCommit extends QueryInterceptor {
  _HoldCommit(this.arrived, this.release);

  final Completer<void> arrived;
  final Completer<void> release;

  @override
  Future<void> commitTransaction(TransactionExecutor inner) async {
    arrived.complete();
    await release.future.timeout(kCompletionWait);
    await super.commitTransaction(inner);
  }
}

final class _PauseOwnerLock extends QueryInterceptor {
  static final _advisoryLock = RegExp(
    r'^\s*SELECT\s+pg_(?:try_)?advisory_(?:xact_)?lock\(',
    caseSensitive: false,
  );

  bool _paused = false;

  String _withGate(String statement) {
    if (_paused || !_advisoryLock.hasMatch(statement)) return statement;
    _paused = true;
    // PostgreSQL establishes the statement snapshot before evaluating the
    // FROM function. That function blocks before evaluating the lock in the
    // SELECT list, so the test can commit the first save in between.
    return '$statement FROM public.layout_snapshot_retry_gate()';
  }

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) => super.runCustom(executor, _withGate(statement), args);

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) => super.runSelect(executor, _withGate(statement), args);
}
