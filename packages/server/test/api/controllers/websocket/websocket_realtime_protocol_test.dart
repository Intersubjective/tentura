import 'dart:async';
import 'dart:convert';

import 'package:logging/logging.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/auth_request_intent.dart';

import 'package:tentura_server/api/controllers/websocket/path_handler/websocket_path_entity_changes.dart';
import 'package:tentura_server/api/controllers/websocket/router/websocket_router_base.dart';
import 'package:tentura_server/api/controllers/websocket/session/websocket_session_handler_base.dart';
import 'package:tentura_server/api/controllers/websocket/session/qa_realtime_socket_gate.dart';
import 'package:tentura_server/data/service/pg_notification_connection.dart';
import 'package:tentura_server/data/service/pg_notification_service.dart';
import 'package:tentura_server/domain/port/beacon_room_co_participant_lookup_port.dart';
import 'package:tentura_server/domain/port/room_message_snapshot_lookup_port.dart';
import 'package:tentura_server/domain/entity/quoted_fact_entity.dart';
import 'package:tentura_server/domain/entity/room_message_snapshot.dart';
import 'package:tentura_server/domain/port/invitation_repository_port.dart';
import 'package:tentura_server/domain/port/user_presence_repository_port.dart';
import 'package:tentura_server/domain/port/user_repository_port.dart';
import 'package:tentura_server/domain/port/vote_user_friendship_lookup_port.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/user_presence_case.dart';
import 'package:tentura_server/env.dart';

import 'websocket_realtime_protocol_test.mocks.dart';
import '../../../../../client/test/features/realtime/read_cursor_server_frames.dart';

const _actorId = 'Uaaaaaaaaaaaa';
const _affectedId = 'Ubbbbbbbbbbbb';
const _unauthorizedId = 'Ucccccccccccc';
const _accountId = 'Udddddddddddd';
const _firstId = 'Ueeeeeeeeeeee';
const _secondId = 'Uffffffffffff';

/// Send an insert hint through the authenticated websocket handler and decode
/// the paint that a receiving tab sees. Postgres tests supply the real lookup.
Future<Map<String, dynamic>> roomInsertPaintFrame({
  required RoomMessageSnapshotLookupPort lookup,
  required String beaconId,
  required String messageId,
  required String authorId,
  required String recipientId,
}) async {
  final dependencies = _Dependencies();
  final handler = _EntityChangeHarness(
    Env(),
    dependencies,
    roomMessageSnapshotLookup: lookup,
  );
  addTearDown(handler.disposeEntityChanges);
  final session = _RecordingSession();
  await dependencies.authenticate(handler, session, recipientId);
  session.sent.clear();

  await handler.fanOutEntityChange({
    'entity': 'room_message',
    'id': beaconId,
    'event': 'insert',
    'actor_user_id': authorId,
    'message_id': messageId,
    'user_ids': [recipientId],
  });

  expect(session.sent, hasLength(1));
  final frame = jsonDecode(session.sent.single! as String) as Map;
  expect(frame['type'], 'subscription');
  expect(frame['path'], 'entity_changes');
  final payload = frame['payload'] as Map;
  expect(payload['entity'], 'room_message');
  expect(payload['event'], 'insert');
  expect(payload['message_id'], messageId);
  final paint = payload['message'] as Map<String, dynamic>;
  expect(paint['id'], messageId);
  expect(paint['authorId'], authorId);
  return paint;
}

/// Production authenticated-session fan-out of one `entity_changes`
/// notification to two signed-in tabs of its single recipient. The room_seen
/// PG test feeds it the real NOTIFY.
Future<({List<Map<String, dynamic>> first, List<Map<String, dynamic>> second})>
fanOutPrivateReadCursor(
  Map<String, dynamic> notification, {
  bool actorEcho = true,
}) async {
  final readerId = (notification['user_ids'] as List).single as String;
  final dependencies = _Dependencies();
  final handler = _EntityChangeHarness(
    Env(realtimeActorEchoEnabled: actorEcho),
    dependencies,
  );
  final first = _RecordingSession();
  final second = _RecordingSession();
  await dependencies.authenticate(handler, first, readerId);
  await dependencies.authenticate(handler, second, readerId);
  first.sent.clear();
  second.sent.clear();
  await handler.fanOutEntityChange(Map.of(notification));
  handler.disposeEntityChanges();
  return (
    first: [
      for (final frame in first.sent)
        jsonDecode(frame! as String) as Map<String, dynamic>,
    ],
    second: [
      for (final frame in second.sent)
        jsonDecode(frame! as String) as Map<String, dynamic>,
    ],
  );
}

/// Checks the production LISTEN-to-router path for a committed owner write.
Future<void> expectPrivatePhantomSocketDelivery({
  required Env databaseEnv,
  required Connection writer,
  required String owner,
  required String otherAccount,
  required Future<void> Function() mutate,
}) async {
  final dependencies = _Dependencies();
  final notifications = await PgNotificationService.create(
    databaseEnv,
    const PostgresNotificationConnector(),
  );
  addTearDown(notifications.dispose);
  final router = WebsocketRouterBase(
    Env(realtimeActorEchoEnabled: false),
    Logger('PrivatePhantomSocketDelivery'),
    dependencies.authCase,
    dependencies.userPresenceCase,
    dependencies.friendshipLookup,
    dependencies.coParticipantLookup,
    dependencies.roomMessageSnapshotLookup,
    dependencies.qaRealtimeSocketGate,
    notifications,
  );
  addTearDown(router.dispose);
  final ownerTab = _RecordingSession();
  final otherOwnerTab = _RecordingSession();
  final otherUser = _RecordingSession();
  await dependencies.authenticate(router, ownerTab, owner);
  await dependencies.authenticate(router, otherOwnerTab, owner);
  await dependencies.authenticate(router, otherUser, otherAccount);
  final sessions = [ownerTab, otherOwnerTab, otherUser];
  expect(router.authenticatedSessions, unorderedEquals(sessions));
  for (final session in sessions) {
    session.sent.clear();
  }

  await mutate();

  // Send a marker after the commit on the writer connection. Its arrival
  // proves the router was listening and lets us check the bystander's frames.
  const barrierId = 'phantom-delivery-barrier';
  await writer.execute(
    Sql.named("SELECT pg_notify('entity_changes', @payload)"),
    parameters: {
      'payload': jsonEncode({
        'entity': 'profile',
        'id': barrierId,
        'event': 'update',
        'user_ids': [otherAccount],
      }),
    },
  );

  Map<String, dynamic> decode(Object? frame) =>
      jsonDecode(frame! as String) as Map<String, dynamic>;

  await _waitUntil(
    () => otherUser.sent.any((frame) {
      final payload = decode(frame)['payload'];
      return payload is Map && payload['id'] == barrierId;
    }),
    timeout: const Duration(seconds: 3),
  );
  expect(
    otherUser.sent,
    hasLength(1),
    reason: 'Only the marker reaches the bystander',
  );
  for (final session in [ownerTab, otherOwnerTab]) {
    expect(
      session.sent,
      hasLength(1),
      reason: 'The committed phantom update reaches every owner tab',
    );
    final frame = decode(session.sent.single);
    expect(frame['type'], 'subscription');
    expect(frame['path'], 'entity_changes');
    expect(frame['payload'], containsPair('entity', 'phantom'));
    expect(frame['payload'], containsPair('event', 'update'));
    expect(frame['payload'], containsPair('actor_user_id', owner));
  }
}

