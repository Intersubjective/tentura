import 'dart:convert';

import 'package:logging/logging.dart';
import 'package:shelf_plus/shelf_plus.dart' show WebSocketSession;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/auth_request_intent.dart';
import 'package:tentura_server/api/controllers/websocket/session/qa_realtime_socket_gate.dart';
import 'package:tentura_server/api/controllers/websocket_controller.dart';
import 'package:tentura_server/data/repository/beacon_room_co_participant_lookup.dart';
import 'package:tentura_server/data/repository/vote_user_friendship_lookup.dart';
import 'package:tentura_server/data/service/pg_notification_service.dart';
import 'package:tentura_server/domain/port/beacon_room_co_participant_lookup_port.dart';
import 'package:tentura_server/domain/port/user_presence_repository_port.dart';
import 'package:tentura_server/domain/port/vote_user_friendship_lookup_port.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/user_presence_case.dart';
import 'package:tentura_server/env.dart';

import '../../../support/presence_pg_fixture.dart';
import 'websocket_realtime_protocol_test.mocks.dart';

typedef PresenceEvent = (String, String, DateTime);

Future<PresenceSocket> watchFromPg(PresencePgFixture pg) => PresenceSocket.open(
  viewer,
  pg.repository,
  VoteUserFriendshipLookup(pg.db),
  BeaconRoomCoParticipantLookup(pg.db),
);

final class PresenceSocket extends WebSocketSession {
  PresenceSocket._(this.worker);
  final WebSocketController worker;
  final _frames = <Object?>[];

  static Future<PresenceSocket> open(
    String viewerId,
    UserPresenceRepositoryPort presence,
    VoteUserFriendshipLookupPort friends,
    BeaconRoomCoParticipantLookupPort chat,
  ) async {
    final env = Env.test();
    final logger = Logger('PresenceSocket');
    final auth = AuthCase(
      MockUserRepositoryPort(),
      MockInvitationRepositoryPort(),
      env: env,
      logger: logger,
    );
    final worker = WebSocketController(
      env,
      logger,
      auth,
      UserPresenceCase(presence, env: env, logger: logger),
      friends,
      chat,
      MockRoomMessageSnapshotLookupPort(),
      QaRealtimeSocketGate(),
      _Disconnected(),
    );
    addTearDown(worker.dispose);
    return _connect(worker, viewerId);
  }

  Future<PresenceSocket> connectViewer(String viewerId) =>
      _connect(worker, viewerId);

  static Future<PresenceSocket> _connect(
    WebSocketController worker,
    String viewerId,
  ) async {
    final socket = PresenceSocket._(worker);
    addTearDown(() {
      worker.removeSession(socket);
    });
    await worker.onAuth(socket, {
      'intent': AuthRequestIntent.cnameSignIn,
      'client_version': kDefaultMinClientVersion,
      'token': worker.authCase.issueAccessToken(viewerId).rawToken,
    });
    socket._frames.clear();
    return socket;
  }

  @override
  void send(Object? data) => _frames.add(jsonDecode(data! as String));

  Future<List<PresenceEvent>> watch(List<String> ids) async {
    await worker.onTextMessage(
      this,
      jsonEncode({
        'type': 'subscription',
        'path': 'user_presence',
        'payload': {
          'intent': 'watch_updates',
          'params': {'peer_ids': ids},
        },
      }),
    );
    return takeEvents();
  }

  Future<List<PresenceEvent>> goOffline(String id) async {
    await worker.userPresenceCase.setStatus(
      userId: id,
      status: UserPresenceStatus.offline,
    );
    await worker.broadcastPresenceForUser(id);
    return takeEvents();
  }

  /// Silence means no frame at all, not an empty payload or an error.
  List<PresenceEvent> takeEvents() {
    if (_frames.isEmpty) return [];
    expect(_frames, hasLength(1));
    return _decode(_frames.removeLast());
  }

  /// Overlapping broadcasts can leave several frames in arrival order.
  List<PresenceEvent> takeAllEvents() {
    final events = _frames.expand(_decode).toList();
    _frames.clear();
    return events;
  }

  List<PresenceEvent> _decode(Object? frame) {
    if (frame case {
      'type': 'subscription',
      'path': 'user_presence',
      'payload': {
        'intent': 'watch_updates',
        'events': final List<dynamic> events,
      },
    }) {
      expect(events, isNotEmpty);
      return [
        for (final e in events.cast<Map<String, dynamic>>())
          (
            e['user_id'] as String,
            e['status'] as String,
            DateTime.parse(e['last_seen_at'] as String).toUtc(),
          ),
      ];
    }
    fail('Unexpected websocket response: $frame');
  }
}

/// Exercise the awaited local broadcast fallback so a negative assertion
/// cannot race the listener. The multi-worker suite exercises actual NOTIFYs.
final class _Disconnected implements PgNotificationService {
  @override
  Stream<String> get entityChangeNotifications => const Stream.empty();
  @override
  Stream<String> get presenceNotifications => const Stream.empty();
  @override
  Stream<String> get roomTypingNotifications => const Stream.empty();
  @override
  Stream<PgNotificationRecovery> get recoveryNotifications =>
      const Stream.empty();
  @override
  Future<void> notify(String channel, String payload) =>
      throw StateError('Disconnected');
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
