@Tags(['pg'])
library;

import 'dart:async';
import 'dart:convert';

import 'package:graphql_schema2/graphql_schema2.dart';
import 'package:graphql_server2/graphql_server2.dart';
import 'package:logging/logging.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_server/api/controllers/graphql/input/_input_types.dart';
import 'package:tentura_server/api/controllers/graphql/mappers/constellation_gql_maps.dart';
import 'package:tentura_server/api/controllers/graphql/mutation/mutation_constellation_layout_snapshot.dart';
import 'package:tentura_server/api/controllers/graphql/query/query_constellation_layout_snapshots.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide ConstellationAnchor, isNotNull, isNull;
import 'package:tentura_server/data/repository/constellation_anchor_repository.dart';
import 'package:tentura_server/data/repository/constellation_layout_snapshot_repository.dart';
import 'package:tentura_server/data/repository/constellation_tag_magnet_repository.dart';
import 'package:tentura_server/data/repository/owner_graph_unit_of_work.dart';
import 'package:tentura_server/domain/entity/constellation_layout_snapshot.dart';
import 'package:tentura_server/domain/entity/constellation_tag_magnet.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';
import 'package:tentura_server/domain/use_case/constellation_layout_snapshot_case.dart';

import '../../support/constellation_anchor_batch_fixture.dart';
import '../../support/disposable_pg_target.dart';