@GenerateNiceMocks([
  MockSpec<UserRepositoryPort>(),
  MockSpec<InvitationRepositoryPort>(),
  MockSpec<UserPresenceRepositoryPort>(),
  MockSpec<VoteUserFriendshipLookupPort>(),
  MockSpec<BeaconRoomCoParticipantLookupPort>(),
  MockSpec<RoomMessageSnapshotLookupPort>(),
])
void main() {
  test(
    'private phantom changes reach only the owner tabs when actor echo is off',
    () async {
      final dependencies = _Dependencies();
      final handler = _EntityChangeHarness(
        Env(realtimeActorEchoEnabled: false),
        dependencies,
      );
      addTearDown(handler.disposeEntityChanges);
      final ownerTab = _RecordingSession();
      final otherOwnerTab = _RecordingSession();
      final otherUser = _RecordingSession();
      await dependencies.authenticate(handler, ownerTab, _actorId);
      await dependencies.authenticate(handler, otherOwnerTab, _actorId);
      await dependencies.authenticate(handler, otherUser, _affectedId);
      final sessions = [ownerTab, otherOwnerTab, otherUser];
      expect(handler.authenticatedSessions, unorderedEquals(sessions));
      for (final session in sessions) {
        session.sent.clear();
      }

      await handler.fanOutEntityChange({
        'entity': 'phantom',
        'id': _actorId,
        'event': 'update',
        'actor_user_id': _actorId,
        'user_ids': [_actorId],
        'revision': '1',
      });

      expect(otherUser.sent, isEmpty);
      for (final session in [ownerTab, otherOwnerTab]) {
        expect(session.sent, hasLength(1));
        final frame =
            jsonDecode(session.sent.single! as String) as Map<String, dynamic>;
        expect(frame['type'], 'subscription');
        expect(frame['path'], 'entity_changes');
        expect(frame['payload'], containsPair('entity', 'phantom'));
        expect(frame['payload'], containsPair('actor_user_id', _actorId));
      }
    },
  );

  group('Private read cursors reach every session of the reader', () {
    for (final echo in [true, false]) {
      for (final scope in <String?>[null, 'CIquestions1']) {
        for (final event in ['insert', 'update']) {
          test('${scope == null ? 'Discussion' : 'Questions'} $event cursor '
              'keeps its scope and timestamp in both reader tabs with actor '
              'echo ${echo ? 'on' : 'off'}', () async {
            final dependencies = _Dependencies();
            final handler = _EntityChangeHarness(
              Env(realtimeActorEchoEnabled: echo),
              dependencies,
            );
            final first = _RecordingSession();
            final second = _RecordingSession();
            final outsider = _RecordingSession();
            await dependencies.authenticate(handler, first, _actorId);
            await dependencies.authenticate(handler, second, _actorId);
            await dependencies.authenticate(handler, outsider, _unauthorizedId);
            for (final session in [first, second, outsider]) {
              session.sent.clear();
            }
            final at = DateTime.utc(2026, 10, 31, 12);
            await handler.fanOutEntityChange(
              roomSeenReadCursorNotification(
                readerId: _actorId,
                beaconId: 'Bcursor00001',
                at: at,
                event: event,
                threadItemId: scope,
              ),
            );
            expect(outsider.sent, isEmpty);
            for (final session in [first, second]) {
              expect(
                session.sent,
                hasLength(1),
                reason:
                    'The same account must converge even when content actor echo is disabled',
              );
              final frame = jsonDecode(session.sent.single! as String) as Map;
              expect(frame['path'], 'entity_changes');
              final payload = frame['payload'] as Map;
              expect(payload, containsPair('entity', 'room_seen'));
              expect(payload, containsPair('id', 'Bcursor00001'));
              expect(payload, containsPair('event', event));
              expect(payload, containsPair('thread_item_id', scope));
              expect(
                DateTime.parse(payload['last_seen_at'] as String).toUtc(),
                at,
              );
              expect(payload, isNot(contains('user_ids')));
              expect(
                frame,
                roomSeenReadCursorFrame(
                  readerId: _actorId,
                  beaconId: 'Bcursor00001',
                  at: at,
                  event: event,
                  threadItemId: scope,
                ),
                reason: 'Client tests feed exactly this frame',
              );
            }
          });
        }
      }
    }
  });

  group('realtime websocket protocol', () {
    test('compatibility mode filters actor but preserves metadata', () async {
      final dependencies = _Dependencies();
      final handler = _EntityChangeHarness(
        Env(realtimeActorEchoEnabled: false),
        dependencies,
      );
      final actor = _RecordingSession();
      final affected = _RecordingSession();
      final unauthorized = _RecordingSession();
      await dependencies.authenticate(handler, actor, _actorId);
      await dependencies.authenticate(handler, affected, _affectedId);
      await dependencies.authenticate(handler, unauthorized, _unauthorizedId);
      actor.sent.clear();
      affected.sent.clear();
      unauthorized.sent.clear();

      await handler.fanOutEntityChange({
        'entity': 'beacon',
        'id': 'beacon-1',
        'event': 'update',
        'actor_user_id': _actorId,
        'user_ids': [_actorId, _affectedId, _actorId],
      });

      expect(actor.sent, isEmpty);
      expect(affected.sent, hasLength(1));
      expect(unauthorized.sent, isEmpty);
      final message = jsonDecode(affected.sent.single! as String) as Map;
      expect(
        message['payload'],
        containsPair('actor_user_id', _actorId),
      );
    });

    test(
      'constellation_anchor always echoes to all actor sessions when echo disabled',
      () async {
        final dependencies = _Dependencies();
        final handler = _EntityChangeHarness(
          Env(realtimeActorEchoEnabled: false),
          dependencies,
        );
        final actorSessionOne = _RecordingSession();
        final actorSessionTwo = _RecordingSession();
        final foreignSession = _RecordingSession();
        await dependencies.authenticate(handler, actorSessionOne, _actorId);
        await dependencies.authenticate(handler, actorSessionTwo, _actorId);
        await dependencies.authenticate(handler, foreignSession, _affectedId);
        actorSessionOne.sent.clear();
        actorSessionTwo.sent.clear();
        foreignSession.sent.clear();

        await handler.fanOutEntityChange({
          'entity': 'constellation_anchor',
          'id': _actorId,
          'event': 'update',
          'actor_user_id': _actorId,
          'user_ids': [_actorId],
          'revision': '1',
        });

        expect(actorSessionOne.sent, hasLength(1));
        expect(actorSessionTwo.sent, hasLength(1));
        expect(foreignSession.sent, isEmpty);
        final message =
            jsonDecode(actorSessionOne.sent.single! as String) as Map;
        final payload = message['payload'] as Map;
        expect(payload['entity'], 'constellation_anchor');
        expect(payload['id'], _actorId);
        expect(payload['event'], 'update');
        expect(payload['actor_user_id'], _actorId);
        expect(payload.containsKey('target'), isFalse);
        expect(payload.containsKey('position'), isFalse);
        expect(payload.containsKey('title'), isFalse);
        expect(payload['revision'], '1');
        expect(payload.containsKey('user_ids'), isFalse);
      },
    );

    test(
      'constellation_anchor echoes to all actor sessions when echo enabled',
      () async {
        final dependencies = _Dependencies();
        final handler = _EntityChangeHarness(
          Env(realtimeActorEchoEnabled: true),
          dependencies,
        );
        final actorSessionOne = _RecordingSession();
        final actorSessionTwo = _RecordingSession();
        await dependencies.authenticate(handler, actorSessionOne, _actorId);
        await dependencies.authenticate(handler, actorSessionTwo, _actorId);
        actorSessionOne.sent.clear();
        actorSessionTwo.sent.clear();

        await handler.fanOutEntityChange({
          'entity': 'constellation_anchor',
          'id': _actorId,
          'event': 'insert',
          'actor_user_id': _actorId,
          'user_ids': [_actorId],
          'revision': '1',
        });

        expect(actorSessionOne.sent, hasLength(1));
        expect(actorSessionTwo.sent, hasLength(1));
      },
    );

    group('person_tag fan-out', () {
      Map<String, dynamic> personTagNotification({
        Object? revision = '7',
        bool includeRevision = true,
      }) => {
        'entity': 'person_tag',
        'id': _actorId,
        'event': 'update',
        'actor_user_id': _actorId,
        'user_ids': [_actorId],
        if (includeRevision) 'revision': revision,
      };

      test(
        'reaches every session of the owner, including the acting one, '
        'when echo is disabled',
        () async {
          final dependencies = _Dependencies();
          final handler = _EntityChangeHarness(
            Env(realtimeActorEchoEnabled: false),
            dependencies,
          );
          final ownerSessionOne = _RecordingSession();
          final ownerSessionTwo = _RecordingSession();
          final foreignSession = _RecordingSession();
          await dependencies.authenticate(handler, ownerSessionOne, _actorId);
          await dependencies.authenticate(handler, ownerSessionTwo, _actorId);
          await dependencies.authenticate(handler, foreignSession, _affectedId);
          ownerSessionOne.sent.clear();
          ownerSessionTwo.sent.clear();
          foreignSession.sent.clear();

          await handler.fanOutEntityChange(personTagNotification());

          expect(ownerSessionOne.sent, hasLength(1));
          expect(ownerSessionTwo.sent, hasLength(1));
          expect(foreignSession.sent, isEmpty);
          final payload =
              (jsonDecode(ownerSessionOne.sent.single! as String)
                      as Map)['payload']
                  as Map;
          expect(payload['entity'], 'person_tag');
          expect(payload['id'], _actorId);
          expect(payload['event'], 'update');
          expect(payload['revision'], '7');
          expect(payload.containsKey('user_ids'), isFalse);
          expect(payload.containsKey('last_seen_at'), isFalse);
        },
      );

      for (final (label, notification) in [
        ('a non-numeric revision', personTagNotification(revision: 'abc')),
        ('a negative revision', personTagNotification(revision: '-1')),
        ('no revision', personTagNotification(includeRevision: false)),
      ]) {
        test('drops the frame and logs when the envelope has $label', () async {
          final records = <LogRecord>[];
          Logger('EntityChangeHarness').onRecord.listen(records.add);
          final dependencies = _Dependencies();
          final handler = _EntityChangeHarness(Env(), dependencies);
          final session = _RecordingSession();
          await dependencies.authenticate(handler, session, _actorId);
          session.sent.clear();

          await handler.fanOutEntityChange(notification);

          expect(session.sent, isEmpty);
          expect(
            records.where(
              (record) =>
                  record.message.contains('realtime_event=malformed_payload') &&
                  record.message.contains('reason=person_tag'),
            ),
            hasLength(1),
          );
        });
      }
    });

    test(
      'enabled actor echo reaches actor and other affected sessions',
      () async {
        final dependencies = _Dependencies();
        final handler = _EntityChangeHarness(
          Env(realtimeActorEchoEnabled: true),
          dependencies,
        );
        final actor = _RecordingSession();
        final affected = _RecordingSession();
        await dependencies.authenticate(handler, actor, _actorId);
        await dependencies.authenticate(handler, affected, _affectedId);
        actor.sent.clear();
        affected.sent.clear();

        await handler.fanOutEntityChange({
          'entity': 'forward',
          'id': 'beacon-1',
          'event': 'insert',
          'actor_user_id': _actorId,
          'user_ids': [_actorId, _affectedId],
        });

        expect(actor.sent, hasLength(1));
        expect(affected.sent, hasLength(1));
      },
    );

    test('malformed payload is not delivered', () async {
      final dependencies = _Dependencies();
      final handler = _EntityChangeHarness(Env(), dependencies);
      final session = _RecordingSession();
      await dependencies.authenticate(handler, session, _affectedId);
      session.sent.clear();

      await handler.fanOutEntityChange({
        'entity': 'beacon',
        'id': '',
        'event': 'upsert',
        'user_ids': [_affectedId],
      });

      expect(session.sent, isEmpty);
    });

    test('pong is unconditional for an authenticated session', () async {
      final dependencies = _Dependencies();
      final handler = _EntityChangeHarness(Env(), dependencies);
      final session = _RecordingSession();
      await dependencies.authenticate(handler, session, _accountId);
      session.sent.clear();

      await handler.onPing(session, const {'type': 'ping'});

      expect(session.sent, hasLength(1));
      expect(
        jsonDecode(session.sent.single! as String),
        containsPair('type', 'pong'),
      );
      expect(
        jsonDecode(session.sent.single! as String),
        containsPair('min_client_version', kDefaultMinClientVersion),
      );
    });

    test(
      'PG recovery broadcasts one catch-up to authenticated sessions',
      () async {
        final connector = _FakePgNotificationConnector();
        final notificationService =
            await PgNotificationService.createForTesting(Env.test(), connector);
        final dependencies = _Dependencies();
        final router = WebsocketRouterBase(
          Env(),
          Logger('WebsocketRealtimeProtocolTest'),
          dependencies.authCase,
          dependencies.userPresenceCase,
          dependencies.friendshipLookup,
          dependencies.coParticipantLookup,
          dependencies.roomMessageSnapshotLookup,
          dependencies.qaRealtimeSocketGate,
          notificationService,
        );
        addTearDown(() async {
          await router.dispose();
          await notificationService.dispose();
        });
        final first = _RecordingSession();
        final second = _RecordingSession();
        await dependencies.authenticate(router, first, _firstId);
        await dependencies.authenticate(router, second, _secondId);
        first.sent.clear();
        second.sent.clear();

        await connector.connections.single.failAndClose();
        await _waitUntil(() => first.sent.isNotEmpty && second.sent.isNotEmpty);

        expect(first.sent, hasLength(1));
        expect(second.sent, hasLength(1));
        final message = jsonDecode(first.sent.single! as String) as Map;
        expect(message['type'], 'control');
        expect(
          message['payload'],
          containsPair('reason', 'pg_listener_recovered'),
        );
      },
    );

    test(
      'independent worker listeners both fan out and recover isolate-locally',
      () async {
        final connector = _FakePgNotificationConnector();
        final firstNotifications = await PgNotificationService.createForTesting(
          Env.test(),
          connector,
        );
        final secondNotifications =
            await PgNotificationService.createForTesting(
              Env.test(),
              connector,
            );
        final firstDependencies = _Dependencies();
        final secondDependencies = _Dependencies();
        final firstRouter = WebsocketRouterBase(
          Env(),
          Logger('WebsocketWorkerOneTest'),
          firstDependencies.authCase,
          firstDependencies.userPresenceCase,
          firstDependencies.friendshipLookup,
          firstDependencies.coParticipantLookup,
          firstDependencies.roomMessageSnapshotLookup,
          firstDependencies.qaRealtimeSocketGate,
          firstNotifications,
        );
        final secondRouter = WebsocketRouterBase(
          Env(),
          Logger('WebsocketWorkerTwoTest'),
          secondDependencies.authCase,
          secondDependencies.userPresenceCase,
          secondDependencies.friendshipLookup,
          secondDependencies.coParticipantLookup,
          secondDependencies.roomMessageSnapshotLookup,
          secondDependencies.qaRealtimeSocketGate,
          secondNotifications,
        );
        addTearDown(() async {
          await firstRouter.dispose();
          await secondRouter.dispose();
          await firstNotifications.dispose();
          await secondNotifications.dispose();
        });

        final firstSession = _RecordingSession();
        final secondSession = _RecordingSession();
        await firstDependencies.authenticate(
          firstRouter,
          firstSession,
          _affectedId,
        );
        await secondDependencies.authenticate(
          secondRouter,
          secondSession,
          _affectedId,
        );
        firstSession.sent.clear();
        secondSession.sent.clear();

        connector.publish(
          jsonEncode({
            'entity': 'beacon',
            'id': 'beacon-two-workers',
            'event': 'update',
            'actor_user_id': _actorId,
            'user_ids': [_affectedId],
          }),
        );
        await _waitUntil(
          () => firstSession.sent.length == 1 && secondSession.sent.length == 1,
        );

        firstSession.sent.clear();
        secondSession.sent.clear();
        await connector.connections.first.failAndClose();
        await _waitUntil(
          () =>
              connector.connections.length == 3 && firstSession.sent.isNotEmpty,
        );

        expect(firstSession.sent, hasLength(1));
        expect(secondSession.sent, isEmpty);
        final recovery = jsonDecode(firstSession.sent.single! as String) as Map;
        expect(recovery['type'], 'control');
        expect(
          recovery['payload'],
          containsPair('reason', 'pg_listener_recovered'),
        );
      },
    );

    test('eligible room_message insert includes paint snapshot', () async {
      final dependencies = _Dependencies();
      final snapshot = RoomMessageSnapshot(
        id: 'Rpaint0001',
        beaconId: 'Bpaint0001',
        authorId: _actorId,
        body: 'hello',
        createdAt: DateTime.utc(2026, 7, 27, 17),
      );
      when(
        dependencies.roomMessageSnapshotLookup.findEligibleInsert(
          messageId: 'Rpaint0001',
          beaconId: 'Bpaint0001',
        ),
      ).thenAnswer((_) async => snapshot);
      final handler = _EntityChangeHarness(Env(), dependencies);
      final session = _RecordingSession();
      await dependencies.authenticate(handler, session, _affectedId);
      session.sent.clear();

      await handler.fanOutEntityChange({
        'entity': 'room_message',
        'id': 'Bpaint0001',
        'event': 'insert',
        'message_id': 'Rpaint0001',
        'user_ids': [_affectedId],
      });

      expect(session.sent, hasLength(1));
      final message = jsonDecode(session.sent.single! as String) as Map;
      final payload = message['payload'] as Map;
      expect(payload['message_id'], 'Rpaint0001');
      expect(payload['message'], isA<Map<dynamic, dynamic>>());
      expect((payload['message'] as Map)['body'], 'hello');
    });

    test(
      'paint frame carries semanticMarker, systemPayload and quotedFact',
      () async {
        final dependencies = _Dependencies();
        final snapshot = RoomMessageSnapshot(
          id: 'Rpaint0010',
          beaconId: 'Bpaint0010',
          authorId: _actorId,
          body: '',
          createdAt: DateTime.utc(2026, 7, 27, 17),
          semanticMarker: 10,
          systemPayload: const {
            'factCardId': 'Fpaint0010',
            'revisionSeq': 2,
            'pinnedBy': _actorId,
            'factText': 'Gate code is 4412',
          },
          quotedFact: const QuotedFactEntity(
            factCardId: 'Fpaint0011',
            seq: 1,
            factText: 'Gate code is 1234',
            pinnedById: _actorId,
            pinnedByTitle: 'Pinner Person',
            visibility: 1,
            status: 1,
            currentSeq: 2,
            attachmentsJson: '[]',
          ),
        );
        when(
          dependencies.roomMessageSnapshotLookup.findEligibleInsert(
            messageId: 'Rpaint0010',
            beaconId: 'Bpaint0010',
          ),
        ).thenAnswer((_) async => snapshot);
        final handler = _EntityChangeHarness(Env(), dependencies);
        final session = _RecordingSession();
        await dependencies.authenticate(handler, session, _affectedId);
        session.sent.clear();

        await handler.fanOutEntityChange({
          'entity': 'room_message',
          'id': 'Bpaint0010',
          'event': 'insert',
          'message_id': 'Rpaint0010',
          'user_ids': [_affectedId],
        });

        final payload =
            (jsonDecode(session.sent.single! as String) as Map)['payload']
                as Map;
        final paint = payload['message'] as Map;
        expect(paint['body'], '');
        expect(paint['semanticMarker'], 10);
        expect(paint['systemMessageKind'], isNull);
        expect(paint['systemPayload'], {
          'factCardId': 'Fpaint0010',
          'revisionSeq': 2,
          'pinnedBy': _actorId,
          'factText': 'Gate code is 4412',
        });
        expect(paint['quotedFact'], {
          'factCardId': 'Fpaint0011',
          'seq': 1,
          'text': 'Gate code is 1234',
          'pinnedById': _actorId,
          'pinnedByTitle': 'Pinner Person',
          'visibility': 1,
          'status': 1,
          'currentSeq': 2,
          'attachmentsJson': '[]',
        });
      },
    );

    test(
      'marker-11 unpin paint frame carries semanticMarker and systemPayload '
      'with null quotedFact',
      () async {
        final dependencies = _Dependencies();
        when(
          dependencies.roomMessageSnapshotLookup.findEligibleInsert(
            messageId: 'Rpaint0012',
            beaconId: 'Bpaint0012',
          ),
        ).thenAnswer(
          (_) async => RoomMessageSnapshot(
            id: 'Rpaint0012',
            beaconId: 'Bpaint0012',
            authorId: _actorId,
            body: '',
            createdAt: DateTime.utc(2026, 7, 27, 17),
            semanticMarker: 11,
            systemPayload: const {
              'factCardId': 'Fpaint0012',
              'pinnedBy': _actorId,
              'factText': 'Tap water is on',
            },
          ),
        );
        final handler = _EntityChangeHarness(Env(), dependencies);
        final session = _RecordingSession();
        await dependencies.authenticate(handler, session, _affectedId);
        session.sent.clear();

        await handler.fanOutEntityChange({
          'entity': 'room_message',
          'id': 'Bpaint0012',
          'event': 'insert',
          'message_id': 'Rpaint0012',
          'user_ids': [_affectedId],
        });

        final payload =
            (jsonDecode(session.sent.single! as String) as Map)['payload']
                as Map;
        final paint = payload['message'] as Map;
        expect(paint['id'], 'Rpaint0012');
        expect(paint['body'], '');
        expect(paint['semanticMarker'], 11);
        expect(paint['systemPayload'], {
          'factCardId': 'Fpaint0012',
          'pinnedBy': _actorId,
          'factText': 'Tap water is on',
        });
        expect(paint, containsPair('quotedFact', null));
      },
    );

    test(
      'a human message insert explicitly carries no assistant mark',
      () async {
        const id = 'Rmanual0001';
        const beaconId = 'Bmanual0001';
        final lookup = MockRoomMessageSnapshotLookupPort();
        when(
          lookup.findEligibleInsert(messageId: id, beaconId: beaconId),
        ).thenAnswer(
          (_) async => RoomMessageSnapshot(
            id: id,
            beaconId: beaconId,
            authorId: _actorId,
            body: 'Sent from the app.',
            createdAt: DateTime.utc(2026, 12, 15, 12),
          ),
        );
        final paint = await roomInsertPaintFrame(
          lookup: lookup,
          beaconId: beaconId,
          messageId: id,
          authorId: _actorId,
          recipientId: _affectedId,
        );
        expect(paint, containsPair('viaAgent', false));
      },
    );

    test('plain paint frame carries null fact keys', () async {
      final dependencies = _Dependencies();
      when(
        dependencies.roomMessageSnapshotLookup.findEligibleInsert(
          messageId: 'Rpaint0011',
          beaconId: 'Bpaint0011',
        ),
      ).thenAnswer(
        (_) async => RoomMessageSnapshot(
          id: 'Rpaint0011',
          beaconId: 'Bpaint0011',
          authorId: _actorId,
          body: 'hello',
          createdAt: DateTime.utc(2026, 7, 27, 17),
        ),
      );
      final handler = _EntityChangeHarness(Env(), dependencies);
      final session = _RecordingSession();
      await dependencies.authenticate(handler, session, _affectedId);
      session.sent.clear();

      await handler.fanOutEntityChange({
        'entity': 'room_message',
        'id': 'Bpaint0011',
        'event': 'insert',
        'message_id': 'Rpaint0011',
        'user_ids': [_affectedId],
      });

      final payload =
          (jsonDecode(session.sent.single! as String) as Map)['payload'] as Map;
      final paint = payload['message'] as Map;
      expect(paint, containsPair('semanticMarker', null));
      expect(paint, containsPair('systemPayload', null));
      expect(paint, containsPair('systemMessageKind', null));
      expect(paint, containsPair('quotedFact', null));
    });

    test('empty sessions skip snapshot lookup', () async {
      final dependencies = _Dependencies();
      final handler = _EntityChangeHarness(Env(), dependencies);
      await handler.fanOutEntityChange({
        'entity': 'room_message',
        'id': 'Bpaint0002',
        'event': 'insert',
        'message_id': 'Rpaint0002',
        'user_ids': ['Uunknown00001'],
      });
      verifyNever(
        dependencies.roomMessageSnapshotLookup.findEligibleInsert(
          messageId: anyNamed('messageId'),
          beaconId: anyNamed('beaconId'),
        ),
      );
    });

    test('lookup null still delivers thin frame with message_id', () async {
      final dependencies = _Dependencies();
      when(
        dependencies.roomMessageSnapshotLookup.findEligibleInsert(
          messageId: 'Rpaint0003',
          beaconId: 'Bpaint0003',
        ),
      ).thenAnswer((_) async => null);
      final handler = _EntityChangeHarness(Env(), dependencies);
      final session = _RecordingSession();
      await dependencies.authenticate(handler, session, _affectedId);
      session.sent.clear();

      await handler.fanOutEntityChange({
        'entity': 'room_message',
        'id': 'Bpaint0003',
        'event': 'insert',
        'message_id': 'Rpaint0003',
        'user_ids': [_affectedId],
      });

      final payload =
          (jsonDecode(session.sent.single! as String) as Map)['payload'] as Map;
      expect(payload['message_id'], 'Rpaint0003');
      expect(payload.containsKey('message'), isFalse);
    });

    test('update forwards message_id without paint lookup', () async {
      final dependencies = _Dependencies();
      final handler = _EntityChangeHarness(Env(), dependencies);
      final session = _RecordingSession();
      await dependencies.authenticate(handler, session, _affectedId);
      session.sent.clear();

      await handler.fanOutEntityChange({
        'entity': 'room_message',
        'id': 'Bpaint0004',
        'event': 'update',
        'message_id': 'Rpaint0004',
        'user_ids': [_affectedId],
      });

      verifyNever(
        dependencies.roomMessageSnapshotLookup.findEligibleInsert(
          messageId: anyNamed('messageId'),
          beaconId: anyNamed('beaconId'),
        ),
      );
      final payload =
          (jsonDecode(session.sent.single! as String) as Map)['payload'] as Map;
      expect(payload['message_id'], 'Rpaint0004');
      expect(payload.containsKey('message'), isFalse);
    });

    group('room_seen_peer fan-out extras', () {
      const beaconId = 'Bseenpeer0001';
      const seenUserId = 'Ugggggggggggg';
      const lastSeenAt = '2026-06-15T12:00:00.000Z';

      Map<String, dynamic> roomSeenPeerNotification({
        String? lastSeenAtValue = lastSeenAt,
        bool includeLastSeenAt = true,
        bool includeSeenUserId = true,
        List<String> userIds = const [_affectedId],
      }) {
        return {
          'entity': 'room_seen_peer',
          'id': beaconId,
          'event': 'update',
          'actor_user_id': _actorId,
          'user_ids': userIds,
          if (includeSeenUserId) 'seen_user_id': seenUserId,
          if (includeLastSeenAt) 'last_seen_at': lastSeenAtValue,
        };
      }

      test('forwards seen_user_id and last_seen_at extras', () async {
        final dependencies = _Dependencies();
        final handler = _EntityChangeHarness(Env(), dependencies);
        final session = _RecordingSession();
        await dependencies.authenticate(handler, session, _affectedId);
        session.sent.clear();

        await handler.fanOutEntityChange(roomSeenPeerNotification());

        expect(session.sent, hasLength(1));
        final payload =
            (jsonDecode(session.sent.single! as String) as Map)['payload']
                as Map;
        expect(payload['seen_user_id'], seenUserId);
        expect(payload['last_seen_at'], lastSeenAt);
      });

      test('drops frame and logs when last_seen_at is missing', () async {
        final records = <LogRecord>[];
        Logger('EntityChangeHarness').onRecord.listen(records.add);
        final dependencies = _Dependencies();
        final handler = _EntityChangeHarness(Env(), dependencies);
        final session = _RecordingSession();
        await dependencies.authenticate(handler, session, _affectedId);
        session.sent.clear();

        await handler.fanOutEntityChange(
          roomSeenPeerNotification(includeLastSeenAt: false),
        );

        expect(session.sent, isEmpty);
        expect(
          records.where(
            (record) =>
                record.message.contains('realtime_event=malformed_payload') &&
                record.message.contains('reason=room_seen_peer'),
          ),
          hasLength(1),
        );
      });

      test('drops frame and logs when last_seen_at is unparsable', () async {
        final records = <LogRecord>[];
        Logger('EntityChangeHarness').onRecord.listen(records.add);
        final dependencies = _Dependencies();
        final handler = _EntityChangeHarness(Env(), dependencies);
        final session = _RecordingSession();
        await dependencies.authenticate(handler, session, _affectedId);
        session.sent.clear();

        await handler.fanOutEntityChange(
          roomSeenPeerNotification(lastSeenAtValue: 'not-a-timestamp'),
        );

        expect(session.sent, isEmpty);
        expect(
          records.where(
            (record) =>
                record.message.contains('realtime_event=malformed_payload') &&
                record.message.contains('reason=room_seen_peer'),
          ),
          hasLength(1),
        );
      });

      test(
        'skips actor echo when disabled but delivers extras to peer recipient',
        () async {
          final dependencies = _Dependencies();
          final handler = _EntityChangeHarness(
            Env(realtimeActorEchoEnabled: false),
            dependencies,
          );
          final actor = _RecordingSession();
          final peer = _RecordingSession();
          await dependencies.authenticate(handler, actor, _actorId);
          await dependencies.authenticate(handler, peer, _affectedId);
          actor.sent.clear();
          peer.sent.clear();

          await handler.fanOutEntityChange(
            roomSeenPeerNotification(userIds: [_actorId, _affectedId]),
          );

          expect(actor.sent, isEmpty);
          expect(peer.sent, hasLength(1));
          final payload =
              (jsonDecode(peer.sent.single! as String) as Map)['payload']
                  as Map;
          expect(payload['seen_user_id'], seenUserId);
          expect(payload['last_seen_at'], lastSeenAt);
        },
      );

      test('room_message does not forward seen_user_id extra', () async {
        final dependencies = _Dependencies();
        final handler = _EntityChangeHarness(Env(), dependencies);
        final session = _RecordingSession();
        await dependencies.authenticate(handler, session, _affectedId);
        session.sent.clear();

        await handler.fanOutEntityChange({
          'entity': 'room_message',
          'id': 'Bpaint0005',
          'event': 'update',
          'message_id': 'Rpaint0005',
          'seen_user_id': seenUserId,
          'user_ids': [_affectedId],
        });

        expect(session.sent, hasLength(1));
        final payload =
            (jsonDecode(session.sent.single! as String) as Map)['payload']
                as Map;
        expect(payload.containsKey('seen_user_id'), isFalse);
      });
    });

    // Issue #178 part 2: m0198 fans `people_seen` out to active offerers with
    // the author/steward People watermark in `last_seen_at` (no
    // `seen_user_id`). The client needs it to flip "not seen" to "seen" in
    // place, so the relay must forward it.
    group('people_seen fan-out extras', () {
      const beaconId = 'Bpeopleseen01';
      const lastSeenAt = '2026-06-15T12:05:00.000Z';

      test('forwards last_seen_at without requiring seen_user_id', () async {
        final dependencies = _Dependencies();
        final handler = _EntityChangeHarness(Env(), dependencies);
        final session = _RecordingSession();
        await dependencies.authenticate(handler, session, _affectedId);
        session.sent.clear();

        await handler.fanOutEntityChange({
          'entity': 'people_seen',
          'id': beaconId,
          'event': 'update',
          'actor_user_id': _actorId,
          'user_ids': [_affectedId],
          'last_seen_at': lastSeenAt,
        });

        expect(session.sent, hasLength(1));
        final payload =
            (jsonDecode(session.sent.single! as String) as Map)['payload']
                as Map;
        expect(payload['entity'], 'people_seen');
        expect(payload['id'], beaconId);
        expect(payload['last_seen_at'], lastSeenAt);
        expect(payload.containsKey('seen_user_id'), isFalse);
      });

      test('does not forward a stray seen_user_id', () async {
        final dependencies = _Dependencies();
        final handler = _EntityChangeHarness(Env(), dependencies);
        final session = _RecordingSession();
        await dependencies.authenticate(handler, session, _affectedId);
        session.sent.clear();

        await handler.fanOutEntityChange({
          'entity': 'people_seen',
          'id': beaconId,
          'event': 'update',
          'actor_user_id': _actorId,
          'user_ids': [_affectedId],
          'seen_user_id': 'Ugggggggggggg',
          'last_seen_at': lastSeenAt,
        });

        expect(session.sent, hasLength(1));
        final payload =
            (jsonDecode(session.sent.single! as String) as Map)['payload']
                as Map;
        expect(payload['last_seen_at'], lastSeenAt);
        expect(payload.containsKey('seen_user_id'), isFalse);
      });

      for (final entry in <String, Map<String, dynamic>>{
        'missing': {},
        'unparsable': {'last_seen_at': 'not-a-timestamp'},
        'non-string': {'last_seen_at': 12345},
      }.entries) {
        test(
          'drops frame and logs when last_seen_at is ${entry.key}',
          () async {
            final records = <LogRecord>[];
            Logger('EntityChangeHarness').onRecord.listen(records.add);
            final dependencies = _Dependencies();
            final handler = _EntityChangeHarness(Env(), dependencies);
            final session = _RecordingSession();
            await dependencies.authenticate(handler, session, _affectedId);
            session.sent.clear();

            await handler.fanOutEntityChange({
              'entity': 'people_seen',
              'id': beaconId,
              'event': 'update',
              'actor_user_id': _actorId,
              'user_ids': [_affectedId],
              ...entry.value,
            });

            expect(session.sent, isEmpty);
            expect(
              records.where(
                (record) =>
                    record.message.contains(
                      'realtime_event=malformed_payload',
                    ) &&
                    record.message.contains('reason=people_seen'),
              ),
              hasLength(1),
            );
          },
        );
      }
    });

    // #654: a next-step edit tags its `beacon` hint with `room_state` so open
    // rooms refetch their room state only for that, not every request update.
    group('beacon room_state flag', () {
      const beaconId = 'Broomstate001';

      Future<Map<dynamic, dynamic>> relay(Map<String, dynamic> extra) async {
        final dependencies = _Dependencies();
        final handler = _EntityChangeHarness(Env(), dependencies);
        final session = _RecordingSession();
        await dependencies.authenticate(handler, session, _affectedId);
        session.sent.clear();

        await handler.fanOutEntityChange({
          'entity': 'beacon',
          'id': beaconId,
          'event': 'update',
          'actor_user_id': _actorId,
          'user_ids': [_affectedId],
          ...extra,
        });

        expect(session.sent, hasLength(1));
        return (jsonDecode(session.sent.single! as String) as Map)['payload']
            as Map;
      }

      test('forwards room_state when the hint carries it', () async {
        final payload = await relay({'room_state': true});
        expect(payload['entity'], 'beacon');
        expect(payload['room_state'], isTrue);
      });

      test('a plain beacon update carries no room_state', () async {
        final payload = await relay({});
        expect(payload.containsKey('room_state'), isFalse);
      });

      test('a non-true room_state is not forwarded', () async {
        final payload = await relay({'room_state': 'yes'});
        expect(payload.containsKey('room_state'), isFalse);
      });
    });

    group('constellation_anchor fan-out extras', () {
      const viewerId = _affectedId;

      Map<String, dynamic> anchorNotification(Map<String, dynamic> extras) => {
        'entity': 'constellation_anchor',
        'id': viewerId,
        'event': 'update',
        'actor_user_id': viewerId,
        'user_ids': [viewerId],
        ...extras,
      };

      test('forwards a decimal revision string', () async {
        final dependencies = _Dependencies();
        final handler = _EntityChangeHarness(Env(), dependencies);
        final session = _RecordingSession();
        await dependencies.authenticate(handler, session, viewerId);
        session.sent.clear();

        await handler.fanOutEntityChange(
          anchorNotification({'revision': '9223372036854775807'}),
        );

        expect(session.sent, hasLength(1));
        final payload =
            (jsonDecode(session.sent.single! as String) as Map)['payload']
                as Map;
        expect(payload['entity'], 'constellation_anchor');
        expect(payload['id'], viewerId);
        expect(payload['revision'], '9223372036854775807');
      });

      test('forwards revision zero', () async {
        final dependencies = _Dependencies();
        final handler = _EntityChangeHarness(Env(), dependencies);
        final session = _RecordingSession();
        await dependencies.authenticate(handler, session, viewerId);
        session.sent.clear();

        await handler.fanOutEntityChange(anchorNotification({'revision': '0'}));

        expect(session.sent, hasLength(1));
        final payload =
            (jsonDecode(session.sent.single! as String) as Map)['payload']
                as Map;
        expect(payload['revision'], '0');
      });

      test('does not require or forward seen timestamps', () async {
        final dependencies = _Dependencies();
        final handler = _EntityChangeHarness(Env(), dependencies);
        final session = _RecordingSession();
        await dependencies.authenticate(handler, session, viewerId);
        session.sent.clear();

        await handler.fanOutEntityChange(
          anchorNotification({
            'revision': '12',
            'last_seen_at': '2026-06-15T12:00:00.000Z',
            'seen_user_id': 'Ugggggggggggg',
          }),
        );

        expect(session.sent, hasLength(1));
        final payload =
            (jsonDecode(session.sent.single! as String) as Map)['payload']
                as Map;
        expect(payload['revision'], '12');
        expect(payload.containsKey('last_seen_at'), isFalse);
        expect(payload.containsKey('seen_user_id'), isFalse);
      });

      for (final entry in <String, Map<String, dynamic>>{
        'missing': {},
        'null': {'revision': null},
        'empty': {'revision': ''},
        'non-numeric': {'revision': 'abc'},
        'negative': {'revision': '-1'},
        'fractional': {'revision': '1.5'},
        'padded with whitespace': {'revision': ' 7 '},
        'a JSON number': {'revision': 7},
      }.entries) {
        test('drops frame and logs when revision is ${entry.key}', () async {
          final records = <LogRecord>[];
          Logger('EntityChangeHarness').onRecord.listen(records.add);
          final dependencies = _Dependencies();
          final handler = _EntityChangeHarness(Env(), dependencies);
          final session = _RecordingSession();
          await dependencies.authenticate(handler, session, viewerId);
          session.sent.clear();

          await handler.fanOutEntityChange(anchorNotification(entry.value));

          expect(session.sent, isEmpty);
          expect(
            records.where(
              (record) =>
                  record.message.contains('realtime_event=malformed_payload') &&
                  record.message.contains('reason=constellation_anchor'),
            ),
            hasLength(1),
          );
        });
      }
    });

    group('constellation_field fan-out', () {
      test('forwards a payload-free hint to every listed viewer', () async {
        final dependencies = _Dependencies();
        final handler = _EntityChangeHarness(Env(), dependencies);
        final first = _RecordingSession();
        final second = _RecordingSession();
        final unlisted = _RecordingSession();
        await dependencies.authenticate(handler, first, _firstId);
        await dependencies.authenticate(handler, second, _secondId);
        await dependencies.authenticate(handler, unlisted, _unauthorizedId);
        for (final s in [first, second, unlisted]) {
          s.sent.clear();
        }

        await handler.fanOutEntityChange({
          'entity': 'constellation_field',
          'id': 'global',
          'event': 'update',
          'user_ids': [_firstId, _secondId],
        });

        expect(first.sent, hasLength(1));
        expect(second.sent, hasLength(1));
        expect(unlisted.sent, isEmpty);
        final payload =
            (jsonDecode(first.sent.single! as String) as Map)['payload'] as Map;
        expect(payload['entity'], 'constellation_field');
        expect(payload['id'], 'global');
        expect(payload['event'], 'update');
        expect(payload.containsKey('revision'), isFalse);
        expect(payload.containsKey('last_seen_at'), isFalse);
        expect(payload.containsKey('seen_user_id'), isFalse);
      });

      test('does not validate or forward a stray revision', () async {
        final dependencies = _Dependencies();
        final handler = _EntityChangeHarness(Env(), dependencies);
        final session = _RecordingSession();
        await dependencies.authenticate(handler, session, _affectedId);
        session.sent.clear();

        await handler.fanOutEntityChange({
          'entity': 'constellation_field',
          'id': 'global',
          'event': 'update',
          'user_ids': [_affectedId],
          'revision': 'not-a-revision',
        });

        expect(session.sent, hasLength(1));
        final payload =
            (jsonDecode(session.sent.single! as String) as Map)['payload']
                as Map;
        expect(payload.containsKey('revision'), isFalse);
      });
    });
  });
  group('global constellation field broadcast', () {
    late _Dependencies dependencies;
    late _FakePgNotificationConnector connector;
    late WebsocketRouterBase router;

    // Exercise the real default 30-second window without adding a new clock
    // seam to implementation code. Allow one second for timer scheduling.
    const broadcastDeadline = Duration(seconds: 31);
    const marker = {
      'entity': 'constellation_field',
      'id': 'global',
      'event': 'update',
      'user_ids': <String>[],
    };

    setUp(() async {
      dependencies = _Dependencies();
      connector = _FakePgNotificationConnector();
      final notifications = await PgNotificationService.createForTesting(
        Env.test(),
        connector,
      );
      router = WebsocketRouterBase(
        Env.test(),
        Logger('GlobalConstellationFieldBroadcastTest'),
        dependencies.authCase,
        dependencies.userPresenceCase,
        dependencies.friendshipLookup,
        dependencies.coParticipantLookup,
        dependencies.roomMessageSnapshotLookup,
        dependencies.qaRealtimeSocketGate,
        notifications,
      );
      addTearDown(() async {
        for (final session in router.authenticatedSessions) {
          router.removeSession(session);
        }
        await router.dispose();
        await notifications.dispose();
      });
    });

    test(
      '100 markers in one window deliver one hint to every authenticated socket',
      () async {
        final firstTab = _RecordingSession();
        final secondTab = _RecordingSession();
        final otherViewer = _RecordingSession();
        final unauthenticated = _RecordingSession();
        await dependencies.authenticate(router, firstTab, _firstId);
        await dependencies.authenticate(router, secondTab, _firstId);
        await dependencies.authenticate(router, otherViewer, _secondId);
        final authenticated = [firstTab, secondTab, otherViewer];
        for (final session in authenticated) {
          session.sent.clear();
        }
        // Leave this socket connected to the router without authenticating it.
        await router.onPing(unauthenticated, const {'type': 'ping'});

        for (var i = 0; i < 100; i++) {
          connector.publish(jsonEncode(marker));
        }
        await Future<void>.delayed(broadcastDeadline);

        for (final session in authenticated) {
          expect(
            session.sent,
            hasLength(1),
            reason:
                '100 global markers must coalesce into one broadcast, '
                'including every tab of the same viewer',
          );
          final frame = jsonDecode(session.sent.single! as String) as Map;
          expect(frame['type'], 'subscription');
          expect(frame['path'], 'entity_changes');
          expect(frame['payload'], {
            'entity': 'constellation_field',
            'id': 'global',
            'event': 'update',
            'actor_user_id': null,
          });
        }
        expect(unauthenticated.sent, isEmpty);
      },
      timeout: const Timeout(Duration(minutes: 1)),
      tags: ['timing'],
    );

    test(
      'broadcast to 1000 sockets yields to an event-loop timer between batches',
      () async {
        var delivered = 0;
        int? deliveredAtYield;
        final sessions = List.generate(1000, (_) => _BatchRecordingSession());
        for (final session in sessions) {
          await dependencies.authenticate(router, session, _firstId);
          session.sent.clear();
          session.onSend = () {
            delivered++;
            if (delivered == 1) {
              Timer.run(() => deliveredAtYield = delivered);
            }
          };
        }

        connector.publish(jsonEncode(marker));
        await Future<void>.delayed(broadcastDeadline);

        expect(delivered, sessions.length);
        for (final session in sessions) {
          expect(session.sent, hasLength(1));
        }
        expect(
          deliveredAtYield,
          allOf(isNotNull, greaterThan(0), lessThan(sessions.length)),
          reason:
              'An event-loop timer queued by the first send must run before '
              'the final socket receives the hint',
        );
      },
      timeout: const Timeout(Duration(minutes: 2)),
      tags: ['timing'],
    );
  });
}

