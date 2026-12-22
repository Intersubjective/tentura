import 'dart:async';
import 'dart:convert';

import 'package:logging/logging.dart';
import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart' show WebSocketSession;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/auth_request_intent.dart';

import 'package:tentura_server/api/controllers/websocket/session/qa_realtime_socket_gate.dart';
import 'package:tentura_server/api/controllers/websocket_controller.dart';
import 'package:tentura_server/data/service/pg_notification_connection.dart';
import 'package:tentura_server/data/service/pg_notification_service.dart';
import 'package:tentura_server/domain/port/beacon_room_co_participant_lookup_port.dart';
import 'package:tentura_server/domain/port/vote_user_friendship_lookup_port.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/user_presence_case.dart';
import 'package:tentura_server/env.dart';

import '../../../support/in_memory_presence_repository.dart';
import 'websocket_realtime_protocol_test.mocks.dart';

const _aliceId = 'Ua11ce0000001';
const _bobId = 'Ub0b000000001';

/// The offline grace period the test workers use instead of the 3 s default.
const _testGrace = Duration(milliseconds: 30);

/// #533: the server runs one web worker per isolate behind a shared port, so
/// a watcher and the person they watch are often on different workers. A
/// presence change has to reach watchers on every worker, the way Postgres
/// LISTEN/NOTIFY already carries entity changes between them.
///
/// Tests that sleep past the grace period to show something did NOT happen,
/// or that order a close against the grace timer, are tagged `timing`: the
/// workers' setup and sign-in never complete under `fakeAsync` (tried
/// 2026-12-16), so these stay on the real clock.
void main() {
  group('presence fan-out across web workers (#533)', () {
    late _Cluster cluster;

    setUp(() async {
      cluster = _Cluster();
      addTearDown(cluster.dispose);
    });

    test(
      'one presence change to 50 watchers costs one presence read and no visibility query',
      () async {
        final worker = await cluster.worker();
        // A second listener receives the very same notification, but has
        // neither watchers nor a local socket of the person being announced.
        final idlePresence = InMemoryPresenceRepository.sharing(
          cluster.presence,
        );
        final idle = await cluster.worker(repository: idlePresence);
        const ids = [_bobId, 'Uc00000000001'];
        for (final id in ids) {
          await cluster.presence.update(id, status: UserPresenceStatus.online);
        }
        final sockets = [
          for (var n = 0; n < 50; n++) await cluster.watch(worker, ids),
        ];
        // Drain the in-memory bus's sign-in microtasks before measuring.
        await Future<void>.delayed(Duration.zero);
        final snapshotSingles = cluster.presence.singleReads
            .where(ids.contains)
            .length;
        final snapshots = cluster.presence.batches
            .where((b) => b.any(ids.contains))
            .toList();
        cluster.presence.resetReads();
        idlePresence.resetReads();
        cluster.lookup.calls = 0;
        await cluster.presence.update(
          _bobId,
          status: UserPresenceStatus.offline,
        );
        await idle.broadcastPresenceForUser(_bobId);
        await _waitUntil(() => sockets.every((s) => s.sent.isNotEmpty));
        for (final socket in sockets) {
          expect(socket.sent, hasLength(1));
          expect(_presenceEvents(socket), [(_bobId, 'offline')]);
        }
        expect(idlePresence.readCount, 0, reason: 'no local watcher or socket');
        expect(
          cluster.presence.readCount,
          1,
          reason: 'one read for 50 watchers',
        );
        expect(
          [
            ...cluster.presence.singleReads,
            ...cluster.presence.batches.expand((b) => b),
          ],
          [_bobId],
        );
        expect(cluster.lookup.calls, 0);
        expect(
          snapshotSingles,
          0,
          reason: 'a snapshot must not read each peer separately',
        );
        expect(snapshots, hasLength(sockets.length));
        expect(snapshots, everyElement(unorderedEquals(ids)));
      },
    );

    test(
      'listener recovery reads 200 overlapping watched peers once in one batch',
      () async {
        final worker = await cluster.worker();
        final peers = [
          for (var n = 0; n < 200; n++)
            'Uc${n.toRadixString(16).padLeft(11, '0')}',
        ];
        for (final id in peers) {
          await cluster.presence.update(id, status: UserPresenceStatus.online);
        }
        final watches = <_RecordingSession, List<String>>{};
        for (final ids in [peers.take(130).toList(), peers.sublist(100)]) {
          watches[await cluster.watch(worker, ids)] = ids;
        }
        await Future<void>.delayed(Duration.zero);
        cluster.presence.resetReads();
        cluster.lookup.calls = 0;
        cluster.bus.connections.first.failAndClose();
        // Changes while disconnected do not generate any NOTIFYs. Vary the
        // current status to catch replay of a single value for every peer.
        for (final (index, id) in peers.indexed) {
          cluster.presence.statuses[id] = index.isEven
              ? UserPresenceStatus.inactive
              : UserPresenceStatus.offline;
        }
        await _waitUntil(
          () => watches.entries.every(
            (e) => _presenceEvents(e.key).length >= e.value.length,
          ),
        );
        for (final entry in watches.entries) {
          expect(
            _presenceEvents(entry.key),
            unorderedEquals([
              for (final id in entry.value)
                (id, cluster.presence.statuses[id]!.name),
            ]),
          );
        }
        final singles = cluster.presence.singleReads.where(peers.contains);
        expect(
          singles.length,
          0,
          reason: 'watched peers must not be re-read individually',
        );
        final batches = cluster.presence.batches.where(
          (batch) => batch.any(peers.contains),
        );
        expect(batches, hasLength(1));
        expect(batches.single.where(peers.contains), unorderedEquals(peers));
        expect(cluster.lookup.calls, 0);
      },
    );

    test(
      'a person opening the request on another worker lights the dot for a '
      'watcher on this worker',
      () async {
        final first = await cluster.worker();
        final second = await cluster.worker();
        final alice = _RecordingSession();
        await cluster.authenticate(first, alice, _aliceId);
        await first.sendPresenceSnapshotForPeers(alice, [_bobId]);
        alice.sent.clear();

        final bob = _RecordingSession();
        await cluster.authenticate(second, bob, _bobId);

        await _waitUntil(() => _lastStatusFor(alice, _bobId) != null);
        expect(_lastStatusFor(alice, _bobId), 'online');
      },
    );

    test(
      'a person closing their only tab on another worker clears the dot for '
      'a watcher on this worker',
      () async {
        final first = await cluster.worker();
        final second = await cluster.worker();
        final alice = _RecordingSession();
        final bob = _RecordingSession();
        await cluster.authenticate(first, alice, _aliceId);
        await cluster.authenticate(second, bob, _bobId);
        await first.sendPresenceSnapshotForPeers(alice, [_bobId]);
        expect(_lastStatusFor(alice, _bobId), 'online');
        alice.sent.clear();

        second.handler().onClose!(bob);

        // Wait for "offline" itself: Bob's sign-in "online" fan-out can still
        // reach Alice after the clear above, so "any frame" is not enough.
        await _waitUntil(() => _lastStatusFor(alice, _bobId) == 'offline');
        expect(cluster.presence.statuses[_bobId], UserPresenceStatus.offline);
      },
    );

    test(
      'closing an old tab after a new tab opened on another worker leaves '
      'the person online',
      () async {
        final first = await cluster.worker();
        final second = await cluster.worker();
        final alice = _RecordingSession();
        final oldTab = _RecordingSession();
        final newTab = _RecordingSession();
        await cluster.authenticate(first, alice, _aliceId);
        await cluster.authenticate(first, oldTab, _bobId);
        await first.sendPresenceSnapshotForPeers(alice, [_bobId]);
        await cluster.authenticate(second, newTab, _bobId);
        alice.sent.clear();

        first.handler().onClose!(oldTab);

        // Past the grace period, when "offline" would have been stored.
        await Future<void>.delayed(_testGrace * 4);
        expect(cluster.presence.statuses[_bobId], UserPresenceStatus.online);
        expect(_statusesFor(alice, _bobId), isNot(contains('offline')));
      },
      tags: ['timing'],
    );

    test(
      'a new tab opening on another worker while the old tab closes never '
      'shows the person offline',
      () async {
        final first = await cluster.worker();
        final second = await cluster.worker();
        final alice = _RecordingSession();
        final oldTab = _RecordingSession();
        await cluster.authenticate(first, alice, _aliceId);
        await cluster.authenticate(first, oldTab, _bobId);
        await first.sendPresenceSnapshotForPeers(alice, [_bobId]);
        alice.sent.clear();

        // A reload: the old socket closes, the new one lands on another
        // worker a moment later.
        first.handler().onClose!(oldTab);
        await Future<void>.delayed(const Duration(milliseconds: 5));
        await cluster.authenticate(second, _RecordingSession(), _bobId);

        await Future<void>.delayed(_testGrace * 4);
        expect(cluster.presence.statuses[_bobId], UserPresenceStatus.online);
        expect(_statusesFor(alice, _bobId), isNot(contains('offline')));
      },
      tags: ['timing'],
    );

    test(
      'an "online" repair that lands after the socket closed does not leave '
      'the person stuck online',
      () async {
        final worker = await cluster.worker();
        final alice = _RecordingSession();
        final bob = _RecordingSession();
        await cluster.authenticate(worker, alice, _aliceId);
        await cluster.authenticate(worker, bob, _bobId);
        await worker.sendPresenceSnapshotForPeers(alice, [_bobId]);
        alice.sent.clear();

        // Another worker stored "offline" while this one holds Bob's socket,
        // so this worker repairs it; the repair's write is slow to land.
        cluster.presence.statuses[_bobId] = UserPresenceStatus.offline;
        final release = cluster.presence.holdNextWrite(
          UserPresenceStatus.online,
        );
        unawaited(worker.fanOutPresenceLocally(_bobId));
        await _waitUntil(() => cluster.presence.heldWrites == 1);

        // Bob's socket closes while the "online" write is in flight.
        worker.handler().onClose!(bob);
        await Future<void>.delayed(_testGrace * 3);
        release.complete();
        await _waitUntil(() => cluster.presence.heldWrites == 0);
        await Future<void>.delayed(_testGrace * 3);

        expect(cluster.presence.statuses[_bobId], UserPresenceStatus.offline);
        expect(_lastStatusFor(alice, _bobId), 'offline');
      },
      tags: ['timing'],
    );

    test(
      'presence missed while the LISTEN connection was down reaches watchers '
      'after it recovers',
      () async {
        final first = await cluster.worker(
          reconnectDelay: const Duration(milliseconds: 100),
        );
        final second = await cluster.worker();
        final alice = _RecordingSession();
        final bob = _RecordingSession();
        await cluster.authenticate(first, alice, _aliceId);
        await cluster.authenticate(second, bob, _bobId);
        await first.sendPresenceSnapshotForPeers(alice, [_bobId]);
        expect(_lastStatusFor(alice, _bobId), 'online');
        alice.sent.clear();

        // The first worker's LISTEN connection drops; Bob leaves meanwhile.
        cluster.bus.connections.first.failAndClose();
        second.handler().onClose!(bob);

        // Wait for "offline" itself: Bob's sign-in "online" fan-out can still
        // reach Alice after the clear above, so "any frame" is not enough.
        await _waitUntil(() => _lastStatusFor(alice, _bobId) == 'offline');
        expect(cluster.presence.statuses[_bobId], UserPresenceStatus.offline);
      },
    );

    test(
      'closing one of two tabs on the same worker does not show the person '
      'offline',
      () async {
        final worker = await cluster.worker();
        final alice = _RecordingSession();
        final firstTab = _RecordingSession();
        final secondTab = _RecordingSession();
        await cluster.authenticate(worker, alice, _aliceId);
        await cluster.authenticate(worker, firstTab, _bobId);
        await cluster.authenticate(worker, secondTab, _bobId);
        await worker.sendPresenceSnapshotForPeers(alice, [_bobId]);
        alice.sent.clear();

        worker.handler().onClose!(firstTab);
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(cluster.presence.statuses[_bobId], UserPresenceStatus.online);
        expect(_lastStatusFor(alice, _bobId), anyOf(isNull, 'online'));
      },
      tags: ['timing'],
    );
  });
}

