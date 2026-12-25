import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/app/platform/lifecycle_handler.dart';
import 'package:tentura/data/service/invalidation_service.dart';
import 'package:tentura/data/service/network_reachability.dart';
import 'package:tentura/data/service/remote_api_client/credentials.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/domain/entity/realtime/realtime_catch_up.dart';
import 'package:tentura/domain/entity/realtime/realtime_connection_status.dart';
import 'package:tentura/domain/port/network_reachability_port.dart';
import 'package:tentura/domain/port/realtime_sync_port.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/env.dart';
import 'package:tentura/ui/bloc/realtime_status_cubit.dart';

import 'fake_realtime_socket.dart';

const _accountId = 'Uviewer000001';

/// Runs [body] against the app's own realtime stack, from the socket client to
/// the banner cubit, with [LifecycleHandler] mounted over it. Only the sockets
/// and the reachability probe are fakes. The app is hidden and brought back
/// through the widget binding, the way the platform does it.
///
/// Time is the fake clock of [testWidgets]; [ResumableApp.elapse] moves it.
Future<void> withResumableApp(
  WidgetTester tester,
  Future<void> Function(ResumableApp app) body, {
  Duration pingInterval = const Duration(seconds: 10),
}) async {
  final app = ResumableApp._(tester, pingInterval);
  try {
    await app._start();
    await body(app);
  } finally {
    await app._stop();
  }
}

final class ResumableApp {
  ResumableApp._(this._tester, Duration pingInterval)
    : _env = Env(wsPingInterval: pingInterval);

  final WidgetTester _tester;
  final Env _env;
  final _factory = FakeRealtimeSocketFactory();

  /// Whether a reachability probe gets an answer.
  bool serverReachable = true;

  /// Fake-clock times at which the reachability probe ran.
  final probeTimes = <DateTime>[];

  /// Every banner state shown since the last [forgetBanners].
  final bannerStates = <RealtimeStatusState>[];

  final catchUps = <RealtimeCatchUp>[];

  late final NetworkReachability reachability;
  late final RemoteApiService remote;
  late final InvalidationService _sync;
  late final RealtimeStatusCubit _status;
  late final StreamSubscription<RealtimeStatusState> _statusSub;
  late final StreamSubscription<RealtimeCatchUp> _catchUpSub;

  var _lifecycle = AppLifecycleState.resumed;

  List<FakeRealtimeSocket> get sockets => _factory.sockets;

  DateTime get now => _tester.binding.clock.now();

  bool get pausedShown => _status.state.showPausedBanner;

  bool get offlineShown => _status.state.showOfflineBanner;

  /// Whether an outage banner is, or was since [forgetBanners], on screen.
  bool get outageEverShown =>
      pausedShown ||
      offlineShown ||
      bannerStates.any((s) => s.showPausedBanner || s.showOfflineBanner);

  void forgetBanners() => bannerStates.clear();

  Future<void> _start() async {
    // Another test in the same file may have left its registrations behind.
    unawaited(GetIt.I.reset());
    await settle();
    reachability = NetworkReachability.forTesting(
      probe: () async {
        probeTimes.add(now);
        return serverReachable;
      },
    );
    remote = RemoteApiService(_env, _factory, reachability: reachability);
    _sync = InvalidationService(remote);
    final realtime = RealtimeSyncCase(_sync);
    _status = RealtimeStatusCubit(realtime, reachability);
    _statusSub = _status.stream.listen(bannerStates.add);
    _catchUpSub = realtime.catchUps.listen(catchUps.add);
    GetIt.I
      ..registerSingleton<NetworkReachability>(reachability)
      ..registerSingleton<NetworkReachabilityPort>(reachability)
      ..registerSingleton<RemoteApiService>(remote)
      ..registerSingleton<RealtimeSyncPort>(_sync)
      ..registerSingleton<RealtimeSyncCase>(realtime)
      ..registerSingleton<RealtimeStatusCubit>(_status);
    await _tester.pumpWidget(
      const LifecycleHandler(
        attachNotificationRouting: false,
        child: SizedBox(),
      ),
    );
    await settle();
  }

  Future<void> _stop() async {
    // Frames are off while hidden, and the binding outlives this test.
    if (_lifecycle != AppLifecycleState.resumed) await returnToApp();
    await _tester.pumpWidget(const SizedBox());
    unawaited(_statusSub.cancel());
    unawaited(_catchUpSub.cancel());
    unawaited(_status.close());
    unawaited(_sync.dispose());
    unawaited(remote.close());
    await settle();
    unawaited(reachability.dispose());
    unawaited(GetIt.I.reset());
    await settle();
  }

  /// Lets everything already due finish, without moving the fake clock.
  ///
  /// Cancelling a stream subscription completes on the real microtask queue,
  /// which a pump alone does not drain.
  Future<void> settle() async {
    for (var i = 0; i < 10; i++) {
      await _tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await _tester.pump();
    }
  }

  Future<void> elapse(Duration duration) async {
    await _tester.pump(duration);
    await settle();
  }

  /// Moves the wall clock but no timer, like a page the browser has frozen.
  Future<void> freezeFor(Duration duration) =>
      _tester.runAsync(() => Future<void>.delayed(duration));

  /// Signs in and brings the live connection up.
  Future<void> signIn() async {
    await _tester.runAsync(
      () => remote.setAuth(
        seed: base64Encode(Uint8List(32)),
        authTokenFetcher: (_, _) async => Credentials(
          userId: _accountId,
          accessToken: 'token',
          expiresAt: DateTime.timestamp().add(const Duration(hours: 1)),
        ),
      ),
    );
    unawaited(remote.bindRealtimeAccount(_accountId));
    await settle();
    await connect(sockets.last);
  }

  Future<void> signOut() async {
    unawaited(remote.dropAuth());
    await settle();
  }

  /// The server accepts [socket] and authenticates it.
  Future<void> connect(FakeRealtimeSocket socket) async {
    socket.open();
    await settle();
    expect(
      socket.authenticationRequested,
      isTrue,
      reason: 'An opened socket must authenticate',
    );
    socket.acceptAuthentication();
    await settle();
    expect(
      _status.state.phase,
      RealtimeConnectionPhase.authenticated,
      reason: 'The live connection must be up',
    );
  }

  /// The live connection drops, a request fails, and probes get no answer.
  Future<void> loseServer() async {
    serverReachable = false;
    sockets.last.drop();
    reachability.reportTransportFailure();
    await settle();
  }

  /// Takes the app off screen, ending in [as]. With [direct] the states in
  /// between are not reported.
  Future<void> hide({
    AppLifecycleState as = AppLifecycleState.paused,
    bool direct = false,
  }) async {
    if (!direct) {
      _enter(AppLifecycleState.inactive);
      if (as == AppLifecycleState.paused) _enter(AppLifecycleState.hidden);
    }
    _enter(as);
    await settle();
  }

  /// Brings the app back. No fake time passes. With [direct] the states in
  /// between are not reported.
  Future<void> returnToApp({bool direct = false}) async {
    if (!direct) {
      if (_lifecycle == AppLifecycleState.paused) {
        _enter(AppLifecycleState.hidden);
      }
      _enter(AppLifecycleState.inactive);
    }
    _enter(AppLifecycleState.resumed);
    await settle();
  }

  /// Loses and regains focus while staying on screen.
  Future<void> loseAndRegainFocus() async {
    _enter(AppLifecycleState.inactive);
    await settle();
    _enter(AppLifecycleState.resumed);
    await settle();
  }

  void _enter(AppLifecycleState state) {
    _lifecycle = state;
    _tester.binding.handleAppLifecycleStateChanged(state);
  }
}
