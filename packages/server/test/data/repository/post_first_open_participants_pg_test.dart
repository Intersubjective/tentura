@Tags(['pg'])
library;

import 'dart:convert';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/data/repository/beacon_room_repository.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_notification_recorder.dart';
import '../../support/pg_test_public_keys.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_POST_FIRST_OPEN_PARTICIPANTS_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_post_first_open',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late DisposablePgWriterSession session;
  late TenturaDb db;
  setUpAll(() async {
    session = await setUpDisposablePgWriter(target: target);
    db = openDisposablePgDatabase(target);
  });
  tearDownAll(() => tearDownDisposablePgWriter(session: session, drift: db));

  test(
    'a first watermark only invalidates a participant whose opened status changed',
    () async {
      const post = 'BfirstOpen001';
      const author = 'UfirstAuthor1';
      const replied = 'UfirstReply01';
      const unopened = 'UfirstUnread1';
      final at = DateTime.utc(2025);
      final room = BeaconRoomRepository(db);
      final writer = session.writer;

      for (final (index, id) in [author, replied, unopened].indexed) {
        await writer.execute(
          Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @id, @key)
'''),
          parameters: {
            'id': id,
            'key': pgTestPublicKey('post-open', index + 1),
          },
        );
      }
      await writer.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, forward_policy,
   is_discoverable, published_at)
VALUES ('$post', '$author', '', '', 1, 0, 1, false, now())
''');
      await writer.execute('''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
VALUES ('$post', '$author', '$replied'), ('$post', '$author', '$unopened')
''');
      await writer.execute('''
INSERT INTO public.beacon_room_message
  (id, beacon_id, author_id, body, created_at)
VALUES
  ('MfirstRoot001', '$post', '$author', 'A shared Post', '2024-12-31Z'),
  ('MfirstReply01', '$post', '$replied', 'An existing reply', '2025-01-01Z')
''');
      await writer.execute('''
UPDATE public.beacon SET post_root_message_id = 'MfirstRoot001' WHERE id = '$post'
''');

      Future<Map<String, bool>> openedByUser() async => {
        for (final participant in await room.listParticipants(post))
          participant.userId: participant.opened,
      };
      expect(
        await openedByUser(),
        allOf(containsPair(replied, true), containsPair(unopened, false)),
      );
      expect(
        await room.mainRoomLastSeenByUserIds(
          beaconId: post,
          userIds: [replied, unopened],
        ),
        isEmpty,
      );

      final listener = await Connection.open(
        target.databaseEnv.pgEndpoint,
        settings: target.databaseEnv.pgEndpointSettings,
      );
      addTearDown(listener.close);
      final recorder = PgNotificationRecorder(
        listener.channels['entity_changes'],
      );
      addTearDown(recorder.cancel);
      await listener.execute('LISTEN entity_changes');

      await room.recordPostFirstOpen(beaconId: post, userId: replied, at: at);
      await room.recordPostFirstOpen(beaconId: post, userId: unopened, at: at);
      await recorder.flush(
        sendBarrier: (token) => writer.execute(
          Sql.named("SELECT pg_notify('entity_changes', @payload)"),
          parameters: {
            'payload': jsonEncode({'entity': 'barrier', 'id': token}),
          },
        ),
      );

      expect(
        await room.mainRoomLastSeenByUserIds(
          beaconId: post,
          userIds: [replied, unopened],
        ),
        {replied: at, unopened: at},
      );
      expect(
        await openedByUser(),
        allOf(containsPair(replied, true), containsPair(unopened, true)),
      );
      final changes = recorder.messages.where(
        (event) => event['entity'] == 'participant' && event['id'] == post,
      );
      expect(changes, hasLength(1));
      expect(
        changes.single,
        allOf(
          containsPair('event', 'update'),
          containsPair('actor_user_id', unopened),
          containsPair('user_ids', contains(author)),
        ),
      );
    },
  );
}
