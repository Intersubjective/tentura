import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:ferry/ferry.dart' show OperationRequest, OperationResponse;
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/data/service/remote_api_client/credentials.dart';
import 'package:tentura/data/service/remote_api_client/realtime_socket.dart';
import 'package:tentura/data/service/remote_api_client/realtime_transport_status.dart';
import 'package:tentura/data/service/remote_api_client/remote_api_client_base.dart';
import 'package:tentura/data/service/remote_api_client/remote_api_client_ws.dart';

import 'package:tentura/data/service/invalidation_service.dart';
import 'package:tentura/domain/entity/realtime/realtime_catch_up.dart';
import 'package:tentura/domain/entity/realtime/realtime_connection_status.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/ui/bloc/realtime_status_cubit.dart';

import '../../support/app_resume_harness.dart';

const _accountA = 'account-a';
const _accountB = 'account-b';

String get _seed => base64Encode(Uint8List(32));

Credentials _credentials(String accountId) => Credentials(
  userId: accountId,
  accessToken: 'token-$accountId',
  expiresAt: DateTime.timestamp().add(const Duration(hours: 1)),
);

Future<void> _settle([
  Duration delay = const Duration(milliseconds: 10),
]) async {
  await Future<void>.delayed(delay);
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

void _acceptAuthentication(_FakeRealtimeSocket socket) {
  socket.addMessage(
    jsonEncode({
      'type': 'auth',
      'intent': 'sign_in',
      'result': 'success',
    }),
  );
}

void main() {
  group('RemoteApiClientWs', () {
    test('opens no socket until an authoritative account is bound', () async {
      final factory = _FakeRealtimeSocketFactory();
      final client = _TestRealtimeClient(factory);
      addTearDown(client.close);

      await client.setAuth(
        seed: _seed,
        authTokenFetcher: (_, _) async => _credentials(_accountA),
      );
      expect(factory.sockets, isEmpty);

      await client.bindRealtimeAccount(_accountA);
      expect(factory.sockets, hasLength(1));
      expect(factory.sockets.single.sent, isEmpty);

      factory.sockets.single.addConnection(
        RealtimeSocketConnectionState.connected,
      );
      await _waitUntil(() => factory.sockets.single.sent.isNotEmpty);
      expect(
        jsonDecode(factory.sockets.single.sent.single as String),
        containsPair('token', 'token-account-a'),
      );
    });

    // #654: mobile has no browser online signal; a socket that (re)connects
    // is the earliest proof the network is back.
    test(
      'a connected or reconnected socket reports the server reached',
      () async {
        final factory = _FakeRealtimeSocketFactory();
        final client = _TestRealtimeClient(factory);
        addTearDown(client.close);
        await client.setAuth(
          seed: _seed,
          authTokenFetcher: (_, _) async => _credentials(_accountA),
        );
        await client.bindRealtimeAccount(_accountA);
        final socket = factory.sockets.single
          ..addConnection(RealtimeSocketConnectionState.connecting);
        await _settle();
        expect(client.serverReachedCalls, 0);

        socket.addConnection(RealtimeSocketConnectionState.connected);
        await _waitUntil(() => client.serverReachedCalls == 1);

        socket
          ..addConnection(RealtimeSocketConnectionState.disconnected)
          ..addConnection(RealtimeSocketConnectionState.reconnected);
        await _waitUntil(() => client.serverReachedCalls == 2);
      },
    );

    test('retries a token failure and reaches authenticated state', () async {
      final factory = _FakeRealtimeSocketFactory();
      final client = _TestRealtimeClient(factory);
      addTearDown(client.close);
      var tokenCalls = 0;
      await client.setAuth(
        seed: _seed,
        authTokenFetcher: (_, _) async {
          tokenCalls++;
          if (tokenCalls == 1) throw StateError('temporary token failure');
          return _credentials(_accountA);
        },
      );

      final statuses = <RealtimeTransportStatus>[];
      final statusSub = client.realtimeTransportStatus.listen(statuses.add);
      addTearDown(statusSub.cancel);
      await client.bindRealtimeAccount(_accountA);
      final socket = factory.sockets.single
        ..addConnection(RealtimeSocketConnectionState.connected);
      await _waitUntil(() => tokenCalls == 2 && socket.sent.isNotEmpty);

      expect(tokenCalls, 2);
      expect(socket.sent, hasLength(1));
      _acceptAuthentication(socket);
      await _settle();
      expect(statuses.last.phase, RealtimeTransportPhase.authenticated);
    });

    test('retries a server auth error without parking the socket', () async {
      final factory = _FakeRealtimeSocketFactory();
      final client = _TestRealtimeClient(factory);
      addTearDown(client.close);
      await client.setAuth(
        seed: _seed,
        authTokenFetcher: (_, _) async => _credentials(_accountA),
      );
      await client.bindRealtimeAccount(_accountA);
      final socket = factory.sockets.single
        ..addConnection(RealtimeSocketConnectionState.connected);
      await _waitUntil(() => socket.sent.isNotEmpty);
      expect(socket.sent, hasLength(1));

      socket.addMessage(jsonEncode({'error': 'invalid token'}));
      await _waitUntil(() => socket.sent.length == 2);
      expect(socket.sent, hasLength(2));
      _acceptAuthentication(socket);
      await _settle();

      expect(
        await client.realtimeTransportStatus.first,
        isA<RealtimeTransportStatus>().having(
          (status) => status.phase,
          'phase',
          RealtimeTransportPhase.authenticated,
        ),
      );
    });

    test(
      'A paused socket outage survives auth failures and a socket rebuild until catch-up',
      () async {
        final factory = _FakeRealtimeSocketFactory();
        final client = _TestRealtimeClient(factory);
        addTearDown(client.close);
        final realtime = InvalidationService.forTesting(
          const Stream.empty(),
          transportStatuses: client.realtimeTransportStatus,
        );
        addTearDown(realtime.dispose);
        final status = RealtimeStatusCubit.forTesting(
          RealtimeSyncCase(realtime),
          pausedDelay: const Duration(milliseconds: 20),
        );
        addTearDown(status.close);
        final catchUps = <RealtimeCatchUp>[];
        addTearDown(realtime.catchUps.listen(catchUps.add).cancel);
        await client.setAuth(
          seed: _seed,
          authTokenFetcher: (_, _) async => _credentials(_accountA),
        );
        await client.bindRealtimeAccount(_accountA);
        final first = factory.sockets.single
          ..addConnection(RealtimeSocketConnectionState.connected);
        await _waitUntil(() => first.sent.isNotEmpty);
        _acceptAuthentication(first);
        await _waitUntil(
          () => status.state.phase == RealtimeConnectionPhase.authenticated,
        );
        // The episode starts after the initial handshake. Slow first sign-in
        // can show its own notice, but it does not have a reconnect catch-up.
        final states = <RealtimeStatusState>[];
        addTearDown(status.stream.listen(states.add).cancel);
        first.addConnection(RealtimeSocketConnectionState.disconnected);
        await _waitUntil(() => status.state.showPausedBanner);
        first.addConnection(RealtimeSocketConnectionState.reconnected);
        for (var attempt = 2; attempt <= 4; attempt++) {
          await _waitUntil(() => first.sent.length >= attempt);
          first.addMessage(jsonEncode({'error': 'invalid token'}));
        }
        await _waitUntil(() => factory.sockets.length == 2);
        final replacement = factory.sockets.last
          ..addConnection(RealtimeSocketConnectionState.connected);
        await _waitUntil(() => replacement.sent.isNotEmpty);
        final duringRebuild = states
            .skipWhile((s) => !s.showPausedBanner)
            .toList();
        expect(duringRebuild, isNotEmpty);
        expect(duringRebuild.every((s) => s.showPausedBanner), isTrue);
        expect(catchUps, isEmpty);

        _acceptAuthentication(replacement);
        await _waitUntil(
          () => status.state.phase == RealtimeConnectionPhase.authenticated,
        );
        expect(catchUps, isEmpty, reason: 'The auth frame is not the catch-up');
        expect(status.state.showPausedBanner, isTrue);
        await _waitUntil(() => catchUps.isNotEmpty);
        await _waitUntil(() => status.state.showBackOnlineBanner);
        expect(status.state.showPausedBanner, isFalse);
        expect(catchUps, hasLength(1));
      },
    );

    test('replaces a socket whose connection stream terminates', () async {
      final factory = _FakeRealtimeSocketFactory();
      final client = _TestRealtimeClient(factory);
      addTearDown(client.close);
      await client.setAuth(
        seed: _seed,
        authTokenFetcher: (_, _) async => _credentials(_accountA),
      );
      await client.bindRealtimeAccount(_accountA);
      final first = factory.sockets.single
        ..addConnection(RealtimeSocketConnectionState.connected);
      await _waitUntil(() => first.sent.isNotEmpty);
      _acceptAuthentication(first);
      await _settle();

      await first.finishConnection();
      await _waitUntil(() => factory.sockets.length == 2);
      expect(factory.sockets, hasLength(2));
      expect(first.closed, isTrue);

      final replacement = factory.sockets.last
        ..addConnection(RealtimeSocketConnectionState.connected);
      await _waitUntil(() => replacement.sent.isNotEmpty);
      expect(replacement.sent, hasLength(1));
    });

    test(
      'late frames from a previous account cannot authenticate it',
      () async {
        final factory = _FakeRealtimeSocketFactory();
        final client = _TestRealtimeClient(factory);
        addTearDown(client.close);
        await client.setAuth(
          seed: _seed,
          authTokenFetcher: (_, _) async => _credentials(_accountA),
        );

        final statuses = <RealtimeTransportStatus>[];
        final statusSub = client.realtimeTransportStatus.listen(statuses.add);
        addTearDown(statusSub.cancel);
        await client.bindRealtimeAccount(_accountA);
        final first = factory.sockets.single
          ..addConnection(RealtimeSocketConnectionState.connected);
        await _waitUntil(() => first.sent.isNotEmpty);

        await client.setAuth(
          seed: _seed,
          authTokenFetcher: (_, _) async => _credentials(_accountB),
        );
        await client.bindRealtimeAccount(_accountB);
        first.addMessage(
          jsonEncode({
            'type': 'auth',
            'intent': 'sign_in',
            'result': 'success',
          }),
        );
        await _settle();

        expect(client.realtimeAccountId, _accountB);
        expect(
          statuses.where(
            (status) =>
                status.accountId == _accountA &&
                status.phase == RealtimeTransportPhase.authenticated,
          ),
          isEmpty,
        );
      },
    );

    test(
      'ignores binary and malformed frames without closing streams',
      () async {
        final factory = _FakeRealtimeSocketFactory();
        final client = _TestRealtimeClient(factory);
        addTearDown(client.close);
        await client.setAuth(
          seed: _seed,
          authTokenFetcher: (_, _) async => _credentials(_accountA),
        );
        await client.bindRealtimeAccount(_accountA);
        final socket = factory.sockets.single
          ..addConnection(RealtimeSocketConnectionState.connected);
        await _waitUntil(() => socket.sent.isNotEmpty);

        socket
          ..addMessage(Uint8List.fromList([1, 2, 3]))
          ..addMessage('{not-json')
          ..addMessage(jsonEncode({'type': 'custom', 'value': 7}));

        expect(
          await client.webSocketMessages.first,
          containsPair('value', 7),
        );
      },
    );

    test(
      'pong deadline reconstructs rather than reusing a closed socket',
      () async {
        final factory = _FakeRealtimeSocketFactory();
        final client = _TestRealtimeClient(
          factory,
          wsPingInterval: const Duration(milliseconds: 2),
          realtimePongTimeout: const Duration(milliseconds: 5),
        );
        addTearDown(client.close);
        await client.setAuth(
          seed: _seed,
          authTokenFetcher: (_, _) async => _credentials(_accountA),
        );
        await client.bindRealtimeAccount(_accountA);
        final first = factory.sockets.single
          ..addConnection(RealtimeSocketConnectionState.connected);
        await _settle();
        _acceptAuthentication(first);

        await _waitUntil(() => factory.sockets.length >= 2);
        expect(factory.sockets.length, greaterThanOrEqualTo(2));
        expect(first.closed, isTrue);
      },
    );
  });

  group('Returning to the app', () {
    const tick = Duration(milliseconds: 1);
    // The longest production retry delay is 10 s plus 250 ms of jitter.
    const longestRetry = Duration(milliseconds: 10250);

    testWidgets(
      'replaces a dead socket at once, exactly once, and starts the retry '
      'delay from the beginning',
      (tester) => withResumableApp(tester, (app) async {
        await app.signIn();
        for (var failure = 0; failure < 8; failure++) {
          final before = app.sockets.length;
          app.sockets.last.terminate();
          await app.settle();
          await app.elapse(longestRetry);
          expect(app.sockets, hasLength(before + 1));
        }
        // The next retry is now at least 10 s away.
        app.sockets.last.terminate();
        await app.settle();
        await app.hide();
        await app.elapse(const Duration(seconds: 1));
        final beforeReturn = app.sockets.length;

        await app.returnToApp();
        expect(app.sockets, hasLength(beforeReturn + 1));

        await app.elapse(longestRetry);
        expect(
          app.sockets,
          hasLength(beforeReturn + 1),
          reason: 'The retry pending from before must not open another socket',
        );

        app.sockets.last.terminate();
        await app.settle();
        // The first retry waits 250 ms plus 0 to 250 ms of random jitter:
        // none before 250 ms, one by 500 ms.
        const earliestRetry = Duration(milliseconds: 250);
        const latestRetry = Duration(milliseconds: 500);
        await app.elapse(earliestRetry - tick);
        expect(app.sockets, hasLength(beforeReturn + 1));
        await app.elapse(latestRetry - (earliestRetry - tick));
        expect(app.sockets, hasLength(beforeReturn + 2));
      }),
    );

    // A 3 s ping interval gives the shortest production pong timeout, 10 s.
    const pingInterval = Duration(seconds: 3);

    testWidgets(
      'pings a live socket at once and keeps it when the pong arrives, however '
      'old the previous pong is',
      (tester) => withResumableApp(tester, pingInterval: pingInterval, (
        app,
      ) async {
        await app.signIn();
        final socket = app.sockets.single;
        expect(app.remote.realtimePongTimeout, const Duration(seconds: 10));
        await app.elapse(const Duration(seconds: 2));
        await app.hide();
        // The age of a pong is read from the wall clock, which fake time does
        // not move; only a real wait makes the last pong old.
        await app.freezeFor(
          app.remote.realtimePongTimeout + const Duration(milliseconds: 100),
        );

        socket.answersPings = false;
        final pingsBefore = socket.pings;
        await app.returnToApp();
        expect(socket.pings, pingsBefore + 1);

        // A regular ping falls due before the answer to the first one.
        await app.elapse(const Duration(milliseconds: 1500));
        expect(app.sockets, [socket], reason: 'The server still has time');

        socket
          ..answersPings = true
          ..pong();
        await app.settle();
        for (var second = 0; second < 30; second++) {
          await app.elapse(const Duration(seconds: 1));
        }
        expect(app.sockets, [socket]);
        expect(socket.closed, isFalse);
        expect(app.outageEverShown, isFalse);
      }),
    );

    testWidgets(
      'replaces a socket that claims to be live but sends no pong within the '
      'pong timeout of the return',
      (tester) => withResumableApp(tester, pingInterval: pingInterval, (
        app,
      ) async {
        await app.signIn();
        final socket = app.sockets.single..answersPings = false;
        await app.elapse(const Duration(seconds: 1));
        await app.hide();
        final pingsBefore = socket.pings;
        await app.returnToApp();
        expect(socket.pings, pingsBefore + 1);

        await app.elapse(app.remote.realtimePongTimeout - tick);
        expect(app.sockets, [socket]);
        // The age of a pong is read from the wall clock, which fake time does
        // not move, so let the timeout pass there too. The deadline may be
        // noticed by its own timer or by the next regular ping.
        await app.freezeFor(
          app.remote.realtimePongTimeout + const Duration(milliseconds: 100),
        );
        await app.elapse(pingInterval);
        expect(app.sockets, hasLength(2));
        expect(socket.closed, isTrue);
      }),
    );

    testWidgets(
      'opens a socket only for a signed-in account',
      (tester) => withResumableApp(tester, (app) async {
        await app.hide();
        await app.elapse(const Duration(seconds: 5));
        await app.returnToApp();
        await app.elapse(longestRetry);
        expect(app.sockets, isEmpty, reason: 'Never signed in');

        await app.signIn();
        app.sockets.last.drop();
        await app.settle();
        await app.signOut();
        await app.hide();
        await app.returnToApp();
        await app.elapse(longestRetry);
        expect(app.sockets, hasLength(1), reason: 'Signed out');
        expect(tester.takeException(), isNull);

        await app.signIn();
        app.sockets.last.drop();
        await app.settle();
        await app.hide();
        await app.returnToApp();
        expect(app.sockets, hasLength(3), reason: 'Signed in again');
      }),
    );
  });
}

final class _FakeRealtimeSocketFactory implements RealtimeSocketFactory {
  final sockets = <_FakeRealtimeSocket>[];

  @override
  RealtimeSocket create(Uri uri) {
    final socket = _FakeRealtimeSocket();
    sockets.add(socket);
    return socket;
  }
}

final class _FakeRealtimeSocket implements RealtimeSocket {
  final _connections =
      StreamController<RealtimeSocketConnectionState>.broadcast();
  final _messages = StreamController<Object?>.broadcast();
  final sent = <Object>[];
  bool closed = false;

  @override
  Stream<RealtimeSocketConnectionState> get connection => _connections.stream;

  @override
  Stream<Object?> get messages => _messages.stream;

  void addConnection(RealtimeSocketConnectionState state) =>
      _connections.add(state);

  void addMessage(Object? message) => _messages.add(message);

  Future<void> finishConnection() => _connections.close();

  @override
  void send(Object message) => sent.add(message);

  @override
  void nudgeReconnect() {}

  @override
  Future<void> close() async {
    closed = true;
  }
}

final class _TestRealtimeClient extends RemoteApiClientBase
    with RemoteApiClientWs {
  _TestRealtimeClient(
    this.realtimeSocketFactory, {
    this.wsPingInterval = const Duration(hours: 1),
    this.realtimePongTimeout = const Duration(hours: 2),
  }) : super(
         userAgent: 'test',
         apiEndpointUrl: 'https://example.test/api/v1/graphql',
         apiEndpointUrlV2: 'https://example.test/api/v2/graphql',
         requestTimeout: const Duration(seconds: 1),
         authJwtExpiresIn: const Duration(minutes: 1),
       );

  @override
  final RealtimeSocketFactory realtimeSocketFactory;

  @override
  final Duration wsPingInterval;

  @override
  final Duration realtimePongTimeout;

  @override
  Duration get realtimeAuthAcknowledgementTimeout =>
      const Duration(milliseconds: 50);

  @override
  Duration get realtimeRetryBaseDelay => const Duration(milliseconds: 1);

  @override
  Duration get realtimeRetryMaxDelay => const Duration(milliseconds: 1);

  @override
  int get realtimeRetryJitterMilliseconds => 0;

  int serverReachedCalls = 0;

  @override
  void onRealtimeServerReached() => serverReachedCalls++;

  @override
  String get wsEndpointUrl => 'https://example.test/api/v2/ws';

  @override
  Stream<OperationResponse<TData, TVars>> request<TData, TVars>(
    OperationRequest<TData, TVars> request, [
    Stream<OperationResponse<TData, TVars>> Function(
      OperationRequest<TData, TVars>,
    )?
    forward,
  ]) => const Stream.empty();
}