List<(String, String)> _presenceEvents(_RecordingSession session) => [
  for (final raw in session.sent)
    if (jsonDecode(raw! as String) case {
      'type': 'subscription',
      'path': 'user_presence',
      'payload': {
        'intent': 'watch_updates',
        'events': final List<dynamic> events,
      },
    })
      for (final e in events.cast<Map<String, dynamic>>())
        (e['user_id'] as String, e['status'] as String),
];

/// The status of the last presence event for [userId] that [session] got.
String? _lastStatusFor(_RecordingSession session, String userId) {
  final statuses = _statusesFor(session, userId);
  return statuses.isEmpty ? null : statuses.last;
}

/// Every presence status for [userId] that [session] got, in order.
List<String> _statusesFor(_RecordingSession session, String userId) => [
  for (final raw in session.sent)
    if (jsonDecode(raw! as String) case {
      'path': 'user_presence',
      'payload': {'events': final List<dynamic> events},
    })
      for (final e in events.cast<Map<String, dynamic>>())
        if (e['user_id'] == userId) e['status'] as String,
];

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

/// Several web workers sharing one database and one NOTIFY bus.
final class _Cluster {
  final env = Env.test();
  final logger = Logger('PresenceCrossWorkerFanoutTest');
  final presence = InMemoryPresenceRepository();
  final bus = _NotifyBus();
  final lookup = _EveryoneIsAFriend();
  late final authCase = AuthCase(
    MockUserRepositoryPort(),
    MockInvitationRepositoryPort(),
    env: env,
    logger: logger,
  );
  final _workers = <WebSocketController>[];
  final _services = <PgNotificationService>[];

