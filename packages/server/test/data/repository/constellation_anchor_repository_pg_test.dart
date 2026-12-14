@Tags(['pg', 'mr', 'multi-connection'])
library;

import 'dart:async';
import 'dart:convert';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/data/database/migration/_migrations.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide ConstellationAnchor, isNotNull, isNull;
import 'package:tentura_server/data/repository/constellation_anchor_repository.dart';
import 'package:tentura_server/data/database/postgres_serialization_retry.dart';
import 'package:tentura_server/domain/port/constellation_anchor_repository_port.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../database/constellation_anchor_pg_retry_probe.dart';

import '../../support/constellation_anchor_batch_fixture.dart';
import '../../support/constellation_anchor_tombstone_fixture.dart';
import '../../support/disposable_pg_target.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_CONSTELLATION_ANCHOR_REPO_TEST_DB',
    defaultNamePrefix: 'tentura_test_carepo',
  );
  final skipReason = await pgSkipReason(target);

  group('constellation anchor repository concurrency', () {
    late Connection writer;
    late Connection listener;
    late StreamSubscription<String> notificationSubscription;
    final notifications = <Map<String, dynamic>>[];
    ({bool Function(Map<String, dynamic>) matches, Completer<void> received})?
    pendingNotification;
    var barrierSequence = 0;

    late TenturaDb db1;
    late TenturaDb db2;
    late ConstellationAnchorRepository repo1;
    late ConstellationAnchorRepository repo2;

    const viewer = 'Ucarepoview01';
    const person = 'Ucarepopeer01';
    const beacon = 'Bcarepobeac01';

    ConstellationAnchorPosition pos(double x, double y) =>
        ConstellationAnchorPosition(
          xUnits: x,
          yUnits: y,
          coordinateSpaceVersion: kConstellationCoordinateSpaceVersionV1,
        );

    Iterable<Map<String, dynamic>> anchorNotificationsAfter(BigInt revision) =>
        notifications.where(
          (m) =>
              m['entity'] == 'constellation_anchor' &&
              BigInt.parse(m['revision'] as String) > revision,
        );

    Future<void> waitForNotification(
      bool Function(Map<String, dynamic>) matches, {
      required String description,
    }) async {
      // LISTEN is already active. The event may have arrived before the
      // repository call or watermark read returned.
      if (notifications.any(matches)) return;
      final received = Completer<void>();
      pendingNotification = (matches: matches, received: received);
      try {
        await received.future.timeout(
          const Duration(seconds: 10),
          onTimeout: () =>
              fail('Did not receive $description within 10 seconds'),
        );
      } finally {
        pendingNotification = null;
      }
    }

    Future<void> notify(Map<String, Object> message) async {
      await writer.execute(
        Sql.named("SELECT pg_notify('entity_changes', @payload)"),
        parameters: {'payload': jsonEncode(message)},
      );
    }

    Map<String, Object> staleAnchorNotification(BigInt revision) => {
      'event': 'update',
      'entity': 'constellation_anchor',
      'id': viewer,
      'user_ids': [viewer],
      'revision': revision.toString(),
    };

    Future<void> deliverStaleAnchorNotification(BigInt revision) async {
      final expectedRevision = revision.toString();
      await notify(staleAnchorNotification(revision));
      await waitForNotification(
        (m) =>
            m['entity'] == 'constellation_anchor' &&
            m['id'] == viewer &&
            m['revision'] == expectedRevision,
        description: 'stale anchor notification for revision $expectedRevision',
      );
    }

    Future<void> flushNotifications() async {
      // Postgres delivers NOTIFY in commit order. A marker committed after the
      // mutation closes the observation window, even if a duplicate is still
      // in transit (or if no mutation notification is expected at all).
      final marker = 'anchor-retry-${barrierSequence++}';
      await notify({'entity': 'barrier', 'id': marker});
      await waitForNotification(
        (m) => m['entity'] == 'barrier' && m['id'] == marker,
        description: 'notification barrier $marker',
      );
    }

    Future<void> expectSingleAnchorUpdate(BigInt before, BigInt after) async {
      final expectedRevision = after.toString();
      await waitForNotification(
        (m) =>
            m['entity'] == 'constellation_anchor' &&
            m['revision'] == expectedRevision,
        description:
            'constellation_anchor notification for revision '
            '$expectedRevision',
      );
      await flushNotifications();
      expect(anchorNotificationsAfter(before), [
        allOf(
          containsPair('event', 'update'),
          containsPair('id', viewer),
          containsPair('revision', expectedRevision),
        ),
      ]);
    }

    setUpAll(() async {
      await target.recreate();
      writer = await Connection.open(
        target.databaseEnv.pgEndpoint,
        settings: target.databaseEnv.pgEndpointSettings,
      );
      final proof = await writer.execute('SELECT current_database()');
      expect(proof.single.single, target.databaseName);

      await writer.execute('SET check_function_bodies = false');
      await writer.execute('CREATE EXTENSION IF NOT EXISTS pgmer2');
      await migrateDbSchema(writer);

      await writer.execute('''
INSERT INTO public."user" (id, display_name, public_key, created_at, updated_at)
VALUES ('$viewer', '$viewer', 'pk', '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z'),
       ('$person', '$person', 'pk2', '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z')
ON CONFLICT DO NOTHING
''');
      await writer.execute('''
INSERT INTO public.beacon (
  id, user_id, title, description, status, is_discoverable,
  published_at, created_at, updated_at
) VALUES (
  '$beacon', '$person', 't', 'd', 0, true,
  '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z'
)
ON CONFLICT DO NOTHING
''');
      await writer.execute('''
INSERT INTO public.vote_user (subject, object, amount, created_at, updated_at)
VALUES ('$viewer', '$person', 1, '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z'),
       ('$person', '$viewer', 1, '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z')
ON CONFLICT (subject, object) DO UPDATE SET amount = EXCLUDED.amount
''');

      listener = await Connection.open(
        target.databaseEnv.pgEndpoint,
        settings: target.databaseEnv.pgEndpointSettings,
      );
      await listener.execute('LISTEN entity_changes');
      notificationSubscription = listener.channels['entity_changes'].listen((
        payload,
      ) {
        final notification = jsonDecode(payload) as Map<String, dynamic>;
        notifications.add(notification);
        final pending = pendingNotification;
        if (pending != null &&
            !pending.received.isCompleted &&
            pending.matches(notification)) {
          pending.received.complete();
        }
      });
      db1 = TenturaDb(target.databaseEnv);
      db2 = TenturaDb(target.databaseEnv);
      repo1 = constellationAnchorRepositoryFor(db1);
      repo2 = constellationAnchorRepositoryFor(db2);
    });

    setUp(() async {
      await writer.execute('''
TRUNCATE public.constellation_anchor, public.constellation_anchor_cursor CASCADE
''');
      await writer.execute('''
INSERT INTO public.beacon (
  id, user_id, title, description, status, is_discoverable,
  published_at, created_at, updated_at
) VALUES (
  '$beacon', '$person', 't', 'd', 0, true,
  '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z'
)
ON CONFLICT (id) DO NOTHING
''');
      notifications.clear();
      await uninstallConstellationAnchorDeadlockProbe(writer);
    });

    tearDownAll(() async {
      await notificationSubscription.cancel();
      await listener.close();
      await db1.close();
      await db2.close();
      await writer.close();
      await target.drop();
    });

    test(
      'pinning a Request and unpinning its author retains a tombstone and advances the cursor once',
      () async {
        await repo1.applyAnchorUpsert(
          viewerId: viewer,
          context: kConstellationContext,
          target: ConstellationAnchorTarget.person(person),
          position: pos(1, 2),
        );
        final before = await repo1.readWatermark(viewer);
        final requestPosition = pos(9.5, 18.75);
        final result = await repo1.applyBatch(
          viewerId: viewer,
          ops: [
            AnchorApplyOp(
              clientOpId: 'pin-request',
              kind: AnchorOpKind.upsert,
              target: ConstellationAnchorTarget.beacon(beacon),
              position: requestPosition,
            ),
            AnchorApplyOp(
              clientOpId: 'unpin-author',
              kind: AnchorOpKind.delete,
              target: ConstellationAnchorTarget.person(person),
            ),
          ],
        );
        expect(result.results.map((op) => (op.clientOpId, op.status)), [
          ('pin-request', AnchorOpStatus.ok),
          ('unpin-author', AnchorOpStatus.ok),
        ]);
        final rows = await readStoredConstellationAnchors(
          writer,
          viewerId: viewer,
        );
        final request = rows.singleWhere((row) => row['beacon_id'] == beacon);
        expect(request['x_units'], requestPosition.xUnits);
        expect(request['y_units'], requestPosition.yUnits);
        expect(
          request['coordinate_space_version'],
          requestPosition.coordinateSpaceVersion,
        );
        expect(request['tombstone_at'], isNull);
        final after = await repo1.readWatermark(viewer);
        expect(result.beforeRevision, before);
        expect(result.afterRevision, after);
        expect(
          {
            'author pin': rows
                .where((row) => row['target_kind'] == 'PERSON')
                .toList(),
            'revision advance': after.value - before.value,
          },
          {
            'author pin': [
              allOf(
                containsPair('target_id', person),
                containsPair('person_id', isNull),
                containsPair('tombstone_at', isNotNull),
              ),
            ],
            'revision advance': BigInt.one,
          },
        );
      },
    );

    test(
      'same-target concurrent upserts settle with last-write-wins ordering',
      () async {
        final results = await Future.wait([
          repo1.applyAnchorUpsert(
            viewerId: viewer,
            context: kConstellationContext,
            target: ConstellationAnchorTarget.person(person),
            position: pos(1, 1),
          ),
          repo2.applyAnchorUpsert(
            viewerId: viewer,
            context: kConstellationContext,
            target: ConstellationAnchorTarget.person(person),
            position: pos(2, 2),
          ),
        ]);
        final row = await writer.execute('''
SELECT x_units::float8, y_units::float8, revision
FROM public.constellation_anchor
WHERE viewer_id = '$viewer' AND person_id = '$person'
''');
        expect(row.length, 1);
        final revRaw = row.single[2];
        final rev = revRaw is BigInt ? revRaw : BigInt.from(revRaw as int);
        expect(rev, greaterThan(BigInt.zero));
        final maxResultRev = results
            .map((r) => r.anchor.revision.value)
            .reduce((a, b) => a > b ? a : b);
        expect(maxResultRev, rev);
      },
    );

    test(
      'delete-vs-move on different targets serializes under one cursor',
      () async {
        await repo1.applyAnchorUpsert(
          viewerId: viewer,
          context: kConstellationContext,
          target: ConstellationAnchorTarget.person(person),
          position: pos(1, 1),
        );
        await repo1.applyAnchorUpsert(
          viewerId: viewer,
          context: kConstellationContext,
          target: ConstellationAnchorTarget.beacon(beacon),
          position: pos(3, 3),
        );

        await Future.wait([
          repo1.applyAnchorDelete(
            viewerId: viewer,
            target: ConstellationAnchorTarget.person(person),
          ),
          repo2.applyAnchorUpsert(
            viewerId: viewer,
            context: kConstellationContext,
            target: ConstellationAnchorTarget.beacon(beacon),
            position: pos(4, 4),
          ),
        ]);

        final personRows = await writer.execute('''
SELECT count(*)::int FROM public.constellation_anchor
WHERE viewer_id = '$viewer' AND person_id IS NOT NULL
''');
        expect(personRows.single.single, 0);
        final beaconRow = await writer.execute('''
SELECT x_units::float8 FROM public.constellation_anchor
WHERE viewer_id = '$viewer' AND beacon_id = '$beacon'
''');
        expect(beaconRow.single.single, 4.0);
      },
    );

    test(
      'target deletion retains the Request pin while a concurrent person placement completes',
      () async {
        await repo1.applyAnchorUpsert(
          viewerId: viewer,
          context: kConstellationContext,
          target: ConstellationAnchorTarget.beacon(beacon),
          position: pos(1, 1),
        );
        await repo1.applyAnchorUpsert(
          viewerId: viewer,
          context: kConstellationContext,
          target: ConstellationAnchorTarget.person(person),
          position: pos(1, 1),
        );

        final before = await readStoredConstellationAnchors(
          writer,
          viewerId: viewer,
        );
        final requestBefore = before.singleWhere(
          (row) => row['beacon_id'] == beacon,
        );
        final revisionBefore = await repo1.readWatermark(viewer);
        await Future.wait([
          writer.execute("DELETE FROM public.beacon WHERE id = '$beacon'"),
          repo2.applyAnchorUpsert(
            viewerId: viewer,
            context: kConstellationContext,
            target: ConstellationAnchorTarget.person(person),
            position: pos(2, 2),
          ),
        ]);

        final anchors = await writer.execute('''
SELECT count(*)::int FROM public.constellation_anchor WHERE viewer_id = '$viewer'
''');
        expect(anchors.single.single, 2);
        final retained = await readStoredConstellationAnchors(
          writer,
          viewerId: viewer,
        );
        expectRetainedPinTombstone(
          retained.singleWhere((row) => row['id'] == requestBefore['id']),
          requestBefore,
          ConstellationAnchorTarget.beacon(beacon),
        );
        expect(
          (await repo1.readWatermark(viewer)).value,
          revisionBefore.value + BigInt.two,
        );
        final personRow = await writer.execute('''
SELECT x_units::float8 FROM public.constellation_anchor
WHERE viewer_id = '$viewer' AND person_id = '$person'
''');
        expect(personRow.single.single, 2.0);
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );

    test(
      'target deletion retains the person pin while a concurrent Request placement completes',
      () async {
        const extraPerson = 'Ucarepopeer02';
        await writer.execute('''
INSERT INTO public."user" (id, display_name, public_key, created_at, updated_at)
VALUES ('$extraPerson', '$extraPerson', 'pk3', '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z')
ON CONFLICT DO NOTHING
''');
        await writer.execute('''
INSERT INTO public.vote_user (subject, object, amount, created_at, updated_at)
VALUES ('$viewer', '$extraPerson', 1, '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z'),
       ('$extraPerson', '$viewer', 1, '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z')
ON CONFLICT (subject, object) DO UPDATE SET amount = EXCLUDED.amount
''');
        await repo1.applyAnchorUpsert(
          viewerId: viewer,
          context: kConstellationContext,
          target: ConstellationAnchorTarget.person(person),
          position: pos(1, 1),
        );
        await repo1.applyAnchorUpsert(
          viewerId: viewer,
          context: kConstellationContext,
          target: ConstellationAnchorTarget.beacon(beacon),
          position: pos(1, 1),
        );
        await repo1.applyAnchorUpsert(
          viewerId: viewer,
          context: kConstellationContext,
          target: ConstellationAnchorTarget.person(extraPerson),
          position: pos(0, 0),
        );

        final before = await readStoredConstellationAnchors(
          writer,
          viewerId: viewer,
        );
        final personBefore = before.singleWhere(
          (row) => row['person_id'] == extraPerson,
        );
        final revisionBefore = await repo1.readWatermark(viewer);
        await Future.wait([
          writer.execute(
            "DELETE FROM public.\"user\" WHERE id = '$extraPerson'",
          ),
          repo2.applyAnchorUpsert(
            viewerId: viewer,
            context: kConstellationContext,
            target: ConstellationAnchorTarget.beacon(beacon),
            position: pos(5, 5),
          ),
        ]);

        final beaconRow = await writer.execute('''
SELECT x_units::float8 FROM public.constellation_anchor
WHERE viewer_id = '$viewer' AND beacon_id = '$beacon'
''');
        expect(beaconRow.single.single, 5.0);
        final extraRows = await writer.execute('''
SELECT count(*)::int FROM public.constellation_anchor
WHERE viewer_id = '$viewer' AND person_id = '$extraPerson'
''');
        // The live FK is cleared while the original placement remains stored.
        expect(extraRows.single.single, 0);
        final retained = await readStoredConstellationAnchors(
          writer,
          viewerId: viewer,
        );
        expect(retained, hasLength(3));
        expectRetainedPinTombstone(
          retained.singleWhere((row) => row['id'] == personBefore['id']),
          personBefore,
          ConstellationAnchorTarget.person(extraPerson),
        );
        expect(
          (await repo1.readWatermark(viewer)).value,
          revisionBefore.value + BigInt.two,
        );
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );

    test(
      'repository upsert retries once after SQLSTATE 40P01 post-mutation rollback',
      () async {
        await repo1.applyAnchorUpsert(
          viewerId: viewer,
          context: kConstellationContext,
          target: ConstellationAnchorTarget.person(person),
          position: pos(1, 1),
        );
        final revBefore = await repo1.readWatermark(viewer);
        notifications.clear();
        await deliverStaleAnchorNotification(revBefore.value);
        await installConstellationAnchorDeadlockProbe(
          writer,
          mode: ConstellationAnchorDeadlockProbeMode.failFirstMutation,
        );
        await resetConstellationAnchorDeadlockProbe(writer);

        final result = await repo2.applyAnchorUpsert(
          viewerId: viewer,
          context: kConstellationContext,
          target: ConstellationAnchorTarget.person(person),
          position: pos(7, 7),
        );

        expect(result.anchor.position.xUnits, 7.0);
        expect(
          await readConstellationAnchorDeadlockProbeMutationSeq(writer),
          2,
        );
        final revAfter = await repo1.readWatermark(viewer);
        expect(revAfter.value, revBefore.value + BigInt.one);
        await expectSingleAnchorUpdate(revBefore.value, revAfter.value);
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );

    test(
      'repository upsert retry exhaustion surfaces 40P01 with no partial commit',
      () async {
        await repo1.applyAnchorUpsert(
          viewerId: viewer,
          context: kConstellationContext,
          target: ConstellationAnchorTarget.person(person),
          position: pos(1, 1),
        );
        final revBefore = await repo1.readWatermark(viewer);
        notifications.clear();
        await deliverStaleAnchorNotification(revBefore.value);
        await installConstellationAnchorDeadlockProbe(
          writer,
          mode: ConstellationAnchorDeadlockProbeMode.failAlways,
        );
        await resetConstellationAnchorDeadlockProbe(writer);

        await expectLater(
          repo2.applyAnchorUpsert(
            viewerId: viewer,
            context: kConstellationContext,
            target: ConstellationAnchorTarget.person(person),
            position: pos(8, 8),
          ),
          throwsA(
            predicate<Object>(
              // The batch path retries up to its attempt/deadline budget, then
              // surfaces either the last 40P01 or the deadline wrapper of it.
              (e) => isServerExceptionSqlState(
                e is PostgresRetryDeadlineExceededException
                    ? e.cause as Object
                    : e,
                '40P01',
              ),
            ),
          ),
        );

        expect(
          await readConstellationAnchorDeadlockProbeMutationSeq(writer),
          greaterThanOrEqualTo(2),
        );
        final row = await writer.execute('''
SELECT x_units::float8, revision::bigint
FROM public.constellation_anchor
WHERE viewer_id = '$viewer' AND person_id = '$person'
''');
        expect(row.single[0], 1.0);
        final rowRevision = row.single[1];
        final rowRev = rowRevision is BigInt
            ? rowRevision
            : BigInt.from(rowRevision as int);
        expect(rowRev, revBefore.value);
        final revAfter = await repo1.readWatermark(viewer);
        expect(revAfter.value, revBefore.value);
        await flushNotifications();
        expect(anchorNotificationsAfter(revBefore.value), isEmpty);
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );

    void testDeleteRetry(
      String description, {
      bool withStaleNotification = false,
    }) {
      test(
        description,
        () async {
          await repo1.applyAnchorUpsert(
            viewerId: viewer,
            context: kConstellationContext,
            target: ConstellationAnchorTarget.beacon(beacon),
            position: pos(1, 1),
          );
          final revBefore = await repo1.readWatermark(viewer);
          await installConstellationAnchorDeadlockProbe(
            writer,
            mode: ConstellationAnchorDeadlockProbeMode.failFirstMutation,
          );
          await resetConstellationAnchorDeadlockProbe(writer);

          final stale = withStaleNotification
              ? staleAnchorNotification(revBefore.value)
              : null;
          notifications.clear();
          if (stale != null) notificationSubscription.pause();
          try {
            if (stale != null) await notify(stale);
            final deletion = repo2.applyAnchorDelete(
              viewerId: viewer,
              target: ConstellationAnchorTarget.beacon(beacon),
            );
            // Make delivery late even when the writer's pg_notify is fast:
            // don't let the recorder see it until the delete is in flight.
            if (stale != null) notificationSubscription.resume();
            await deletion;
          } finally {
            if (notificationSubscription.isPaused) {
              notificationSubscription.resume();
            }
          }

          expect(
            await readConstellationAnchorDeadlockProbeMutationSeq(writer),
            2,
          );
          final revAfter = await repo1.readWatermark(viewer);
          expect(revAfter.value, revBefore.value + BigInt.one);
          final anchorRows = await writer.execute('''
SELECT count(*)::int FROM public.constellation_anchor
WHERE viewer_id = '$viewer' AND beacon_id = '$beacon'
''');
          expect(anchorRows.single.single, 0);
          await expectSingleAnchorUpdate(revBefore.value, revAfter.value);
          if (stale != null) expect(notifications, contains(equals(stale)));
        },
        timeout: const Timeout(Duration(seconds: 30)),
      );
    }

    testDeleteRetry(
      'repository deleteAnchor retries once after SQLSTATE 40P01 on row delete',
    );
    testDeleteRetry(
      'deleteAnchor retry ignores a late stale anchor notification',
      withStaleNotification: true,
    );
  }, skip: skipReason);
}
