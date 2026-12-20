@Tags(['pg'])
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/consts/beacon_hierarchy_consts.dart';
import 'package:tentura_server/consts/coordination_item_consts.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/beacon_room_repository.dart';
import 'package:tentura_server/data/repository/coordination_item_repository.dart';
import 'package:tentura_server/domain/entity/beacon_thread_record.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_BEACON_THREADS_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_bthreads',
  );
  final reachable = await canReachPostgresAdmin(target);
  final skipReason = reachable
      ? false
      : 'Postgres admin database not reachable for beacon threads PG test';

  group('CoordinationItemRepository.listThreads — disposable Postgres', () {
    DisposablePgWriterSession? session;
    late Connection writer;
    late TenturaDb db;
    late CoordinationItemRepository items;
    late BeaconRoomRepository room;
    var pgSetupComplete = false;

    const beaconId = 'Bthpg00000001';
    const memberId = 'Uthpgmember01';
    const targetId = 'Uthpgtarget01';
    const otherId = 'Uthpgother001';

    setUpAll(() async {
      if (skipReason != false) {
        return;
      }
      session = await setUpDisposablePgWriter(target: target);
      writer = session!.writer;
      // This file fixtures retired/semantic thread-item-scoped rows directly
      // via raw SQL to prove dormant `listThreads` mechanics across all
      // historical kinds (0-9) — the m0156 general-only guard trigger
      // (Task 07) now rejects non-General beacon_room_message writes on
      // this connection unless the internal dormant-fixture GUC is set.
      // Reads under test go through the separate `db` (Drift) connection.
      await writer.execute(
        "SET tentura.discussion_internal_fixture = 'allow_non_general'",
      );
      db = openDisposablePgDatabase(target);
      items = CoordinationItemRepository(db);
      room = BeaconRoomRepository(db);
      pgSetupComplete = true;
    });

    tearDown(() async {
      if (skipReason != false) {
        return;
      }
      await writer.execute(
        "DELETE FROM public.beacon_room_message_attachment WHERE message_id LIKE 'Rthpg%'",
      );
      await writer.execute(
        "DELETE FROM public.beacon_room_message WHERE id LIKE 'Rthpg%' OR beacon_id = '$beaconId'",
      );
      await writer.execute(
        "DELETE FROM public.beacon_room_seen WHERE beacon_id = '$beaconId'",
      );
      await writer.execute(
        "DELETE FROM public.beacon_fact_card WHERE beacon_id = '$beaconId'",
      );
      await writer.execute(
        "DELETE FROM public.polling_variant WHERE polling_id LIKE 'Pthpg%'",
      );
      await writer.execute(
        "DELETE FROM public.polling WHERE id LIKE 'Pthpg%'",
      );
      await writer.execute(
        "DELETE FROM public.coordination_item WHERE beacon_id = '$beaconId'",
      );
      await writer.execute(
        "DELETE FROM public.beacon_participant WHERE beacon_id = '$beaconId'",
      );
      await writer.execute(
        "DELETE FROM public.beacon WHERE id = '$beaconId'",
      );
      await writer.execute(
        "DELETE FROM public.\"user\" WHERE id LIKE 'Uthpg%'",
      );
    });

    tearDownAll(() async {
      if (skipReason != false || !pgSetupComplete || session == null) {
        return;
      }
      await tearDownDisposablePgWriter(session: session!, drift: db);
    });

    Future<void> seedBaseUsersAndBeacon() async {
      for (final entry in <(String, int)>[
        (memberId, 1),
        (targetId, 2),
        (otherId, 3),
      ]) {
        await writer.execute(
          Sql.named(r'''
INSERT INTO public."user" (id, display_name, public_key, created_at, updated_at)
VALUES (@id, @id, @publicKey, '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z')
ON CONFLICT (id) DO NOTHING
'''),
          parameters: {
            'id': entry.$1,
            'publicKey': pgTestPublicKey('thpg', entry.$2),
          },
        );
      }
      await writer.execute(
        '''
INSERT INTO public.beacon (id, user_id, title, description, created_at, updated_at)
VALUES ('$beaconId', '$memberId', 'Threads PG', '', '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z')
ON CONFLICT (id) DO NOTHING
''',
      );
      await writer.execute(
        '''
INSERT INTO public.beacon_participant (
  id, beacon_id, user_id, role, status, room_access, created_at, updated_at
) VALUES ('Pthpgmember01', '$beaconId', '$memberId', 0, 0, 3, '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z')
ON CONFLICT DO NOTHING
''',
      );
    }

    Future<void> insertItem({
      required String id,
      required int kind,
      required String creatorId,
      bool published = true,
      int? status,
      String? targetPersonId,
      String title = 'Item',
    }) async {
      await writer.execute(
        Sql.named(r'''
INSERT INTO public.coordination_item (
  id, beacon_id, kind, status, title, body, creator_id, target_person_id,
  published, created_at, updated_at, published_at, source, ordering
) VALUES (
  @id, @beaconId, @kind, @status, @title, '', @creatorId, @targetPersonId,
  @published, '2026-01-02T00:00:00Z', '2026-01-02T00:00:00Z',
  CASE WHEN @published THEN '2026-01-02T00:00:00Z'::timestamptz ELSE NULL END,
  0, 0
)
ON CONFLICT (id) DO UPDATE SET
  published = EXCLUDED.published,
  status = EXCLUDED.status,
  target_person_id = EXCLUDED.target_person_id
'''),
        parameters: {
          'id': id,
          'beaconId': beaconId,
          'kind': kind,
          'status': status ?? CoordinationItemStatus.open.smallintValue,
          'title': title,
          'creatorId': creatorId,
          'targetPersonId': targetPersonId,
          'published': published,
        },
      );
    }

    Future<void> insertMessage({
      required String id,
      required String authorId,
      String body = '',
      String? threadItemId,
      int? semanticMarker,
      String? linkedItemId,
      int? linkedEventKind,
      String? linkedPollingId,
      String? linkedFactCardId,
      Map<String, Object?>? systemPayload,
      DateTime? createdAt,
      String? quotedFactCardId,
      int? quotedFactRevisionSeq,
    }) async {
      final at = (createdAt ?? DateTime.utc(2026, 1, 3)).toIso8601String();
      await writer.execute(
        Sql.named(r'''
INSERT INTO public.beacon_room_message (
  id, beacon_id, author_id, body, thread_item_id, semantic_marker,
  linked_item_id, linked_event_kind, linked_polling_id, linked_fact_card_id,
  system_payload, created_at, quoted_fact_card_id, quoted_fact_revision_seq
) VALUES (
  @id, @beaconId, @authorId, @body, @threadItemId, @semanticMarker,
  @linkedItemId, @linkedEventKind, @linkedPollingId, @linkedFactCardId,
  CAST(@systemPayload AS jsonb), @createdAt::timestamptz,
  @quotedFactCardId, @quotedFactRevisionSeq
)
ON CONFLICT (id) DO UPDATE SET
  body = EXCLUDED.body,
  semantic_marker = EXCLUDED.semantic_marker,
  linked_item_id = EXCLUDED.linked_item_id,
  linked_event_kind = EXCLUDED.linked_event_kind,
  linked_polling_id = EXCLUDED.linked_polling_id,
  linked_fact_card_id = EXCLUDED.linked_fact_card_id,
  system_payload = EXCLUDED.system_payload,
  created_at = EXCLUDED.created_at,
  quoted_fact_card_id = EXCLUDED.quoted_fact_card_id,
  quoted_fact_revision_seq = EXCLUDED.quoted_fact_revision_seq
'''),
        parameters: {
          'id': id,
          'beaconId': beaconId,
          'authorId': authorId,
          'body': body,
          'threadItemId': threadItemId,
          'semanticMarker': semanticMarker,
          'linkedItemId': linkedItemId,
          'linkedEventKind': linkedEventKind,
          'linkedPollingId': linkedPollingId,
          'linkedFactCardId': linkedFactCardId,
          'systemPayload': systemPayload == null ? null : _json(systemPayload),
          'createdAt': at,
          'quotedFactCardId': quotedFactCardId,
          'quotedFactRevisionSeq': quotedFactRevisionSeq,
        },
      );
    }

    Future<void> insertFactCardWithRevision({
      required String factCardId,
      required String factText,
    }) async {
      await writer.execute(
        Sql.named(r'''
INSERT INTO public.beacon_fact_card (
  id, beacon_id, pinned_by, fact_text, visibility, created_at, updated_at
) VALUES (@id, @beaconId, @pinnedBy, @factText, 1,
  '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z')
ON CONFLICT (id) DO NOTHING
'''),
        parameters: {
          'id': factCardId,
          'beaconId': beaconId,
          'pinnedBy': memberId,
          'factText': factText,
        },
      );
      await writer.execute(
        Sql.named(r'''
INSERT INTO public.beacon_fact_card_revision (
  fact_card_id, seq, fact_text, actor_id, kind, created_at
) VALUES (@factCardId, 1, @factText, @actorId, 0, '2026-01-01T00:00:00Z')
ON CONFLICT (fact_card_id, seq) DO NOTHING
'''),
        parameters: {
          'factCardId': factCardId,
          'factText': factText,
          'actorId': memberId,
        },
      );
    }

    BeaconThreadRecord? rowFor(
      List<BeaconThreadRecord> rows,
      String threadId,
    ) {
      for (final row in rows) {
        if (row.threadId == threadId) {
          return row;
        }
      }
      return null;
    }

    test(
      'disposable target uses an isolated database name',
      () {
        expect(target.databaseName, startsWith('tentura_test_'));
        expect(target.databaseName, isNot('postgres'));
      },
      skip: skipReason,
    );

    test(
      'room member gets General exactly once plus eligible items',
      () async {
        await seedBaseUsersAndBeacon();
        await insertItem(
          id: 'Ithpgaskpub01',
          kind: CoordinationItemKind.ask.smallintValue,
          creatorId: memberId,
          targetPersonId: targetId,
        );

        final rows = await items.listThreads(
          beaconId: beaconId,
          viewerUserId: memberId,
          includeGeneral: true,
          itemParticipantsOnly: false,
          excerptCharacters: 140,
        );

        expect(rows.where((r) => r.threadId == 'general'), hasLength(1));
        expect(rows.any((r) => r.threadId == 'Ithpgaskpub01'), isTrue);
      },
      skip: skipReason,
    );

    test(
      'item-only participant has no General row',
      () async {
        await seedBaseUsersAndBeacon();
        await insertItem(
          id: 'Ithpgaskpub02',
          kind: CoordinationItemKind.ask.smallintValue,
          creatorId: memberId,
          targetPersonId: targetId,
        );

        final rows = await items.listThreads(
          beaconId: beaconId,
          viewerUserId: targetId,
          includeGeneral: false,
          itemParticipantsOnly: true,
          excerptCharacters: 140,
        );

        expect(rows.every((r) => r.threadId != 'general'), isTrue);
        expect(rows.single.threadId, 'Ithpgaskpub02');
      },
      skip: skipReason,
    );

    test(
      'item-only participant with no eligible items returns empty list',
      () async {
        await seedBaseUsersAndBeacon();
        await insertItem(
          id: 'Ithpgaskpub03',
          kind: CoordinationItemKind.ask.smallintValue,
          creatorId: memberId,
          targetPersonId: targetId,
        );

        final rows = await items.listThreads(
          beaconId: beaconId,
          viewerUserId: otherId,
          includeGeneral: false,
          itemParticipantsOnly: true,
          excerptCharacters: 140,
        );

        expect(rows, isEmpty);
      },
      skip: skipReason,
    );

    test(
      'published zero-message item appears',
      () async {
        await seedBaseUsersAndBeacon();
        await insertItem(
          id: 'Ithpgaskzero1',
          kind: CoordinationItemKind.ask.smallintValue,
          creatorId: memberId,
          targetPersonId: targetId,
          title: 'Zero messages',
        );

        final rows = await items.listThreads(
          beaconId: beaconId,
          viewerUserId: memberId,
          includeGeneral: true,
          itemParticipantsOnly: false,
          excerptCharacters: 140,
        );

        final itemRow = rowFor(rows, 'Ithpgaskzero1');
        expect(itemRow, isNotNull);
        expect(itemRow!.messageCount, 0);
        expect(itemRow.lastMessagePreview, isNull);
      },
      skip: skipReason,
    );

    test(
      'viewer draft appears and someone else draft is absent',
      () async {
        await seedBaseUsersAndBeacon();
        await insertItem(
          id: 'Ithpgdraftown',
          kind: CoordinationItemKind.ask.smallintValue,
          creatorId: memberId,
          published: false,
          title: 'Own draft',
        );
        await insertItem(
          id: 'Ithpgdraftoth',
          kind: CoordinationItemKind.ask.smallintValue,
          creatorId: otherId,
          published: false,
          title: 'Other draft',
        );

        final rows = await items.listThreads(
          beaconId: beaconId,
          viewerUserId: memberId,
          includeGeneral: true,
          itemParticipantsOnly: false,
          excerptCharacters: 140,
        );

        expect(rowFor(rows, 'Ithpgdraftown'), isNotNull);
        expect(rowFor(rows, 'Ithpgdraftoth'), isNull);
      },
      skip: skipReason,
    );

    test(
      'closed item still appears',
      () async {
        await seedBaseUsersAndBeacon();
        await insertItem(
          id: 'Ithpgclosed1',
          kind: CoordinationItemKind.ask.smallintValue,
          creatorId: memberId,
          targetPersonId: targetId,
          status: CoordinationItemStatus.resolved.smallintValue,
          title: 'Closed ask',
        );

        final rows = await items.listThreads(
          beaconId: beaconId,
          viewerUserId: memberId,
          includeGeneral: true,
          itemParticipantsOnly: false,
          excerptCharacters: 140,
        );

        expect(rowFor(rows, 'Ithpgclosed1'), isNotNull);
      },
      skip: skipReason,
    );

    test(
      'General unread includes plan-updated messages',
      () async {
        await seedBaseUsersAndBeacon();
        await insertMessage(
          id: 'Rthpgplan001',
          authorId: otherId,
          semanticMarker: BeaconRoomSemanticMarker.updatePlan,
          createdAt: DateTime.utc(2026, 1, 4),
        );

        final rows = await items.listThreads(
          beaconId: beaconId,
          viewerUserId: memberId,
          includeGeneral: true,
          itemParticipantsOnly: false,
          excerptCharacters: 140,
        );

        final general = rowFor(rows, 'general')!;
        expect(general.messageCount, 1);
        expect(general.unreadCount, 1);
      },
      skip: skipReason,
    );

    test(
      'viewers own General message is not unread and watermark applies',
      () async {
        await seedBaseUsersAndBeacon();
        await insertMessage(
          id: 'Rthpgown001',
          authorId: memberId,
          body: 'mine',
          createdAt: DateTime.utc(2026, 1, 4, 1),
        );
        await insertMessage(
          id: 'Rthpgother01',
          authorId: otherId,
          body: 'theirs',
          createdAt: DateTime.utc(2026, 1, 4, 2),
        );
        await writer.execute('''
INSERT INTO public.beacon_room_seen (user_id, beacon_id, thread_item_id, last_seen_at)
VALUES ('$memberId', '$beaconId', NULL, '2026-01-04T01:30:00Z')
ON CONFLICT DO NOTHING
''');

        final rows = await items.listThreads(
          beaconId: beaconId,
          viewerUserId: memberId,
          includeGeneral: true,
          itemParticipantsOnly: false,
          excerptCharacters: 140,
        );

        final general = rowFor(rows, 'general')!;
        expect(general.messageCount, 2);
        expect(general.unreadCount, 1);
        expect(general.lastSeenAt, DateTime.utc(2026, 1, 4, 1, 30));
      },
      skip: skipReason,
    );

    test(
      'General lastSeenAt and lastMessageAt keep the microseconds of the '
      'message the reader read through',
      () async {
        await seedBaseUsersAndBeacon();
        // Postgres keeps microseconds; so does the read cursor the reader's
        // client holds after marking this message seen.
        final readThrough = DateTime.utc(2026, 1, 4, 1, 0, 0, 339, 855);
        await insertMessage(
          id: 'Rthpgmicro01',
          authorId: otherId,
          body: 'theirs',
          createdAt: readThrough,
        );
        final persisted = await room.markBeaconRoomSeen(
          userId: memberId,
          beaconId: beaconId,
          threadItemId: null,
          at: readThrough,
        );
        expect(persisted, readThrough);

        final rows = await items.listThreads(
          beaconId: beaconId,
          viewerUserId: memberId,
          includeGeneral: true,
          itemParticipantsOnly: false,
          excerptCharacters: 140,
        );

        final general = rowFor(rows, 'general')!;
        expect(general.unreadCount, 0);
        expect(general.lastSeenAt, readThrough);
        expect(general.lastMessageAt, readThrough);
      },
      skip: skipReason,
    );

    test(
      'row-level lastSeenAt is returned for General and semantic rows',
      () async {
        await seedBaseUsersAndBeacon();
        await insertItem(
          id: 'Ithpgseenitem',
          kind: CoordinationItemKind.ask.smallintValue,
          creatorId: memberId,
          targetPersonId: targetId,
        );
        await writer.execute('''
INSERT INTO public.beacon_room_seen (user_id, beacon_id, thread_item_id, last_seen_at)
VALUES
  ('$memberId', '$beaconId', NULL, '2026-01-04T10:00:00Z'),
  ('$memberId', '$beaconId', 'Ithpgseenitem', '2026-01-04T11:00:00Z')
ON CONFLICT DO NOTHING
''');

        final rows = await items.listThreads(
          beaconId: beaconId,
          viewerUserId: memberId,
          includeGeneral: true,
          itemParticipantsOnly: false,
          excerptCharacters: 140,
        );

        expect(
          rowFor(rows, 'general')!.lastSeenAt,
          DateTime.utc(2026, 1, 4, 10),
        );
        expect(
          rowFor(rows, 'Ithpgseenitem')!.lastSeenAt,
          DateTime.utc(2026, 1, 4, 11),
        );
      },
      skip: skipReason,
    );

    // Coverage: the Discussion badge and both adapter-count branches must
    // agree with Request-card unread counts for every room-member role.
    // The existing plan-updated and latest-activity tests remain safeguards;
    // the in-room client divider is outside this server-count contract.
    for (final role in ['author', 'admitted helper', 'steward']) {
      for (final counter in [
        'Discussion badge',
        'without watermark',
        'after watermark',
      ]) {
        test(
          '$counter counts real and plan-updated messages but skips system '
          'lines for an $role',
          () async {
            await seedBaseUsersAndBeacon();
            if (role != 'author') {
              await writer.execute('''
UPDATE public.beacon SET user_id = '$targetId' WHERE id = '$beaconId'
''');
              await writer.execute('''
UPDATE public.beacon_participant SET role = ${role == 'steward' ? 1 : 2}
WHERE beacon_id = '$beaconId' AND user_id = '$memberId'
''');
              if (role == 'steward') {
                await writer.execute('''
INSERT INTO public.beacon_steward (beacon_id, user_id)
VALUES ('$beaconId', '$memberId')
''');
                addTearDown(
                  () => writer.execute(
                    "DELETE FROM public.beacon_steward WHERE beacon_id = '$beaconId'",
                  ),
                );
              }
            }
            final seenAt = DateTime.utc(2026, 1, 4, 12);
            await writer.execute('''
INSERT INTO public.beacon_room_seen (user_id, beacon_id, last_seen_at)
VALUES ('$memberId', '$beaconId', '${seenAt.toIso8601String()}')
''');
            await insertMessage(
              id: 'Rthpgreadold',
              authorId: otherId,
              body: 'Already read',
              createdAt: seenAt.subtract(const Duration(hours: 1)),
            );
            await insertMessage(
              id: 'Rthpgreadnew',
              authorId: otherId,
              body: 'Meet at the entrance',
              createdAt: seenAt.add(const Duration(hours: 1)),
            );
            await insertMessage(
              id: 'Rthpgreadplan',
              authorId: otherId,
              semanticMarker: BeaconRoomSemanticMarker.updatePlan,
              createdAt: seenAt.add(const Duration(hours: 2)),
            );
            await insertMessage(
              id: 'Rthpgreadown',
              authorId: memberId,
              body: 'My reply',
              createdAt: seenAt.add(const Duration(hours: 3)),
            );
            await writer.execute('''
INSERT INTO public.beacon_room_message
  (id, beacon_id, author_id, body, system_message_kind, system_payload, created_at)
VALUES ('Rthpgreadsys', '$beaconId', '$otherId', '',
  ${BeaconRoomSystemMessageKind.statusChanged},
  '{"version":1,"fromStatus":0,"toStatus":8,"reason":"enoughHelp"}',
  '2026-01-04T16:00:00Z'),
  ('Rthpgreadselfsys', '$beaconId', '$memberId', '',
  ${BeaconRoomSystemMessageKind.statusChanged},
  '{"version":1,"fromStatus":8,"toStatus":0,"reason":"reopened"}',
  '2026-01-04T17:00:00Z')
''');
            // Each entry point has an independent expectation: comparing two
            // equally inflated counters would let this regression pass.
            if (counter == 'Discussion badge') {
              final threads = await items.listThreads(
                beaconId: beaconId,
                viewerUserId: memberId,
                includeGeneral: true,
                itemParticipantsOnly: false,
                excerptCharacters: 140,
              );
              expect(rowFor(threads, 'general')!.unreadCount, 2);
            } else {
              // Exercise author exclusion independently of membership role.
              // Both authors have system lines, so excluding either author
              // cannot accidentally hide the missing system-line filter.
              final after = counter == 'after watermark' ? seenAt : null;
              final counts = <String, int>{};
              for (final (label, excludedAuthor) in [
                ('all authors', null),
                ('exclude viewer', memberId),
                ('exclude other author', otherId),
              ]) {
                counts[label] = await room.countRoomMessagesAfter(
                  beaconId: beaconId,
                  after: after,
                  excludeAuthorId: excludedAuthor,
                );
              }
              expect(
                counts,
                {
                  'all authors': after == null ? 4 : 3,
                  'exclude viewer': after == null ? 3 : 2,
                  'exclude other author': 1,
                },
              );
            }
          },
          skip: skipReason,
        );
      }
    }

    test(
      'General unread matches countRoomMessagesAfter',
      () async {
        await seedBaseUsersAndBeacon();
        final seenAt = DateTime.utc(2026, 1, 4, 12);
        await writer.execute('''
INSERT INTO public.beacon_room_seen (user_id, beacon_id, thread_item_id, last_seen_at)
VALUES ('$memberId', '$beaconId', NULL, '${seenAt.toIso8601String()}')
ON CONFLICT DO NOTHING
''');
        await insertMessage(
          id: 'Rthpgparity1',
          authorId: otherId,
          body: 'before',
          createdAt: DateTime.utc(2026, 1, 4, 11),
        );
        await insertMessage(
          id: 'Rthpgparity2',
          authorId: otherId,
          body: 'after',
          createdAt: DateTime.utc(2026, 1, 4, 13),
        );
        await insertMessage(
          id: 'Rthpgparity3',
          authorId: memberId,
          body: 'self',
          createdAt: DateTime.utc(2026, 1, 4, 14),
        );

        final rows = await items.listThreads(
          beaconId: beaconId,
          viewerUserId: memberId,
          includeGeneral: true,
          itemParticipantsOnly: false,
          excerptCharacters: 140,
        );
        final expected = await room.countRoomMessagesAfter(
          beaconId: beaconId,
          after: seenAt,
          excludeAuthorId: memberId,
        );

        expect(rowFor(rows, 'general')!.unreadCount, expected);
        expect(expected, 1);
      },
      skip: skipReason,
    );

    test(
      'preview kinds 0-11 and coordination lifecycle without marker',
      () async {
        await seedBaseUsersAndBeacon();
        await insertItem(
          id: 'Ithpgprev000',
          kind: CoordinationItemKind.ask.smallintValue,
          creatorId: memberId,
          targetPersonId: targetId,
          title: 'Preview host',
        );
        await writer.execute('''
INSERT INTO public.beacon_fact_card (
  id, beacon_id, pinned_by, fact_text, visibility, created_at, updated_at
) VALUES ('Fthpgfact001', '$beaconId', '$memberId', 'Pinned fact', 1,
  '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z')
ON CONFLICT (id) DO NOTHING
''');
        await writer.execute('''
INSERT INTO public.polling (
  id, author_id, question, poll_type, is_anonymous, allow_revote, created_at, updated_at
) VALUES ('Pthpgpoll001', '$memberId', 'Lunch?', 'single', true, true,
  '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z')
ON CONFLICT DO NOTHING
''');

        final previewCases =
            <
              ({
                String messageId,
                String? threadItemId,
                int expectedKind,
                String body,
                int? marker,
                String? linkedItemId,
                int? linkedEventKind,
                String? pollId,
                String? factId,
                Map<String, Object?>? payload,
                bool withAttachment,
              })
            >[
              (
                messageId: 'Rthpgprev00',
                threadItemId: 'Ithpgprev000',
                expectedKind: ThreadMessagePreviewKind.text,
                body: 'hello preview',
                marker: null,
                linkedItemId: null,
                linkedEventKind: null,
                pollId: null,
                factId: null,
                payload: null,
                withAttachment: false,
              ),
              (
                messageId: 'Rthpgprev01',
                threadItemId: 'Ithpgprev000',
                expectedKind: ThreadMessagePreviewKind.attachment,
                body: '',
                marker: null,
                linkedItemId: null,
                linkedEventKind: null,
                pollId: null,
                factId: null,
                payload: null,
                withAttachment: true,
              ),
              (
                messageId: 'Rthpgprev02',
                threadItemId: null,
                expectedKind: ThreadMessagePreviewKind.planUpdated,
                body: '',
                marker: BeaconRoomSemanticMarker.updatePlan,
                linkedItemId: null,
                linkedEventKind: null,
                pollId: null,
                factId: null,
                payload: null,
                withAttachment: false,
              ),
              (
                messageId: 'Rthpgprev03',
                threadItemId: null,
                expectedKind: ThreadMessagePreviewKind.factPinned,
                body: '',
                marker: BeaconRoomSemanticMarker.pinFactPublic,
                linkedItemId: null,
                linkedEventKind: null,
                pollId: null,
                factId: 'Fthpgfact001',
                payload: null,
                withAttachment: false,
              ),
              (
                messageId: 'Rthpgprev04',
                threadItemId: null,
                expectedKind: ThreadMessagePreviewKind.participantStatus,
                body: '',
                marker: BeaconRoomSemanticMarker.participantStatusChanged,
                linkedItemId: null,
                linkedEventKind: null,
                pollId: null,
                factId: null,
                payload: null,
                withAttachment: false,
              ),
              (
                messageId: 'Rthpgprev05',
                threadItemId: null,
                expectedKind: ThreadMessagePreviewKind.coordination,
                body: '',
                marker: BeaconRoomSemanticMarker.blocker,
                linkedItemId: 'Ithpgprev000',
                linkedEventKind: coordinationEventKindCreated,
                pollId: null,
                factId: null,
                payload: null,
                withAttachment: false,
              ),
              (
                messageId: 'Rthpgprev06',
                threadItemId: null,
                expectedKind: ThreadMessagePreviewKind.needInfo,
                body: '',
                marker: BeaconRoomSemanticMarker.needInfo,
                linkedItemId: null,
                linkedEventKind: null,
                pollId: null,
                factId: null,
                payload: null,
                withAttachment: false,
              ),
              (
                messageId: 'Rthpgprev07',
                threadItemId: null,
                expectedKind: ThreadMessagePreviewKind.done,
                body: '',
                marker: BeaconRoomSemanticMarker.done,
                linkedItemId: null,
                linkedEventKind: null,
                pollId: null,
                factId: null,
                payload: null,
                withAttachment: false,
              ),
              (
                messageId: 'Rthpgprev08',
                threadItemId: null,
                expectedKind: ThreadMessagePreviewKind.poll,
                body: '',
                marker: BeaconRoomSemanticMarker.poll,
                linkedItemId: null,
                linkedEventKind: null,
                pollId: 'Pthpgpoll001',
                factId: null,
                payload: null,
                withAttachment: false,
              ),
              (
                messageId: 'Rthpgprev09',
                threadItemId: null,
                expectedKind: ThreadMessagePreviewKind.join,
                body: '',
                marker: BeaconRoomSemanticMarker.participantJoined,
                linkedItemId: null,
                linkedEventKind: null,
                pollId: null,
                factId: null,
                payload: {
                  'joinedUserId': targetId,
                  'admissionReason': BeaconRoomAdmissionReason.accept,
                },
                withAttachment: false,
              ),
              (
                messageId: 'Rthpgprev10',
                threadItemId: null,
                expectedKind: ThreadMessagePreviewKind.coordination,
                body: '',
                marker: null,
                linkedItemId: 'Ithpgprev000',
                linkedEventKind: coordinationEventKindCreated,
                pollId: null,
                factId: null,
                payload: null,
                withAttachment: false,
              ),
              (
                messageId: 'Rthpgprev11',
                threadItemId: null,
                expectedKind: ThreadMessagePreviewKind.factEdited,
                body: '',
                marker: BeaconRoomSemanticMarker.factEdited,
                linkedItemId: null,
                linkedEventKind: null,
                pollId: null,
                factId: null,
                payload: {'factText': 'Edited fact text'},
                withAttachment: false,
              ),
              (
                messageId: 'Rthpgprev12',
                threadItemId: null,
                expectedKind: ThreadMessagePreviewKind.factUnpinned,
                body: '',
                marker: BeaconRoomSemanticMarker.factUnpinned,
                linkedItemId: null,
                linkedEventKind: null,
                pollId: null,
                factId: null,
                payload: {'factText': 'Unpinned fact text'},
                withAttachment: false,
              ),
              // #489: the author-side removal line (marker 19) previews like a
              // voluntary leave; an unmapped marker throws in the preview query.
              (
                messageId: 'Rthpgprev13',
                threadItemId: null,
                expectedKind: ThreadMessagePreviewKind.participantStatus,
                body: '',
                marker: BeaconRoomSemanticMarker.participantRemoved,
                linkedItemId: null,
                linkedEventKind: null,
                pollId: null,
                factId: null,
                payload: {'removedUserId': targetId},
                withAttachment: false,
              ),
            ];

        for (final c in previewCases) {
          await writer.execute(
            "DELETE FROM public.beacon_room_message_attachment "
            "WHERE message_id LIKE 'Rthpgprev%'",
          );
          await writer.execute(
            "DELETE FROM public.beacon_room_message WHERE id LIKE 'Rthpgprev%'",
          );
          await insertMessage(
            id: c.messageId,
            authorId: memberId,
            body: c.body,
            threadItemId: c.threadItemId,
            semanticMarker: c.marker,
            linkedItemId: c.linkedItemId,
            linkedEventKind: c.linkedEventKind,
            linkedPollingId: c.pollId,
            linkedFactCardId: c.factId,
            systemPayload: c.payload,
          );
          if (c.withAttachment) {
            await writer.execute(r'''
INSERT INTO public.beacon_room_message_attachment (
  id, message_id, kind, mime, size_bytes
) VALUES ('Athpgprev01', 'Rthpgprev01', 1, 'image/png', 1)
ON CONFLICT (id) DO NOTHING
''');
          }

          final rows = await items.listThreads(
            beaconId: beaconId,
            viewerUserId: memberId,
            includeGeneral: true,
            itemParticipantsOnly: false,
            excerptCharacters: 140,
          );
          final host = c.threadItemId == null
              ? rowFor(rows, 'general')
              : rowFor(rows, c.threadItemId!);
          final preview = host?.lastMessagePreview;
          expect(
            preview?.kind,
            c.expectedKind,
            reason: 'kind for ${c.messageId}',
          );

          if (c.expectedKind == ThreadMessagePreviewKind.text) {
            expect(preview!.excerpt, 'hello preview');
          }
          if (c.expectedKind == ThreadMessagePreviewKind.join) {
            expect(preview!.admissionReason, BeaconRoomAdmissionReason.accept);
            expect(preview.joinedUserId, targetId);
            expect(preview.excerpt, isNull);
          }
          if (c.expectedKind == ThreadMessagePreviewKind.coordination &&
              c.marker == null) {
            expect(preview!.linkedItemId, 'Ithpgprev000');
            expect(preview.linkedEventKind, coordinationEventKindCreated);
          }
          if (c.expectedKind == ThreadMessagePreviewKind.poll) {
            expect(preview!.pollTitle, 'Lunch?');
          }
          if (c.expectedKind == ThreadMessagePreviewKind.factPinned) {
            expect(preview!.factTitle, 'Pinned fact');
          }
          if (c.expectedKind == ThreadMessagePreviewKind.factEdited) {
            expect(preview!.factTitle, 'Edited fact text');
          }
          if (c.expectedKind == ThreadMessagePreviewKind.factUnpinned) {
            expect(preview!.factTitle, 'Unpinned fact text');
          }
        }
      },
      skip: skipReason,
    );

    test(
      'factEdited preview title prefers current fact_text over stale payload',
      () async {
        await seedBaseUsersAndBeacon();
        await writer.execute('''
INSERT INTO public.beacon_fact_card (
  id, beacon_id, pinned_by, fact_text, visibility, created_at, updated_at
) VALUES ('Fthpgfactedt1', '$beaconId', '$memberId', 'Current fact text', 1,
  '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z')
ON CONFLICT (id) DO NOTHING
''');
        await insertMessage(
          id: 'Rthpgfactedt1',
          authorId: memberId,
          semanticMarker: BeaconRoomSemanticMarker.factEdited,
          linkedFactCardId: 'Fthpgfactedt1',
          systemPayload: {'factText': 'Stale payload text'},
          createdAt: DateTime.utc(2026, 1, 5),
        );

        final rows = await items.listThreads(
          beaconId: beaconId,
          viewerUserId: memberId,
          includeGeneral: true,
          itemParticipantsOnly: false,
          excerptCharacters: 140,
        );

        final preview = rowFor(rows, 'general')!.lastMessagePreview;
        expect(preview?.kind, ThreadMessagePreviewKind.factEdited);
        expect(preview?.factTitle, 'Current fact text');
      },
      skip: skipReason,
    );

    test(
      'quote-only last message previews as factQuoted (12); adding a body '
      'keeps the existing text kind with the body as excerpt',
      () async {
        await seedBaseUsersAndBeacon();
        await insertFactCardWithRevision(
          factCardId: 'Fthpgquote01',
          factText: 'Quoted fact text',
        );

        // Plan §8.8 bullet 2 / tentura-617.18: a quote-only body (no
        // semantic marker, no linked item, no attachment) must not degrade
        // to the generic empty-text fallback (kind 0) — it must map to the
        // dedicated factQuoted preview kind (12), mirrored on the client at
        // request_thread.dart's `ThreadMessagePreviewKind.factQuoted`.
        // ThreadMessagePreviewKind has no `factQuoted` member yet on the
        // server, so the expected kind is asserted as the literal 12.
        const factQuotedKind = 12;

        await insertMessage(
          id: 'Rthpgquote01',
          authorId: memberId,
          body: '',
          quotedFactCardId: 'Fthpgquote01',
          quotedFactRevisionSeq: 1,
          createdAt: DateTime.utc(2026, 1, 6, 1),
        );

        final quoteOnlyRows = await items.listThreads(
          beaconId: beaconId,
          viewerUserId: memberId,
          includeGeneral: true,
          itemParticipantsOnly: false,
          excerptCharacters: 140,
        );
        final quoteOnlyPreview = rowFor(
          quoteOnlyRows,
          'general',
        )!.lastMessagePreview;
        expect(
          quoteOnlyPreview?.kind,
          factQuotedKind,
          reason:
              'quote-only empty body must preview as factQuoted (12), not '
              'degrade to the empty-text fallback',
        );

        await insertMessage(
          id: 'Rthpgquote02',
          authorId: memberId,
          body: 'quoted with words',
          quotedFactCardId: 'Fthpgquote01',
          quotedFactRevisionSeq: 1,
          createdAt: DateTime.utc(2026, 1, 6, 2),
        );

        final quotedBodyRows = await items.listThreads(
          beaconId: beaconId,
          viewerUserId: memberId,
          includeGeneral: true,
          itemParticipantsOnly: false,
          excerptCharacters: 140,
        );
        final quotedBodyPreview = rowFor(
          quotedBodyRows,
          'general',
        )!.lastMessagePreview;
        expect(quotedBodyPreview?.kind, ThreadMessagePreviewKind.text);
        expect(quotedBodyPreview?.excerpt, 'quoted with words');
      },
      skip: skipReason,
    );
  });
}

String _json(Map<String, Object?> value) {
  final buffer = StringBuffer('{');
  var first = true;
  for (final entry in value.entries) {
    if (!first) {
      buffer.write(',');
    }
    first = false;
    buffer
      ..write('"')
      ..write(entry.key)
      ..write('":');
    final v = entry.value;
    if (v is String) {
      buffer
        ..write('"')
        ..write(v)
        ..write('"');
    } else {
      buffer.write(v);
    }
  }
  buffer.write('}');
  return buffer.toString();
}