  Future<WebSocketController> worker({
    Duration reconnectDelay = Duration.zero,
    InMemoryPresenceRepository? repository,
  }) async {
    final notifications = await PgNotificationService.createForTesting(
      env,
      bus,
      reconnectDelay: reconnectDelay,
    );
    final controller = WebSocketController(
      env,
      logger,
      authCase,
      UserPresenceCase(repository ?? presence, env: env, logger: logger),
      lookup,
      lookup,
      MockRoomMessageSnapshotLookupPort(),
      QaRealtimeSocketGate(),
      notifications,
      presenceOfflineGrace: _testGrace,
    );
    _services.add(notifications);
    _workers.add(controller);
    return controller;
  }

  Future<void> authenticate(
    WebSocketController worker,
    WebSocketSession session,
    String userId,
  ) => worker.onAuth(session, {
    'intent': AuthRequestIntent.cnameSignIn,
    'client_version': kDefaultMinClientVersion,
    'token': authCase.issueAccessToken(userId).rawToken,
  });

  Future<_RecordingSession> watch(
    WebSocketController worker,
    List<String> ids,
  ) async {
    final socket = _RecordingSession();
    await authenticate(worker, socket, _aliceId);
    socket.sent.clear();
    await worker.onTextMessage(
      socket,
      jsonEncode({
        'type': 'subscription',
        'path': 'user_presence',
        'payload': {
          'intent': 'watch_updates',
          'params': {'peer_ids': ids},
        },
      }),
    );
    expect(
      _presenceEvents(socket),
      unorderedEquals([for (final id in ids) (id, 'online')]),
    );
    socket.sent.clear();
    return socket;
  }

