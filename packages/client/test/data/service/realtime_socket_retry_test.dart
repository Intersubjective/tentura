import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/data/service/invalidation_service.dart';
import 'package:tentura/data/service/network_reachability.dart';
import 'package:tentura/data/service/remote_api_client/credentials.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/realtime/realtime_catch_up.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/env.dart';
import 'package:tentura/ui/bloc/realtime_status_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/realtime_status_presenter.dart';

import '../../support/phone_surface.dart';

// A generous recovery budget compared with the reported ~40 s; it does not
// prescribe the individual dial timeout or retry intervals.
const _recoveryLimit = Duration(seconds: 5);
const _accountId = 'Uviewer000001';

enum _ServerState { accepting, refusing, stalled }

/// The app still uses its real socket and reconnect supervisor. Only the host
/// and port are changed so the test cannot contact the deployed server.
final class _LoopbackSocketFactory implements RealtimeSocketFactory {
  const _LoopbackSocketFactory(this.peer);

  final HttpServer peer;

  @override
  RealtimeSocket create(Uri uri) =>
      const WebSocketClientRealtimeSocketFactory().create(
        uri.replace(scheme: 'ws', host: peer.address.address, port: peer.port),
      );
}

// Bypass TestWidgetsFlutterBinding's HTTP 400 stub for the loopback connection.
final class _LoopbackHttpOverrides extends HttpOverrides {}

final class _LiveApp {
  _LiveApp(this.peer);

  final HttpServer peer;
  final clock = FakeAsync();
  final connections = <WebSocket>[];
  final messages = <Object?>[];
  final attempts = <_ServerState>[];
  final catchUps = <RealtimeCatchUp>[];
  final _pending = <Completer<ConnectionTask<Socket>>>[];
  _ServerState state = _ServerState.accepting;
  bool connected = false;
  late final NetworkReachability network;
  late final RemoteApiService remote;
  late final RealtimeStatusCubit cubit;
  late final Future<void> Function() _dispose;
  late final StreamSubscription<HttpRequest> _listener;

  static Future<_LiveApp> start() async {
    final peer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final app = _LiveApp(peer).._start();
    try {
      await app.waitForIo(() => app.connected && app.messages.isNotEmpty);
      return app;
    } catch (_) {
      await app.close();
      rethrow;
    }
  }

  void _start() {
    _listener = peer.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      connections.add(socket);
      final marker = 'live-${connections.length}';
      socket.listen((frame) {
        final message = jsonDecode(frame as String) as Map<String, dynamic>;
        if (message['type'] == 'auth' && message['intent'] == 'sign_in') {
          socket
            ..add('{"type":"auth","intent":"sign_in","result":"success"}')
            ..add(jsonEncode({'type': 'test_delivery', 'marker': marker}));
        }
      });
    });
    final ioZone = Zone.current;
    clock.run((_) {
      IOOverrides.runZoned(
        () => HttpOverrides.runWithHttpOverrides(() {
          network = NetworkReachability.forTesting();
          remote = RemoteApiService(
            const Env(wsPingInterval: Duration(minutes: 2)),
            _LoopbackSocketFactory(peer),
            reachability: network,
          );
          final invalidations = InvalidationService(remote);
          final sync = RealtimeSyncCase(invalidations);
          cubit = RealtimeStatusCubit(sync, network);
          final deliveries = remote.webSocketMessages.listen((frame) {
            if (frame['type'] == 'test_delivery') messages.add(frame['marker']);
          });
          final connection = remote.webSocketState.listen((state) {
            connected = state == WebSocketState.connected;
          });
          final refreshes = sync.catchUps.listen(catchUps.add);
          _dispose = () async {
            await deliveries.cancel();
            await connection.cancel();
            await refreshes.cancel();
            await cubit.close();
            await invalidations.dispose();
            await remote.close();
            await network.dispose();
          };
          unawaited(() async {
            await remote.setAuth(
              seed: base64Encode(Uint8List(32)),
              authTokenFetcher: (_, _) async => Credentials(
                userId: _accountId,
                accessToken: 'token',
                expiresAt: DateTime.timestamp().add(const Duration(hours: 1)),
              ),
            );
            await remote.bindRealtimeAccount(_accountId);
          }());
        }, _LoopbackHttpOverrides()),
        socketStartConnect: (host, port, {sourceAddress, sourcePort = 0}) {
          attempts.add(state);
          switch (state) {
            case _ServerState.accepting:
              return ioZone.run(
                () => Socket.startConnect(
                  host,
                  port,
                  sourceAddress: sourceAddress,
                  sourcePort: sourcePort,
                ),
              );
            case _ServerState.refusing:
              return Future.error(
                const SocketException('Server is refusing connections'),
              );
            case _ServerState.stalled:
              final pending = Completer<ConnectionTask<Socket>>();
              _pending.add(pending);
              return pending.future;
          }
        },
      );
    });
  }

  Future<void> disconnect(_ServerState failure) async {
    state = failure;
    unawaited(connections.single.close());
    await waitForIo(() => !connected);
  }

  // Pump actual loopback I/O without advancing the virtual retry clock.
  Future<void> waitForIo(bool Function() done) async {
    final deadline = Stopwatch()..start();
    do {
      clock.flushMicrotasks();
      if (done()) return;
      await Future<void>.delayed(const Duration(milliseconds: 1));
    } while (deadline.elapsed < const Duration(seconds: 2));
    fail('Loopback peer did not complete its I/O');
  }

  void advanceUntil(bool Function() ready, Duration limit) {
    final deadline = clock.elapsed + limit;
    while (!ready() && clock.elapsed < deadline) {
      clock.elapse(const Duration(milliseconds: 10));
    }
  }

  Future<void> restore() async {
    final attemptsBefore = attempts.length;
    state = _ServerState.accepting;
    advanceUntil(() => attempts.length > attemptsBefore, _recoveryLimit);
    expect(
      attempts.skip(attemptsBefore),
      contains(_ServerState.accepting),
      reason:
          'The recovered endpoint must see another dial within $_recoveryLimit',
    );
    await waitForIo(() => connected && messages.length > 1);
    // InvalidationService coalesces refresh events before publishing.
    advanceUntil(() => catchUps.isNotEmpty, const Duration(milliseconds: 500));
  }

  Future<void> close() async {
    clock.run((_) {
      unawaited(_dispose());
      for (final pending in _pending) {
        pending.completeError(const SocketException('Test server closed'));
      }
    });
    clock.flushMicrotasks();
    await _listener.cancel();
    await peer.close(force: true);
  }
}