/// Saved Field layouts: a rolling history of the newest 20 snapshots, one
/// favourite per viewer, restore through the anchor write path (one realtime
/// hint, a `restore` history snapshot first) and an atomic reset that records
/// its own undo snapshot.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_CONSTELLATION_LAYOUT_SNAPSHOT_TEST_DB',
    defaultNamePrefix: 'tentura_test_layoutsnap',
  );
  final pgSkip = await pgSkipReason(target);
  if (pgSkip != null) {
    test('Postgres unavailable', () {}, skip: pgSkip);
    return;
  }

  const viewer = 'Ulsviewer0001';
  const otherViewer = 'Ulsviewer0002';
  const personA = 'Ulsperson0001';
  const personB = 'Ulsperson0002';
  const personNew = 'Ulsperson0003';
  const personGone = 'Ulsperson0004';

  ConstellationAnchorPosition at(double x, double y) =>
      ConstellationAnchorPosition(
        xUnits: x,
        yUnits: y,
        coordinateSpaceVersion: 1,
      );

  late DisposablePgWriterSession session;
  late TenturaDb db;
  late ConstellationAnchorRepository anchors;
  late ConstellationLayoutSnapshotRepository snapshots;
  late Connection listener;
  late StreamSubscription<String> subscription;
  final hints = <Map<String, dynamic>>[];

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 200));

  Future<void> pin(String person, double x, double y) =>
      anchors.applyAnchorUpsert(
        viewerId: viewer,
        context: '',
        target: ConstellationAnchorTarget.person(person),
        position: at(x, y),
      );

  /// Live anchors of [viewerId] as `personId -> (x, y)`.
  Future<Map<String, (double, double)>> pinned([String? viewerId]) async {
    final rows = await db
        .customSelect(
          'SELECT person_id, x_units, y_units '
          'FROM public.constellation_anchor '
          "WHERE viewer_id = '${viewerId ?? viewer}' "
          'AND person_id IS NOT NULL',
        )
        .get();
    return {
      for (final r in rows)
        r.read<String>('person_id'): (
          r.read<double>('x_units'),
          r.read<double>('y_units'),
        ),
    };
  }

  /// Anchors stored in a snapshot as `personId -> (x, y)`.
  Future<Map<String, (double, double)>> payload(String snapshotId) async {
    final row = await db
        .customSelect(
          'SELECT anchors::text AS a '
          'FROM public.constellation_layout_snapshot '
          "WHERE id = '$snapshotId'",
        )
        .getSingle();
    final list = jsonDecode(row.read<String>('a')) as List<dynamic>;
    return {
      for (final raw in list.cast<Map<String, dynamic>>())
        if (raw['targetKind'] == 'person')
          raw['targetId'] as String: (
            (raw['x'] as num).toDouble(),
            (raw['y'] as num).toDouble(),
          ),
    };
  }

  Future<void> failSnapshotInserts() async {
    await db.customStatement(r'''
CREATE OR REPLACE FUNCTION public.fail_snapshot_insert() RETURNS trigger
LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'forced snapshot failure'; END $$
''');
    await db.customStatement('''
CREATE TRIGGER fail_snapshot_insert BEFORE INSERT
ON public.constellation_layout_snapshot
FOR EACH ROW EXECUTE FUNCTION public.fail_snapshot_insert()
''');
  }

  /// Stored kind: 0 = the single favourite, 1 = rolling history.
  Future<int> snapshotCount(int kind) async =>
      (await db
              .customSelect(
                'SELECT count(*)::int AS c '
                'FROM public.constellation_layout_snapshot '
                "WHERE viewer_id = '$viewer' AND kind = $kind",
              )
              .getSingle())
          .read<int>('c');

  Future<ConstellationLayoutSnapshot> saveHistory(String opId) =>
      snapshots.save(
        viewerId: viewer,
        kind: ConstellationLayoutSnapshotKind.history,
        reason: ConstellationLayoutSnapshotReason.manual,
        clientOpId: opId,
      );

  Future<ConstellationLayoutSnapshot> saveFavourite(String opId) =>
      snapshots.save(
        viewerId: viewer,
        kind: ConstellationLayoutSnapshotKind.favourite,
        reason: ConstellationLayoutSnapshotReason.manual,
        clientOpId: opId,
      );

  Future<void> restore(String snapshotId, String opId, {String? as}) =>
      snapshots.restore(
        viewerId: as ?? viewer,
        snapshotId: snapshotId,
        clientOpId: opId,
      );

  setUpAll(() async {
    session = await setUpDisposablePgWriter(target: target);
    db = openDisposablePgDatabase(target);
    anchors = constellationAnchorRepositoryFor(db);
    snapshots = ConstellationLayoutSnapshotRepository(db);
    listener = await Connection.open(
      target.databaseEnv.pgEndpoint,
      settings: target.databaseEnv.pgEndpointSettings,
    );
    await listener.execute('LISTEN entity_changes');
    subscription = listener.channels['entity_changes'].listen((payload) {
      final message = jsonDecode(payload) as Map<String, dynamic>;
      if (message['entity'] == 'constellation_anchor') hints.add(message);
    });
  });

  tearDownAll(() async {
    await subscription.cancel();
    await listener.close();
    await tearDownDisposablePgWriter(session: session, drift: db);
  });

  setUp(() async {
    await db.customStatement(
      'DROP TRIGGER IF EXISTS fail_snapshot_insert '
      'ON public.constellation_layout_snapshot',
    );
    await db.customStatement(
      'TRUNCATE public.constellation_layout_snapshot, '
      'public.constellation_anchor, public.constellation_anchor_cursor, '
      'public.constellation_anchor_op_log, '
      'public.constellation_anchor_target_watermark CASCADE',
    );
    for (final id in [
      viewer,
      otherViewer,
      personA,
      personB,
      personNew,
      personGone,
    ]) {
      await db.customStatement('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES ('$id', '$id', 'pk-$id') ON CONFLICT (id) DO NOTHING
''');
    }
    await pin(personA, 1, 1);
    await pin(personB, 2, 2);
    await settle();
    hints.clear();
  });

  group('Layout snapshot magnets', () {
    late ConstellationTagMagnetRepository magnets;
    var op = 0;

    Future<void> ownerSql(String sql) => OwnerGraphUnitOfWork(db).run(
      {viewer},
      viewer,
      (_) => db.customStatement(sql),
    );

    setUp(() async {
      magnets = ConstellationTagMagnetRepository(db);
      await ownerSql('''
INSERT INTO public.person_tag (id, owner_id, name, glyph, color, ord)
VALUES ('T1', '$viewer', 'One', 'A', 0, 0),
       ('T2', '$viewer', 'Two', 'B', 1, 1),
       ('T3', '$viewer', 'Three', 'C', 2, 2)
''');
      addTearDown(
        () => ownerSql(
          "DELETE FROM public.person_tag WHERE owner_id = '$viewer'",
        ),
      );
    });

    Future<ConstellationTagMagnet> place(String tag, double x, double y) =>
        magnets.upsert(
          viewerId: viewer,
          tagId: tag,
          xUnits: x,
          yUnits: y,
          clientOpId: 'place-${op++}',
        );

    Future<Map<String, (double, double)>> livePositions() async => {
      for (final m in await magnets.list(viewer)) m.tagId: (m.xUnits, m.yUnits),
    };

    const savedMagnets = [
      {'tagId': 'T1', 'xUnits': 10.0, 'yUnits': -5.0},
      {'tagId': 'T2', 'xUnits': -20.0, 'yUnits': 30.0},
    ];

    test('list preserves both saved positions for every wire reason', () async {
      const reasons = ConstellationLayoutSnapshotReason.values;
      expect(reasons.map((r) => r.name), [
        'manual',
        'restore',
        'reset',
        'rebuild',
      ]);
      await place('T1', 10, -5);
      await place('T2', -20, 30);
      final ids = <String, int>{};
      for (final reason in reasons) {
        final saved = await snapshots.save(
          viewerId: viewer,
          kind: ConstellationLayoutSnapshotKind.history,
          reason: reason,
          clientOpId: 'save-${reason.name}',
        );
        ids[saved.id] = reason.index;
      }
      await place('T1', 35, 35);
      await place('T3', 4, 8);

      final listed = await snapshots.list(viewer);
      expect(listed.map((s) => s.id), unorderedEquals(ids.keys));
      for (final snapshot in listed) {
        final wire = constellationLayoutSnapshotToGqlMap(snapshot);
        expect(wire['reason'], ids[snapshot.id]);
        expect(wire['magnets'], unorderedEquals(savedMagnets));
      }
    });

    test('a save without magnets stores an explicit empty section', () async {
      final saved = await saveHistory('empty');
      // Read the whole row as JSON so an absent section is an assertion
      // failure, not a reference to a nonexistent column on an older schema.
      final row = await db
          .customSelect(
            'SELECT to_jsonb(s)::text AS payload '
            'FROM public.constellation_layout_snapshot s '
            "WHERE id = '${saved.id}'",
          )
          .getSingle();
      final stored =
          jsonDecode(row.read<String>('payload')) as Map<String, dynamic>;
      expect(stored, containsPair('magnets', isEmpty));
    });

    test(
      'restore moves anchors and magnets together and advances the revision',
      () async {
        await place('T1', 10, -5);
        final saved = await saveHistory('before-moves');
        final moved = await place('T1', 35, 35);
        await pin(personA, 8, 9);
        expect((await pinned())[personA], (8.0, 9.0));
        expect(await livePositions(), {'T1': (35.0, 35.0)});

        await restore(saved.id, 'restore-both');

        expect(await pinned(), {personA: (1.0, 1.0), personB: (2.0, 2.0)});
        expect(await livePositions(), {'T1': (10.0, -5.0)});
        expect(
          (await magnets.list(viewer)).single.revision,
          greaterThan(moved.revision),
        );
      },
    );

    for (final empty in [true, false]) {
      test(
        'restore removes later magnets from a previously ${empty ? 'empty' : 'populated'} layout',
        () async {
          if (!empty) await place('T1', 10, -5);
          final saved = await saveHistory('before-new-tag');
          await place('T3', 4, 8);
          expect(await livePositions(), contains('T3'));

          await restore(saved.id, 'remove-new-tag');

          expect(await livePositions(), {if (!empty) 'T1': (10.0, -5.0)});
        },
      );
    }

    test(
      'an anchors-only restore preserves live magnets and captures them for undo',
      () async {
        await place('T1', 35, 35);
        await ownerSql('''
INSERT INTO public.constellation_layout_snapshot
  (id, viewer_id, kind, reason, anchors, anchor_count, client_op_id)
VALUES ('LS_old', '$viewer', 1, 0,
  '[{"targetKind":"person","targetId":"$personA","x":1,"y":1,"coordinateSpaceVersion":1},
    {"targetKind":"person","targetId":"$personB","x":2,"y":2,"coordinateSpaceVersion":1}]',
  2, 'old-save')
''');
        await pin(personA, 8, 9);
        await pin(personNew, -1, 7);
        await place('T1', 10, -5);
        await place('T2', -20, 30);
        final before = await magnets.list(viewer);
        expect(before, hasLength(2));

        await restore('LS_old', 'restore-old');

        expect(await pinned(), {personA: (1.0, 1.0), personB: (2.0, 2.0)});
        // Live magnet equality includes the revision as well as both units.
        expect(await magnets.list(viewer), before);
        final useCase = ConstellationLayoutSnapshotCase(
          snapshots,
          env: target.databaseEnv,
          logger: Logger('LayoutSnapshotMagnetsTest'),
        );
        final graphQL = GraphQL(
          graphQLSchema(
            queryType: objectType(
              'Query',
              fields: QueryConstellationLayoutSnapshots(
                constellationLayoutSnapshotCase: useCase,
              ).all,
            ),
          ),
        );
        final data =
            await graphQL.parseAndExecute(
                  '''
query {
  constellationLayoutSnapshots {
    id reason magnets { tagId xUnits yUnits }
  }
}
''',
                  globalVariables: {
                    kGlobalInputQueryJwt: const JwtEntity(sub: viewer),
                  },
                )
                as Map<String, dynamic>;
        final listed = (data['constellationLayoutSnapshots'] as List)
            .cast<Map<String, dynamic>>();
        final old = listed.singleWhere((s) => s['id'] == 'LS_old');
        final undo = listed.singleWhere((s) => s['reason'] == 1);
        expect(
          old['magnets'],
          isA<List<Object?>>().having((m) => m, 'positions', isEmpty),
        );
        expect(undo['magnets'], unorderedEquals(savedMagnets));
      },
    );

    test(
      'restore skips a deleted tag but restores the remaining layout',
      () async {
        await place('T1', 10, -5);
        await place('T2', -20, 30);
        final saved = await saveHistory('before-delete');
        await ownerSql("DELETE FROM public.person_tag WHERE id = 'T2'");
        await place('T1', 35, 35);
        await pin(personA, 8, 9);

        await restore(saved.id, 'after-delete');

        expect(await pinned(), {personA: (1.0, 1.0), personB: (2.0, 2.0)});
        expect(await livePositions(), {'T1': (10.0, -5.0)});
      },
    );

    test(
      'restoring a favourite copies history magnets, not live ones',
      () async {
        await place('T1', 10, -5);
        await place('T2', -20, 30);
        final history = await saveHistory('source');
        await place('T1', 35, 35);
        await place('T3', 4, 8);

        await snapshots.restoreFavourite(
          viewerId: viewer,
          snapshotId: history.id,
          clientOpId: 'make-favourite',
        );

        final listed = await snapshots.list(viewer);
        final favourite = listed.singleWhere((s) => s.kind.index == 0);
        expect(
          constellationLayoutSnapshotToGqlMap(favourite)['magnets'],
          unorderedEquals(savedMagnets),
        );
        expect(await livePositions(), {
          'T1': (35.0, 35.0),
          'T2': (-20.0, 30.0),
          'T3': (4.0, 8.0),
        });
      },
    );
  });

  group('saving and listing', () {
    test('a saved snapshot lists with the anchors it captured', () async {
      final saved = await saveHistory('save-1');

      expect(saved.anchorCount, 2);
      final listed = await snapshots.list(viewer);
      expect(listed.map((s) => s.id), [saved.id]);
      expect(listed.single.kind, ConstellationLayoutSnapshotKind.history);
      expect(listed.single.anchorCount, 2);
      expect(await payload(saved.id), {
        personA: (1.0, 1.0),
        personB: (2.0, 2.0),
      });
    });

    test('list returns saved coordinates only to their viewer', () async {
      await pin(personA, -3.25, 4.5);
      final saved = await saveHistory('read-anchors');
      await pin(personA, 9, 9);

      final listed = (await snapshots.list(viewer)).single;
      expect(listed.id, saved.id);
      expect(
        {
          for (final a in listed.anchors)
            a.targetId: (a.targetKind, a.x, a.y, a.coordinateSpaceVersion),
        },
        {
          personA: (ConstellationAnchorTargetKind.person, -3.25, 4.5, 1),
          personB: (ConstellationAnchorTargetKind.person, 2.0, 2.0, 1),
        },
      );
      expect(await snapshots.list(otherViewer), isEmpty);
    });

    test(
      'favourite undo restores only the favourite and replays safely',
      () async {
        final previous = await saveFavourite('fav-before');
        for (var i = 0; i < 20; i++) {
          await saveHistory('between-favourites-$i');
        }
        await pin(personA, 6, 7);
        await saveFavourite('fav-after');
        await snapshots.restoreFavourite(
          viewerId: viewer,
          snapshotId: previous.id,
          clientOpId: 'fav-undo',
        );
        final favourite = (await snapshots.list(viewer)).singleWhere(
          (s) => s.kind == ConstellationLayoutSnapshotKind.favourite,
        );
        expect(await payload(favourite.id), {
          personA: (1.0, 1.0),
          personB: (2.0, 2.0),
        });
        expect((await pinned())[personA], (6.0, 7.0));
        await snapshots.restoreFavourite(
          viewerId: viewer,
          snapshotId: '',
          clientOpId: 'fav-clear',
        );
        final newer = await saveFavourite('fav-newer');
        await snapshots.restoreFavourite(
          viewerId: viewer,
          snapshotId: '',
          clientOpId: 'fav-clear',
        );
        expect(
          (await snapshots.list(viewer))
              .singleWhere(
                (s) => s.kind == ConstellationLayoutSnapshotKind.favourite,
              )
              .id,
          newer.id,
        );
        await expectLater(
          snapshots.restoreFavourite(
            viewerId: otherViewer,
            snapshotId: previous.id,
            clientOpId: 'foreign-fav',
          ),
          throwsA(isA<PeopleTagsException>()),
        );
      },
    );

    test('the 21st history snapshot drops the oldest', () async {
      final ids = <String>[];
      for (var i = 0; i < 21; i++) {
        ids.add((await saveHistory('save-$i')).id);
      }

      final listed = (await snapshots.list(viewer))
          .where((s) => s.kind == ConstellationLayoutSnapshotKind.history)
          .map((s) => s.id)
          .toSet();
      expect(listed, hasLength(20));
      expect(listed, isNot(contains(ids.first)));
      expect(listed, contains(ids.last));
    });

    test(
      'a viewer keeps one favourite; saving another overwrites it',
      () async {
        await saveFavourite('fav-1');
        await pin(personA, 5, 5);
        final second = await saveFavourite('fav-2');

        expect(await snapshotCount(0), 1);
        final favourites = (await snapshots.list(viewer)).where(
          (s) => s.kind == ConstellationLayoutSnapshotKind.favourite,
        );
        expect(favourites.map((s) => s.id), [second.id]);
        expect((await payload(second.id))[personA], (5.0, 5.0));
      },
    );

    test(
      'a history save replayed by operation id saves nothing twice',
      () async {
        final first = await saveHistory('save-replay');
        final retry = await saveHistory('save-replay');

        expect(retry.id, first.id);
        expect(await snapshotCount(1), 1);
      },
    );

    test('a favourite save replayed by operation id changes nothing', () async {
      final first = await saveFavourite('fav-replay');
      await pin(personA, 5, 5);
      final retry = await saveFavourite('fav-replay');

      expect(retry.id, first.id);
      expect(await snapshotCount(0), 1);
      expect((await payload(first.id))[personA], (1.0, 1.0));
    });
  });

  group('Restoring only the favourite', () {
    const favouriteKind = ConstellationLayoutSnapshotKind.favourite;
    const savedPositions = {personA: (1.0, 1.0), personB: (2.0, 2.0)};
    const livePositions = {personA: (-3.25, 4.5), personB: (2.0, 2.0)};

    Map<String, (double, double)> positionsOf(
      ConstellationLayoutSnapshot saved,
    ) => {
      for (final anchor in saved.anchors) anchor.targetId: (anchor.x, anchor.y),
    };

    Future<ConstellationLayoutSnapshot> currentFavourite() async {
      final listed = await snapshots.list(viewer);
      return listed.where((snapshot) => snapshot.kind == favouriteKind).single;
    }

    Future<ConstellationLayoutSnapshot> saveThenMove() async {
      final favourite = await saveFavourite('save-favourite');
      expect(positionsOf(favourite), savedPositions);
      await pin(personA, -3.25, 4.5);
      expect(await pinned(), livePositions);
      return favourite;
    }

    Future<void> restoreFavourite(String snapshotId, String opId) =>
        snapshots.restoreFavourite(
          viewerId: viewer,
          snapshotId: snapshotId,
          clientOpId: opId,
        );

    for (final (description, secondOpId) in [
      ('the same operation id', 'op1'),
      ('a fresh operation id', 'op2'),
    ]) {
      test(
        'restoring the current favourite twice with $description keeps both layouts',
        () async {
          final favourite = await saveThenMove();
          final layouts = <Map<String, Object>>[];

          for (final opId in ['op1', secondOpId]) {
            await restoreFavourite(favourite.id, opId);
            final saved = await currentFavourite();
            layouts.add({
              'live pins': await pinned(),
              'favourite id': saved.id,
              'favourite pins': positionsOf(saved),
            });
          }

          final expectedLayout = {
            'live pins': livePositions,
            'favourite id': favourite.id,
            'favourite pins': savedPositions,
          };
          expect(layouts, [expectedLayout, expectedLayout]);
        },
      );
    }

    test(
      'restoring the current favourite records a receipt and keeps both layouts',
      () async {
        const opId = 'op1';
        final favourite = await saveThenMove();
        final history = await saveHistory('existing-history');

        await restoreFavourite(favourite.id, opId);

        final savedFavourite = await currentFavourite();
        expect(savedFavourite.id, favourite.id);
        expect(positionsOf(savedFavourite), savedPositions);
        expect(await pinned(), livePositions);

        final beforeSave = await snapshots.list(viewer);
        final idsBeforeSave = beforeSave.map((snapshot) => snapshot.id).toSet();
        expect(idsBeforeSave, contains(history.id));

        final receipt = await db
            .customSelect(
              'SELECT id FROM public.constellation_layout_snapshot '
              r'WHERE viewer_id = $1 AND client_op_id = $2',
              variables: const [
                Variable<String>(viewer),
                Variable<String>(opId),
              ],
            )
            .getSingleOrNull();
        final saved = await saveHistory(opId);
        final afterSave = await snapshots.list(viewer);

        expect(
          {
            'operation receipt id before save': receipt?.read<String>('id'),
            'snapshot ids': afterSave.map((snapshot) => snapshot.id).toSet(),
            'returned an existing snapshot': idsBeforeSave.contains(saved.id),
          },
          {
            'operation receipt id before save': saved.id,
            'snapshot ids': idsBeforeSave,
            'returned an existing snapshot': true,
          },
        );
      },
    );

    test(
      'retrying a restore keeps a newer favourite and leaves history and live pins intact',
      () async {
        final original = await saveThenMove();
        await restoreFavourite(original.id, 'op1');
        await pin(personA, 8, -6);
        final newer = await saveFavourite('fav-b');
        const newerPositions = {personA: (8.0, -6.0), personB: (2.0, 2.0)};
        expect(positionsOf(newer), newerPositions);

        final beforeRetry = await snapshots.list(viewer);
        expect(
          beforeRetry
              .where((snapshot) => snapshot.id == original.id)
              .single
              .kind,
          ConstellationLayoutSnapshotKind.history,
        );
        expect(
          beforeRetry
              .where((snapshot) => snapshot.kind == favouriteKind)
              .single
              .id,
          newer.id,
        );
        final pinsBeforeRetry = await pinned();
        final watermarkBeforeRetry = (await anchors.readWatermark(
          viewer,
        )).value;

        await restoreFavourite(original.id, 'op1');

        final afterRetry = await snapshots.list(viewer);
        final favourite = afterRetry
            .where((s) => s.kind == favouriteKind)
            .single;
        expect(
          {
            'favourite id': favourite.id,
            'favourite pins': positionsOf(favourite),
            'original snapshot kind': afterRetry
                .where((snapshot) => snapshot.id == original.id)
                .singleOrNull
                ?.kind,
            'snapshot ids': afterRetry.map((snapshot) => snapshot.id).toSet(),
            'live pins': await pinned(),
            'live watermark': (await anchors.readWatermark(viewer)).value,
          },
          {
            'favourite id': newer.id,
            'favourite pins': newerPositions,
            'original snapshot kind': ConstellationLayoutSnapshotKind.history,
            'snapshot ids': beforeRetry.map((snapshot) => snapshot.id).toSet(),
            'live pins': pinsBeforeRetry,
            'live watermark': watermarkBeforeRetry,
          },
        );
      },
    );

    test('the current favourite preserves the live anchor watermark', () async {
      final favourite = await saveThenMove();
      final watermark = (await anchors.readWatermark(viewer)).value;

      await restoreFavourite(favourite.id, 'op1');

      expect((await anchors.readWatermark(viewer)).value, watermark);
      expect(await pinned(), livePositions);
    });

    test('a history snapshot becomes the favourite and records undo', () async {
      final history = await saveHistory('original-layout');
      await pin(personA, -3.25, 4.5);
      await saveFavourite('new-favourite');

      await restoreFavourite(history.id, 'op1');

      expect(positionsOf(await currentFavourite()), savedPositions);
      expect(await pinned(), livePositions);
      final undo = (await snapshots.list(viewer))
          .where(
            (s) =>
                s.kind == ConstellationLayoutSnapshotKind.history &&
                s.reason == ConstellationLayoutSnapshotReason.restore,
          )
          .single;
      expect(positionsOf(undo), livePositions);
    });

    test(
      'an empty snapshot id clears the favourite and keeps live pins',
      () async {
        await saveThenMove();

        await restoreFavourite('', 'op1');

        final listed = await snapshots.list(viewer);
        expect(
          listed.where((snapshot) => snapshot.kind == favouriteKind),
          isEmpty,
        );
        expect(await pinned(), livePositions);
      },
    );

    test(
      'clearing the favourite keeps its layout as a history entry',
      () async {
        final favourite = await saveThenMove();

        await restoreFavourite('', 'op1');

        final demoted = (await snapshots.list(
          viewer,
        )).singleWhere((snapshot) => snapshot.id == favourite.id);
        expect(demoted.kind, isNot(favouriteKind));
        expect(positionsOf(demoted), savedPositions);
      },
    );

    test("another viewer's favourite id is not found", () async {
      final favourite = await saveThenMove();
      final foreign = await snapshots.save(
        viewerId: otherViewer,
        kind: favouriteKind,
        reason: ConstellationLayoutSnapshotReason.manual,
        clientOpId: 'foreign-favourite',
      );

      await expectLater(
        restoreFavourite(foreign.id, 'op1'),
        throwsA(
          isA<PeopleTagsException>().having(
            (e) => e.peopleTagsCode,
            'peopleTagsCode',
            PeopleTagsExceptionCode.snapshotNotFound,
          ),
        ),
      );
      expect((await currentFavourite()).id, favourite.id);
      expect(await pinned(), livePositions);
    });

    test(
      'GraphQL accepts the current favourite and keeps both layouts',
      () async {
        final favourite = await saveThenMove();
        final useCase = ConstellationLayoutSnapshotCase(
          snapshots,
          env: target.databaseEnv,
          logger: Logger('ConstellationLayoutFavouriteRestoreTest'),
        );
        final graphQL = GraphQL(
          graphQLSchema(
            queryType: objectType(
              'Query',
              fields: QueryConstellationLayoutSnapshots(
                constellationLayoutSnapshotCase: useCase,
              ).all,
            ),
            mutationType: objectType(
              'Mutation',
              fields: MutationConstellationLayoutSnapshot(
                constellationLayoutSnapshotCase: useCase,
              ).all,
            ),
          ),
        );

        final data = await graphQL.parseAndExecute(
          r'''
mutation($snapshotId: String!) {
  constellationLayoutFavouriteRestore(snapshotId: $snapshotId, clientOpId: "op1")
}
''',
          variableValues: {'snapshotId': favourite.id},
          globalVariables: {
            kGlobalInputQueryJwt: const JwtEntity(sub: viewer),
          },
        );

        expect(data, {'constellationLayoutFavouriteRestore': true});
        final saved = await currentFavourite();
        expect(saved.id, favourite.id);
        expect(positionsOf(saved), savedPositions);
        expect(await pinned(), livePositions);
      },
    );
  });

  group('restoring', () {
    test(
      'present targets equal the snapshot; newer people are unpinned',
      () async {
        final saved = await saveHistory('save-1');
        await pin(personA, 9, 9);
        await pin(personNew, 7, 7);

        await restore(saved.id, 'restore-1');

        expect(await pinned(), {personA: (1.0, 1.0), personB: (2.0, 2.0)});
      },
    );

    test('a person who no longer exists keeps the stored position', () async {
      await pin(personGone, 4, 4);
      final saved = await saveHistory('save-1');
      await pin(personGone, 6, 6);
      await pin(personA, 9, 9);
      await db.customStatement(
        "DELETE FROM public.\"user\" WHERE id = '$personGone'",
      );

      await restore(saved.id, 'restore-1');

      // Present targets follow the snapshot; the absent person's stored
      // position is neither dropped nor overwritten from the snapshot, so it
      // is still there when they return.
      expect((await pinned())[personA], (1.0, 1.0));
      Future<int> rowsAt(int x) async =>
          (await db
                  .customSelect(
                    'SELECT count(*)::int AS c FROM public.constellation_anchor '
                    "WHERE viewer_id = '$viewer' AND x_units = $x AND y_units = $x",
                  )
                  .getSingle())
              .read<int>('c');
      expect(await rowsAt(6), 1);
      expect(await rowsAt(4), 0);
    });

    test(
      'writes a restore snapshot of the pre-restore layout and one hint',
      () async {
        final saved = await saveHistory('save-1');
        await pin(personA, 9, 9);
        await settle();
        hints.clear();

        await restore(saved.id, 'restore-1');
        await settle();

        final restoreSnapshots = (await snapshots.list(viewer)).where(
          (s) => s.reason == ConstellationLayoutSnapshotReason.restore,
        );
        expect(restoreSnapshots, hasLength(1));
        expect(restoreSnapshots.single.anchorCount, 2);
        expect(await payload(restoreSnapshots.single.id), {
          personA: (9.0, 9.0),
          personB: (2.0, 2.0),
        });
        expect(hints.where((h) => h['id'] == viewer), hasLength(1));
      },
    );

    test('a failing snapshot insert leaves the anchors untouched', () async {
      final saved = await saveHistory('save-1');
      await pin(personA, 9, 9);
      await failSnapshotInserts();

      await expectLater(restore(saved.id, 'restore-1'), throwsA(anything));

      expect(await pinned(), {personA: (9.0, 9.0), personB: (2.0, 2.0)});
    });

    test('a retry with the same operation id restores once', () async {
      final saved = await saveHistory('save-1');
      await pin(personA, 9, 9);
      await restore(saved.id, 'restore-1');
      final count = await snapshotCount(1);
      await pin(personA, 8, 8);

      await restore(saved.id, 'restore-1');

      expect(await snapshotCount(1), count);
      expect((await pinned())[personA], (8.0, 8.0));
    });

    test("another viewer's snapshot id is not found", () async {
      final saved = await saveHistory('save-1');

      await expectLater(
        restore(saved.id, 'restore-x', as: otherViewer),
        throwsA(
          isA<PeopleTagsException>().having(
            (e) => e.peopleTagsCode,
            'peopleTagsCode',
            PeopleTagsExceptionCode.snapshotNotFound,
          ),
        ),
      );
      expect(await pinned(otherViewer), isEmpty);
    });
  });

  group('reset with history', () {
    test(
      'writes exactly one reset snapshot of the layout it cleared',
      () async {
        await anchors.resetAll(
          viewerId: viewer,
          clientOpId: 'reset-1',
          saveHistory: true,
        );

        final listed = await snapshots.list(viewer);
        expect(listed, hasLength(1));
        expect(listed.single.reason, ConstellationLayoutSnapshotReason.reset);
        expect(listed.single.anchorCount, 2);
        expect(await payload(listed.single.id), {
          personA: (1.0, 1.0),
          personB: (2.0, 2.0),
        });
        expect(await pinned(), isEmpty);
      },
    );

    test('a retry does not write a second snapshot', () async {
      for (var i = 0; i < 2; i++) {
        await anchors.resetAll(
          viewerId: viewer,
          clientOpId: 'reset-1',
          saveHistory: true,
        );
      }

      expect(await snapshots.list(viewer), hasLength(1));
    });

    test('a failing snapshot insert leaves the anchors untouched', () async {
      await failSnapshotInserts();

      await expectLater(
        anchors.resetAll(
          viewerId: viewer,
          clientOpId: 'reset-1',
          saveHistory: true,
        ),
        throwsA(anything),
      );

      expect(await pinned(), {personA: (1.0, 1.0), personB: (2.0, 2.0)});
    });
  });
}