final class _BatchRecordingSession extends _RecordingSession {
  void Function()? onSend;

  @override
  void send(Object? data) {
    super.send(data);
    onSend?.call();
  }
}

Future<void> _waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 1),
}) async {
  final deadline = DateTime.timestamp().add(timeout);
  while (!condition()) {
    if (DateTime.timestamp().isAfter(deadline)) {
      fail('Condition was not met within $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

final class _Dependencies {
  _Dependencies() {
    final logger = Logger('WebsocketRealtimeProtocolTest');
    authCase = AuthCase(
      MockUserRepositoryPort(),
      MockInvitationRepositoryPort(),
      env: env,
      logger: logger,
    );
    userPresenceCase = UserPresenceCase(
      MockUserPresenceRepositoryPort(),
      env: env,
      logger: logger,
    );
  }

  final env = Env.test();
  late final AuthCase authCase;
  late final UserPresenceCase userPresenceCase;
  final qaRealtimeSocketGate = QaRealtimeSocketGate();
  final friendshipLookup = MockVoteUserFriendshipLookupPort();
  final coParticipantLookup = MockBeaconRoomCoParticipantLookupPort();
  final roomMessageSnapshotLookup = MockRoomMessageSnapshotLookupPort();

  Future<void> authenticate(
    WebsocketSessionHandlerBase handler,
    WebSocketSession session,
    String userId,
  ) async {
    final token = authCase.issueAccessToken(userId).rawToken;
    await handler.onAuth(session, {
      'intent': AuthRequestIntent.cnameSignIn,
      'client_version': kDefaultMinClientVersion,
      'token': token,
    });
  }
}

final class _EntityChangeHarness extends WebsocketSessionHandlerBase
    with WebsocketPathEntityChanges {
  _EntityChangeHarness(
    Env env,
    _Dependencies dependencies, {
    RoomMessageSnapshotLookupPort? roomMessageSnapshotLookup,
  }) : super(
         env,
         Logger('EntityChangeHarness'),
         dependencies.authCase,
         dependencies.userPresenceCase,
         dependencies.friendshipLookup,
         dependencies.coParticipantLookup,
         roomMessageSnapshotLookup ?? dependencies.roomMessageSnapshotLookup,
         dependencies.qaRealtimeSocketGate,
       );
}

final class _RecordingSession extends WebSocketSession {
  final sent = <Object?>[];

  @override
  void send(Object? data) => sent.add(data);
}

final class _FakePgNotificationConnector implements PgNotificationConnector {
  final connections = <_FakePgNotificationConnection>[];

  void publish(String payload) {
    for (final connection in connections.where(
      (connection) => !connection.closed,
    )) {
      connection.add(payload);
    }
  }

  @override
  Future<PgNotificationConnection> open(
    Endpoint endpoint, {
    required ConnectionSettings settings,
  }) async {
    final connection = _FakePgNotificationConnection();
    connections.add(connection);
    return connection;
  }
}

final class _FakePgNotificationConnection implements PgNotificationConnection {
  final _controller = StreamController<String>.broadcast();
  bool closed = false;

  @override
  Stream<String> channel(String name) => _controller.stream;

  void add(String payload) => _controller.add(payload);

  Future<void> failAndClose() async {
    closed = true;
    _controller.addError(StateError('connection lost'));
    await _controller.close();
  }

  @override
  Future<void> listen(String channel) async {}

  @override
  Future<void> notify(String channel, String payload) async {}

  @override
  Future<void> close() async {
    closed = true;
  }
}