void main() {
  for (final code in [4406, 4401, 1000]) {
    test(
      'real socket close $code cannot redial ahead of the supervisor',
      () async {
        final app = await _LiveApp.start();
        try {
          unawaited(app.connections.single.close(code));
          await app.waitForIo(() => !app.connected);
          app.clock.elapse(const Duration(milliseconds: 249));
          expect(app.attempts, hasLength(1));
          if (code == 4406) {
            app.clock.run((_) {
              app.remote.checkRealtimeNow();
              unawaited(app.remote.bindRealtimeAccount(_accountId));
            });
            app.clock.elapse(const Duration(minutes: 5));
            expect(app.attempts, hasLength(1));
            expect(app.cubit.state.showPausedBanner, isFalse);
          } else {
            await app.restore();
            expect(app.attempts, hasLength(2));
          }
        } finally {
          await app.close();
        }
      },
    );
  }

  test('going online during a stalled retry wakes the real socket', () async {
    final app = await _LiveApp.start();
    try {
      await app.disconnect(_ServerState.stalled);
      app.advanceUntil(
        () => app.attempts.contains(_ServerState.stalled),
        _recoveryLimit,
      );
      expect(app.attempts.last, _ServerState.stalled);
      app.clock.run((_) {
        app.network
          ..reportTransportFailure()
          ..reportSuccess();
      });
      await app.restore();
      expect(app.messages, ['live-1', 'live-2']);
      expect(app.catchUps, hasLength(1));
      expect(app.catchUps.single.isReconnect, isTrue);
    } finally {
      await app.close();
    }
  });

  for (final afterRefusals in [false, true]) {
    test(
      afterRefusals
          ? 'realtime catches up when service returns during a stalled retry after refusals'
          : 'realtime catches up when service returns during the first stalled dial',
      () async {
        final app = await _LiveApp.start();
        try {
          expect(app.messages, ['live-1']);
          expect(app.catchUps, isEmpty);
          await app.disconnect(
            afterRefusals ? _ServerState.refusing : _ServerState.stalled,
          );
          if (afterRefusals) {
            // Let the outage reach repeated retries before the pending dial.
            app.clock.elapse(const Duration(seconds: 20));
            expect(
              app.attempts
                  .where((attempt) => attempt == _ServerState.refusing)
                  .length,
              greaterThan(1),
            );
            app.state = _ServerState.stalled;
          }
          app.advanceUntil(
            () => app.attempts.contains(_ServerState.stalled),
            _recoveryLimit,
          );
          expect(app.attempts, contains(_ServerState.stalled));
          expect(app.messages, ['live-1']);
          expect(app.catchUps, isEmpty);

          await app.restore();
          expect(app.messages, ['live-1', 'live-2']);
          expect(app.catchUps, hasLength(1));
          expect(app.catchUps.single.accountId, _accountId);
          expect(app.catchUps.single.isReconnect, isTrue);
        } finally {
          await app.close();
        }
      },
      timeout: const Timeout(Duration(seconds: 20)),
    );
  }

  testWidgets(
    'a real live socket outage keeps its notice visible until catch-up',
    (tester) async {
      await usePhoneSurface(tester);
      final app = (await tester.runAsync(_LiveApp.start))!;
      const locale = Locale('ru');
      final l10n = lookupL10n(locale);
      final paused = find.text(
        l10n.realtimeUpdatesPausedBanner,
        findRichText: true,
      );
      try {
        await tester.pumpWidget(
          BlocProvider.value(
            value: app.cubit,
            child: MaterialApp(
              locale: locale,
              theme: TenturaTheme.light(),
              scaffoldMessengerKey: snackbarKey,
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              home: const Scaffold(
                body: RealtimeStatusPresenter(child: SizedBox.expand()),
              ),
            ),
          ),
        );
        expect(paused, findsNothing);
        await tester.runAsync(() => app.disconnect(_ServerState.refusing));
        await tester.runAsync(
          () async => app.clock.elapse(kRealtimePausedNoticeDelay),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(paused, findsOneWidget);
        await tester.runAsync(
          () async => app.clock.elapse(const Duration(seconds: 8)),
        );
        await tester.pump(const Duration(seconds: 8));
        await tester.pump(const Duration(milliseconds: 300));
        final hintDuringOutage = paused.evaluate().length;
        expect(app.catchUps, isEmpty);
        expect(find.text(l10n.connectivityOfflineBanner), findsNothing);

        await tester.runAsync(app.restore);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(app.messages, ['live-1', 'live-2']);
        expect(app.catchUps, hasLength(1));
        expect(paused, findsNothing);
        expect(tester.takeException(), isNull);
        expect(
          hintDuringOutage,
          1,
          reason:
              'The hint must still be visible before the real socket recovers',
        );
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(app.close);
      }
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );
}
