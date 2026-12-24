@Tags(['pg'])
library;

import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/constellation_anchor_repository.dart';
import 'package:tentura_server/data/repository/constellation_layout_snapshot_repository.dart';
import 'package:tentura_server/data/repository/owner_graph_unit_of_work.dart';
import 'package:tentura_server/domain/entity/constellation_layout_snapshot.dart';
import 'package:tentura_server/domain/port/constellation_anchor_repository_port.dart';
import 'package:tentura_server/domain/port/constellation_layout_snapshot_repository_port.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/owner_graph_contention.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/session_database_di_harness.dart';

const _viewer = 'Uownerlayout1';
const _otherViewer = 'Uownerlayout2';
const _person = 'Uownerperson1';
const _secondPerson = 'Uownerperson2';
const _initialPosition = (1.5, -2.25, 1);
const _movedPosition = (-3.25, 4.5, 1);

ConstellationAnchorPosition _anchorPosition((double, double, int) position) {
  final (x, y, version) = position;
  return ConstellationAnchorPosition(
    xUnits: x,
    yUnits: y,
    coordinateSpaceVersion: version,
  );
}

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_CONSTELLATION_OWNER_SCOPE_TEST_DB',
    defaultNamePrefix: 'tentura_test_constellation_owner_scope',
    useDevBindings: true,
  );
  final skipReason = await pgSkipReason(target);
  if (skipReason != null) {
    test('Postgres unavailable', () {}, skip: skipReason);
    return;
  }

  late DisposablePgWriterSession session;
  late TenturaDb holderDb;
  late TenturaDb db;
  late OwnerGraphTransactionPort ownerGraph;
  late ConstellationAnchorRepositoryPort anchors;
  late ConstellationLayoutSnapshotRepositoryPort snapshots;

  setUpAll(() async {
    final previous = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    addTearDown(
      () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = previous,
    );
    session = await setUpDisposablePgWriter(target: target);
    addTearDown(() => tearDownDisposablePgWriter(session: session));
    holderDb = openDisposablePgDatabase(target);
    addTearDown(holderDb.close);
    ownerGraph = OwnerGraphUnitOfWork(holderDb);
    for (final (index, id) in [
      _viewer,
      _otherViewer,
      _person,
      _secondPerson,
    ].indexed) {
      await session.writer.execute(
        Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @id, @key)
'''),
        parameters: {'id': id, 'key': pgTestPublicKey('ownsco', index + 1)},
      );
    }
  });

  setUp(() async {
    await session.writer.execute('''
TRUNCATE public.constellation_anchor, public.constellation_anchor_cursor,
  public.constellation_anchor_op_log, public.constellation_anchor_target_watermark,
  public.constellation_layout_snapshot
''');
    db = openDisposablePgDatabase(target);
    addTearDown(db.close);
    anchors = ConstellationAnchorRepository(db);
    snapshots = ConstellationLayoutSnapshotRepository(db);
  });

  Future<AnchorApplyOpResult> pin(
    String viewer,
    String opId,
    (double, double, int) position, {
    ConstellationAnchorRepositoryPort? repository,
    String person = _person,
  }) async {
    final result = await (repository ?? anchors).applyBatch(
      viewerId: viewer,
      ops: [
        AnchorApplyOp(
          clientOpId: opId,
          kind: AnchorOpKind.upsert,
          target: ConstellationAnchorTarget.person(person),
          position: _anchorPosition(position),
        ),
      ],
    );
    expect(result.results.single.status, AnchorOpStatus.ok);
    return result.results.single;
  }

  Future<ConstellationLayoutSnapshot> save(
    String opId, {
    ConstellationLayoutSnapshotKind kind =
        ConstellationLayoutSnapshotKind.history,
    ConstellationLayoutSnapshotRepositoryPort? repository,
  }) => (repository ?? snapshots).save(
    viewerId: _viewer,
    kind: kind,
    reason: ConstellationLayoutSnapshotReason.manual,
    clientOpId: opId,
  );

  Future<Map<String, (double, double, int)>> positions(String viewer) async {
    final rows = await session.writer.execute(
      Sql.named('''
SELECT target_id, x_units, y_units, coordinate_space_version
FROM public.constellation_anchor
WHERE viewer_id = @viewer AND tombstone_at IS NULL
'''),
      parameters: {'viewer': viewer},
    );
    return {
      for (final row in rows)
        row[0]! as String: (
          row[1]! as double,
          row[2]! as double,
          row[3]! as int,
        ),
    };
  }

  Map<String, (double, double, int)> savedPositions(
    ConstellationLayoutSnapshot snapshot,
  ) => {
    for (final anchor in snapshot.anchors)
      anchor.targetId: (anchor.x, anchor.y, anchor.coordinateSpaceVersion),
  };

  Future<(T, bool)> afterOwnerScope<T>(
    Future<T> Function() write, {
    Future<void> Function()? beforeCommit,
  }) async {
    late Future<T> operation;
    final waited = await whileOwnerGraphScopeHeld(
      ownerGraph,
      _viewer,
      () {
        operation = write().timeout(ownerGraphWriteLimit)..ignore();
        return waitsForOwnerGraphScope(session.writer, _viewer, operation);
      },
      beforeCommit: beforeCommit,
    );
    return (await operation, waited);
  }

  void expectWaited({required bool waited}) {
    expect(
      waited,
      isTrue,
      reason: 'The write completed while its owner scope was held.',
    );
  }

  group('Constellation writes under owner scope contention', () {
    test(
      'anchor batches wait for their own viewer and let another viewer commit',
      () async {
        late Future<AnchorApplyOpResult> sameViewer;
        final (waited, visibleBeforeRelease) = await whileOwnerGraphScopeHeld(
          ownerGraph,
          _viewer,
          () async {
            await pin(
              _otherViewer,
              'other-viewer-pin',
              _movedPosition,
            ).timeout(ownerGraphWriteLimit);
            expect(await positions(_otherViewer), {_person: _movedPosition});

            sameViewer = pin(
              _viewer,
              'same-viewer-pin',
              _initialPosition,
            ).timeout(ownerGraphWriteLimit)..ignore();
            final waited = await waitsForOwnerGraphScope(
              session.writer,
              _viewer,
              sameViewer,
            );
            return (waited, await positions(_viewer));
          },
        );
        final result = await sameViewer;
        expect(result.clientOpId, 'same-viewer-pin');
        expect(await positions(_viewer), {_person: _initialPosition});
        expect(
          visibleBeforeRelease,
          isEmpty,
          reason: 'The anchor committed before its owner scope was released.',
        );
        expect(waited, isTrue);
      },
    );

    test(
      'snapshot save captures the layout committed by the owner it waited for',
      () async {
        await pin(_viewer, 'initial-pin', _initialPosition);

        final (saved, waited) = await afterOwnerScope(
          () => save('save-after-release'),
          beforeCommit: () => holderDb.customStatement(
            r'''
UPDATE public.constellation_anchor SET x_units = $1, y_units = $2
WHERE viewer_id = $3 AND person_id = $4
''',
            [_movedPosition.$1, _movedPosition.$2, _viewer, _person],
          ),
        );

        final listed = await snapshots.list(_viewer);
        expect(listed.single.id, saved.id);
        expect(await positions(_viewer), {_person: _movedPosition});
        expectWaited(waited: waited);
        expect(savedPositions(listed.single), {_person: _movedPosition});
      },
    );

    test(
      'snapshot restore waits and restores the saved anchor position',
      () async {
        await pin(_viewer, 'initial-pin', _initialPosition);
        final saved = await save('save-before-move');
        await pin(_viewer, 'move-pin', _movedPosition);

        final (restored, waited) = await afterOwnerScope(
          () => snapshots.restore(
            viewerId: _viewer,
            snapshotId: saved.id,
            clientOpId: 'restore-after-release',
          ),
        );

        expect(restored.id, saved.id);
        expect(await positions(_viewer), {_person: _initialPosition});
        expectWaited(waited: waited);
      },
    );

    test(
      'restoring the current favourite waits for the owner scope and keeps live positions',
      () async {
        await pin(_viewer, 'initial-pin', _initialPosition);
        final favourite = await save(
          'save-favourite-before-move',
          kind: ConstellationLayoutSnapshotKind.favourite,
        );
        await pin(_viewer, 'move-pin', _movedPosition);
        expect(savedPositions(favourite), {_person: _initialPosition});
        expect(await positions(_viewer), {_person: _movedPosition});

        final (_, waited) = await afterOwnerScope(
          () => snapshots.restoreFavourite(
            viewerId: _viewer,
            snapshotId: favourite.id,
            clientOpId: 'restore-favourite-after-release',
          ),
        );

        expectWaited(waited: waited);
        expect(await positions(_viewer), {_person: _movedPosition});
      },
    );

    test(
      'anchor reset waits and clears the live anchors after release',
      () async {
        await pin(_viewer, 'initial-pin', _initialPosition);

        final (reset, waited) = await afterOwnerScope(
          () => anchors.resetAll(
            viewerId: _viewer,
            clientOpId: 'reset-after-release',
          ),
        );

        expect(reset.clearedCount, 1);
        expect(await positions(_viewer), isEmpty);
        expectWaited(waited: waited);
      },
    );
  });

  group('Layout favourites stay with their owner', () {
    test(
      "another viewer lists none of a viewer's favourite or history",
      () async {
        await pin(_viewer, 'owner-pin', _initialPosition);
        await pin(_otherViewer, 'other-pin', _movedPosition);

        final favourite = await save(
          'owner-favourite',
          kind: ConstellationLayoutSnapshotKind.favourite,
        );

        final ownerList = await snapshots.list(_viewer);
        expect(
          ownerList.where(
            (s) => s.kind == ConstellationLayoutSnapshotKind.favourite,
          ),
          hasLength(1),
        );
        final otherList = await snapshots.list(_otherViewer);
        expect(
          otherList.where(
            (s) => s.kind == ConstellationLayoutSnapshotKind.favourite,
          ),
          isEmpty,
          reason: "another viewer must not see this viewer's favourite",
        );
        expect(otherList.map((s) => s.id), isNot(contains(favourite.id)));
        expect(await positions(_otherViewer), {_person: _movedPosition});
      },
    );
  });

  group('Anchor batch placement', () {
    final positionedTarget = ConstellationAnchorTarget.person(_person);
    final secondTarget = ConstellationAnchorTarget.person(_secondPerson);

    Future<AnchorApplyBatchResult> placeBoth({String viewer = _viewer}) =>
        anchors.applyBatch(
          viewerId: viewer,
          ops: [
            AnchorApplyOp(
              clientOpId: 'place-first-anchor',
              kind: AnchorOpKind.upsert,
              target: positionedTarget,
              position: _anchorPosition(_movedPosition),
            ),
            AnchorApplyOp(
              clientOpId: 'place-second-anchor',
              kind: AnchorOpKind.upsert,
              target: secondTarget,
              position: _anchorPosition(_initialPosition),
            ),
          ],
        );

    // Observe or abort the real placement transaction at commit.
    Future<void> installCommitProbe(String opId, String statement) async {
      addTearDown(() async {
        await session.writer.execute('''
DROP TRIGGER IF EXISTS placement_commit_probe ON public.constellation_anchor_op_log
''');
        await session.writer.execute(
          'DROP FUNCTION IF EXISTS public.placement_commit_probe()',
        );
      });
      await session.writer.execute('''
CREATE FUNCTION public.placement_commit_probe()
RETURNS trigger LANGUAGE plpgsql AS \$probe\$
BEGIN
  IF NEW.client_op_id = '$opId' THEN
    $statement
  END IF;
  RETURN NEW;
END;
\$probe\$
''');
      await session.writer.execute('''
CREATE CONSTRAINT TRIGGER placement_commit_probe
AFTER INSERT ON public.constellation_anchor_op_log
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION public.placement_commit_probe()
''');
    }

    Future<Map<String, BigInt>> watermarks(String viewer) async {
      final rows = await db
          .customSelect(
            r'''
SELECT target_id, revision
FROM public.constellation_anchor_target_watermark
WHERE viewer_id = $1 AND target_kind = 'PERSON'
''',
            variables: [Variable.withString(viewer)],
          )
          .get();
      return {
        for (final row in rows)
          row.read<String>('target_id'): row.read<BigInt>('revision'),
      };
    }

    Future<Object?> positionedRowCount() async {
      final rows = await session.writer.execute(
        Sql.named('''
SELECT count(*)::int AS count FROM public.constellation_anchor
WHERE viewer_id = @viewer AND target_kind = 'PERSON' AND target_id = @person
'''),
        parameters: {'viewer': _viewer, 'person': _person},
      );
      return rows.single.single;
    }

    test(
      'keeps the position private until commit and exposes only the batch upsert',
      () async {
        await installCommitProbe('place-anchor', '''
PERFORM pg_advisory_xact_lock(hashtextextended('owner_graph:$_otherViewer', 4242));
''');
        late Future<AnchorApplyOpResult> placement;
        await whileOwnerGraphScopeHeld(ownerGraph, _otherViewer, () async {
          placement = pin(
            _viewer,
            'place-anchor',
            _movedPosition,
          ).timeout(ownerGraphWriteLimit)..ignore();
          expectWaited(
            waited: await waitsForOwnerGraphScope(
              session.writer,
              _otherViewer,
              placement,
            ),
          );
          expect(await positionedRowCount(), 0);
          expect(await positions(_viewer), isEmpty);
        });

        final placed = await placement;
        expect(await positionedRowCount(), 1);
        expect(await positions(_viewer), {_person: _movedPosition});
        expect(
          await anchors.readWatermark(_viewer),
          placed.resultingTargetRevision,
        );

        final exposed = [
          for (final path in [
            'lib/data/repository/constellation_anchor_repository.dart',
            'lib/domain/port/constellation_anchor_repository_port.dart',
          ])
            if (RegExp(
              r'\bupsertScoped\s*\(',
            ).hasMatch(File(path).readAsStringSync()))
              path,
        ];
        expect(
          exposed,
          isEmpty,
          reason: 'The repository and its port must expose only batch upserts.',
        );
      },
    );

    test(
      'advances all named targets and rejects stale conditional writes',
      () async {
        await pin(_viewer, 'positioned-target-pin', _initialPosition);
        await pin(
          _viewer,
          'second-target-pin',
          _initialPosition,
          person: _secondPerson,
        );
        final before = await watermarks(_viewer);
        expect(before.keys, unorderedEquals([_person, _secondPerson]));

        final batch = await placeBoth();
        expect(
          batch.results.map((result) => result.status),
          [AnchorOpStatus.ok, AnchorOpStatus.ok],
        );

        final committed = await watermarks(_viewer);
        final positionsAfterWrite = {
          _person: _movedPosition,
          _secondPerson: _initialPosition,
        };
        expect(await positions(_viewer), positionsAfterWrite);
        final cursor = await anchors.readWatermark(_viewer);
        for (final target in [positionedTarget, secondTarget]) {
          final targetId = target.id;
          expect(committed[targetId], greaterThan(before[targetId]!));
          final rejected = await anchors.applyBatch(
            viewerId: _viewer,
            ops: [
              AnchorApplyOp(
                clientOpId: 'stale-$targetId',
                kind: AnchorOpKind.upsert,
                target: target,
                position: _anchorPosition((7.25, -9.5, 1)),
                ifRevision: ConstellationAnchorRevision(before[targetId]!),
              ),
            ],
          );
          expect(rejected.results.single.status, AnchorOpStatus.rejected);
          expect(rejected.results.single.reason, 'conflict');
          expect(rejected.afterRevision, cursor);
          expect(await positions(_viewer), positionsAfterWrite);
          expect(await watermarks(_viewer), committed);
        }
      },
    );

    test(
      'rolls back the inserted anchor and every named watermark on failure',
      () async {
        await pin(_viewer, 'pin-before-reset', _initialPosition);
        await anchors.resetAll(
          viewerId: _viewer,
          clientOpId: 'reset-before-write',
        );
        await pin(
          _viewer,
          'second-target-pin',
          _initialPosition,
          person: _secondPerson,
        );
        final before = await watermarks(_viewer);
        expect(before.keys, unorderedEquals([_person, _secondPerson]));
        expect(await positionedRowCount(), 0);
        await installCommitProbe('place-second-anchor', '''
IF (
  SELECT count(*)
  FROM public.constellation_anchor a
  JOIN public.constellation_anchor_target_watermark w
    USING (viewer_id, target_kind, target_id)
  WHERE a.viewer_id = '$_viewer' AND a.revision = w.revision
    AND a.tombstone_at IS NULL
    AND ((a.target_id = '$_person' AND w.revision > ${before[_person]!})
      OR (a.target_id = '$_secondPerson' AND w.revision > ${before[_secondPerson]!}))
) <> 2 THEN
  RAISE EXCEPTION 'batch placement did not write both anchors and watermarks';
END IF;
RAISE EXCEPTION 'abort after both anchor writes';
''');

        await expectLater(
          placeBoth(),
          throwsA(
            isA<ServerException>().having(
              (error) => error.message,
              'commit fault',
              'abort after both anchor writes',
            ),
          ),
        );

        expect(await positionedRowCount(), 0);
        expect(await positions(_viewer), {_secondPerson: _initialPosition});
        expect(await watermarks(_viewer), before);
      },
    );

    test(
      'rejects a viewer outside the held scope before changing their graph',
      () async {
        await pin(_otherViewer, 'outside-viewer-pin', _initialPosition);
        await pin(
          _otherViewer,
          'outside-viewer-second-pin',
          _initialPosition,
          person: _secondPerson,
        );
        final beforePositions = await positions(_otherViewer);
        final beforeWatermarks = await watermarks(_otherViewer);

        await OwnerGraphUnitOfWork(db).run({_viewer}, _otherViewer, (_) async {
          // Catch the rejection inside run so a write followed by a throw
          // would still commit and be detectable.
          await expectLater(
            () => placeBoth(viewer: _otherViewer),
            throwsA(anyOf(isA<StateError>(), isA<ArgumentError>())),
          );
        });

        expect(await positions(_otherViewer), beforePositions);
        expect(await watermarks(_otherViewer), beforeWatermarks);
        expect(await positions(_viewer), isEmpty);
        expect(await watermarks(_viewer), isEmpty);
      },
    );

    test(
      'writes use the registered owner transaction when the app supplies one',
      () async {
        addTearDown(() async {
          getIt.skipDoubleRegistration = false;
          await getIt.reset();
        });
        await configureSessionDatabaseTestGraph(target.databaseEnv);
        final probe = _ObservedOwnerGraph(getIt<OwnerGraphTransactionPort>());
        getIt.pushNewScope(
          init: (scope) => scope.registerSingleton<OwnerGraphTransactionPort>(
            probe,
          ),
        );
        addTearDown(getIt.popScope);
        // Startup can resolve both repositories before the probe is installed.
        await getIt
            .resetLazySingleton<ScopedConstellationAnchorRepositoryPort>();
        await getIt
            .resetLazySingleton<ConstellationLayoutSnapshotRepositoryPort>();

        await pin(
          _viewer,
          'place-through-app',
          _movedPosition,
          repository: getIt<ScopedConstellationAnchorRepositoryPort>(),
        );
        final snapshot = await save(
          'snapshot-through-app',
          repository: getIt<ConstellationLayoutSnapshotRepositoryPort>(),
        );
        expect(await positions(_viewer), {_person: _movedPosition});
        expect(savedPositions(snapshot), {_person: _movedPosition});
        expect(
          probe.calls.map((call) => (call.actor, call.repeatableRead)),
          [(_viewer, true), (_viewer, false)],
          reason:
              'The app binding must run the anchor batch and snapshot save.',
        );
        expect(
          probe.calls.map((call) => call.owners),
          [
            {_viewer},
            {_viewer},
          ],
        );
      },
    );
  });

  test(
    'anchor placement, layout changes and reset persist with database defaults',
    () async {
      final pinned = await pin(_viewer, 'place-pin', _initialPosition);
      expect(await positions(_viewer), {_person: _initialPosition});
      expect(
        await anchors.readWatermark(_viewer),
        pinned.resultingTargetRevision,
      );

      final original = await save('save-layout');
      expect(savedPositions(original), {_person: _initialPosition});
      await pin(_viewer, 'move-pin', _movedPosition);
      await save(
        'set-favourite',
        kind: ConstellationLayoutSnapshotKind.favourite,
      );
      await snapshots.restoreFavourite(
        viewerId: _viewer,
        snapshotId: original.id,
        clientOpId: 'restore-favourite',
      );
      final favourite = (await snapshots.list(_viewer)).singleWhere(
        (snapshot) =>
            snapshot.kind == ConstellationLayoutSnapshotKind.favourite,
      );
      expect(savedPositions(favourite), {_person: _initialPosition});
      expect(await positions(_viewer), {_person: _movedPosition});

      await snapshots.restore(
        viewerId: _viewer,
        snapshotId: original.id,
        clientOpId: 'restore-layout',
      );
      expect(await positions(_viewer), {_person: _initialPosition});

      final reset = await anchors.resetAll(
        viewerId: _viewer,
        clientOpId: 'reset-layout',
        saveHistory: true,
      );
      expect(reset.clearedCount, 1);
      expect(await positions(_viewer), isEmpty);
      final undo = (await snapshots.list(_viewer)).singleWhere(
        (snapshot) =>
            snapshot.reason == ConstellationLayoutSnapshotReason.reset,
      );
      expect(savedPositions(undo), {_person: _initialPosition});

      await expectDefaultOwnerScopeEnforcement(db);
    },
  );

  group('Constellation writes with owner scope enforcement enabled', () {
    Future<TenturaDb> enforcedDatabase() async {
      await enforceOwnerScope(session);
      final enforced = openDisposablePgDatabase(target);
      addTearDown(enforced.close);
      return enforced;
    }

    Future<List<Object?>> receipts() async {
      final rows = await session.writer.execute(
        Sql.named('''
SELECT client_op_id FROM public.constellation_anchor_op_log
WHERE viewer_id = @viewer ORDER BY revision
'''),
        parameters: {'viewer': _viewer},
      );
      return [for (final row in rows) row.single];
    }

    Future<int> targetRevision() async {
      final rows = await session.writer.execute(
        Sql.named('''
SELECT revision::int FROM public.constellation_anchor_target_watermark
WHERE viewer_id = @viewer AND target_kind = 'PERSON' AND target_id = @person
'''),
        parameters: {'viewer': _viewer, 'person': _person},
      );
      return rows.single.single! as int;
    }

    test('anchor batch commits its position, revision and receipt', () async {
      final repository = ConstellationAnchorRepository(
        await enforcedDatabase(),
      );
      final result = await pin(
        _viewer,
        'enforced-pin',
        _initialPosition,
        repository: repository,
      );

      expect(await positions(_viewer), {_person: _initialPosition});
      expect(await receipts(), ['enforced-pin']);
      final cursor = await repository.readWatermark(_viewer);
      expect(cursor, result.resultingTargetRevision);
      expect(BigInt.from(await targetRevision()), cursor.value);
    });

    test('snapshot save commits the current layout', () async {
      await pin(_viewer, 'initial-pin', _initialPosition);
      final repository = ConstellationLayoutSnapshotRepository(
        await enforcedDatabase(),
      );
      final saved = await save('enforced-save', repository: repository);

      final listed = (await repository.list(_viewer)).single;
      expect(listed.id, saved.id);
      expect(savedPositions(listed), {_person: _initialPosition});
    });

    test(
      'snapshot restore commits the saved layout and records undo history',
      () async {
        await pin(_viewer, 'initial-pin', _initialPosition);
        final saved = await save('save-before-move');
        await pin(_viewer, 'move-pin', _movedPosition);
        final revisionBefore = await targetRevision();
        final repository = ConstellationLayoutSnapshotRepository(
          await enforcedDatabase(),
        );

        await repository.restore(
          viewerId: _viewer,
          snapshotId: saved.id,
          clientOpId: 'enforced-restore',
        );

        expect(await positions(_viewer), {_person: _initialPosition});
        expect(await targetRevision(), greaterThan(revisionBefore));
        final undo = (await repository.list(_viewer)).singleWhere(
          (item) => item.reason == ConstellationLayoutSnapshotReason.restore,
        );
        expect(savedPositions(undo), {_person: _movedPosition});
      },
    );

    test(
      'favourite restore commits both the old favourite and undo history',
      () async {
        await pin(_viewer, 'initial-pin', _initialPosition);
        final saved = await save('save-before-move');
        await pin(_viewer, 'move-pin', _movedPosition);
        await save(
          'save-new-favourite',
          kind: ConstellationLayoutSnapshotKind.favourite,
        );
        final repository = ConstellationLayoutSnapshotRepository(
          await enforcedDatabase(),
        );

        await repository.restoreFavourite(
          viewerId: _viewer,
          snapshotId: saved.id,
          clientOpId: 'enforced-restore-favourite',
        );

        final listed = await repository.list(_viewer);
        final favourite = listed.singleWhere(
          (item) => item.kind == ConstellationLayoutSnapshotKind.favourite,
        );
        expect(savedPositions(favourite), {_person: _initialPosition});
        final undo = listed.singleWhere(
          (item) =>
              item.kind == ConstellationLayoutSnapshotKind.history &&
              item.reason == ConstellationLayoutSnapshotReason.restore,
        );
        expect(savedPositions(undo), {_person: _movedPosition});
        expect(await positions(_viewer), {_person: _movedPosition});
      },
    );

    test(
      'anchor reset commits its cleared count, revision, receipt and undo history',
      () async {
        await pin(_viewer, 'initial-pin', _initialPosition);
        final enforced = await enforcedDatabase();
        final repository = ConstellationAnchorRepository(enforced);
        final revisionBefore = await targetRevision();

        final reset = await repository.resetAll(
          viewerId: _viewer,
          clientOpId: 'enforced-reset',
          saveHistory: true,
        );

        expect(reset.clearedCount, 1);
        expect(await positions(_viewer), isEmpty);
        expect(await repository.readWatermark(_viewer), reset.afterRevision);
        expect(await targetRevision(), greaterThan(revisionBefore));
        expect(await receipts(), ['initial-pin', 'enforced-reset']);
        final undo = (await ConstellationLayoutSnapshotRepository(
          enforced,
        ).list(_viewer)).single;
        expect(undo.reason, ConstellationLayoutSnapshotReason.reset);
        expect(savedPositions(undo), {_person: _initialPosition});
      },
    );
  });
}

final class _ObservedOwnerGraph implements OwnerGraphTransactionPort {
  _ObservedOwnerGraph(this.delegate);

  final OwnerGraphTransactionPort delegate;
  final calls = <({Set<String> owners, String actor, bool repeatableRead})>[];

  @override
  Future<T> run<T>(
    Set<String> ownerIds,
    String actorUserId,
    Future<T> Function(OwnerGraphScope scope) body,
  ) {
    calls.add((owners: ownerIds, actor: actorUserId, repeatableRead: false));
    return delegate.run(ownerIds, actorUserId, body);
  }

  @override
  Future<T> runRepeatableRead<T>(
    String ownerId,
    String actorUserId,
    Future<T> Function(OwnerGraphScope scope) body, {
    int maxAttempts = 3,
    Future<void> Function()? beforeScopeAttempt,
    Future<void> Function()? afterScopeWait,
  }) {
    calls.add((owners: {ownerId}, actor: actorUserId, repeatableRead: true));
    return delegate.runRepeatableRead(
      ownerId,
      actorUserId,
      body,
      maxAttempts: maxAttempts,
      beforeScopeAttempt: beforeScopeAttempt,
      afterScopeWait: afterScopeWait,
    );
  }
}