  Future<void> dispose() async {
    for (final w in _workers) {
      w.authenticatedSessions.forEach(w.removeSession);
      await w.dispose();
    }
    for (final s in _services) {
      await s.dispose();
    }
  }
}

final class _EveryoneIsAFriend
    implements VoteUserFriendshipLookupPort, BeaconRoomCoParticipantLookupPort {
  int calls = 0;

  Future<T> _lookup<T>(T result) async {
    calls++;
    return result;
  }

  @override
  Future<Set<String>> reciprocalPositivePeerIds({
    required String viewerId,
    required Iterable<String> peerIds,
  }) => _lookup(peerIds.toSet());

  @override
  Future<Set<String>> coParticipantPeerIds({
    required String viewerId,
    required Iterable<String> peerIds,
  }) => _lookup(peerIds.toSet());

  @override
  Future<Set<String>> roomMemberUserIds({required String beaconId}) =>
      _lookup(<String>{});

  @override
  Future<({Set<String> viewerTrusts, Set<String> trustsViewer})>
  directionalPositiveTrustPeerIds({
    required String viewerId,
    required Iterable<String> peerIds,
  }) => _lookup((viewerTrusts: peerIds.toSet(), trustsViewer: peerIds.toSet()));

  @override
  Future<bool> isReciprocalSubscribe({
    required String viewerId,
    required String peerId,
  }) => _lookup(true);

  @override
  Future<bool> isSubscribedTo({
    required String viewerId,
    required String peerId,
  }) => _lookup(true);
}

/// Postgres NOTIFY between connections: a payload sent on a channel reaches
/// every open connection that LISTENs on it, the sender's own included.
final class _NotifyBus implements PgNotificationConnector {
  final _connections = <_BusConnection>[];

  /// Every connection opened so far, oldest first.
  List<_BusConnection> get connections => List.unmodifiable(_connections);

  @override
  Future<PgNotificationConnection> open(
    Endpoint endpoint, {
    required ConnectionSettings settings,
  }) async {
    final connection = _BusConnection(this);
    _connections.add(connection);
    return connection;
  }

  void deliver(String channel, String payload) {
    for (final c in _connections) {
      if (!c.closed && c.listened.contains(channel)) {
        c.controllerFor(channel).add(payload);
      }
    }
  }
}

final class _BusConnection implements PgNotificationConnection {
  _BusConnection(this._bus);

  final _NotifyBus _bus;
  final _channels = <String, StreamController<String>>{};
  final listened = <String>{};
  bool closed = false;

  StreamController<String> controllerFor(String name) =>
      _channels[name] ??= StreamController<String>.broadcast();

  @override
  Stream<String> channel(String name) => controllerFor(name).stream;

  /// The LISTEN connection drops: nothing more reaches it, and the service
  /// sees the error and reconnects.
  void failAndClose() {
    closed = true;
    controllerFor('entity_changes').addError(StateError('connection lost'));
  }

  @override
  Future<void> listen(String channel) async => listened.add(channel);

  @override
  Future<void> notify(String channel, String payload) async =>
      // Delivered asynchronously, as Postgres does.
      scheduleMicrotask(() => _bus.deliver(channel, payload));

  @override
  Future<void> close() async {
    closed = true;
  }
}

final class _RecordingSession extends WebSocketSession {
  final sent = <Object?>[];

  @override
  void send(Object? data) => sent.add(data);
}
