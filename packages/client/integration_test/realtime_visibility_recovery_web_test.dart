import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart' show BlocProvider;
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/app/platform/lifecycle_handler_web.dart';
import 'package:tentura/data/service/invalidation_service.dart';
import 'package:tentura/data/service/network_reachability.dart';
import 'package:tentura/data/service/remote_api_client/credentials.dart';
import 'package:tentura/data/service/remote_api_client/realtime_transport_status.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/realtime/realtime_catch_up.dart';
import 'package:tentura/domain/entity/realtime/realtime_connection_status.dart';
import 'package:tentura/domain/port/network_reachability_port.dart';
import 'package:tentura/domain/port/realtime_sync_port.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/env.dart';
import 'package:tentura/ui/bloc/realtime_status_cubit.dart'
    show
        RealtimeStatusCubit,
        kBackOnlineBannerDuration,
        kOfflineBannerShowDelay;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/realtime_status_presenter.dart';

import '../test/support/fake_realtime_socket.dart';

// The cubit unit test pins the production pause delay; this browser test
// exercises visibility and notices without waiting through that delay.
const _pausedDelay = Duration(milliseconds: 250);
const _browserStepLimit = Duration(seconds: 6);

// Use a sibling tab so Chrome itself reports hidden and visible. While the
// test tab is hidden, await DOM events instead of pumping Flutter frames.
Future<void> _hideAndReturnToTab({
  Future<void> Function()? whileHidden,
}) async {
  Future<web.Event> waitFor(String state) => web.document.onVisibilityChange
      .firstWhere((_) => web.document.visibilityState == state)
      .timeout(_browserStepLimit);

  final hidden = waitFor('hidden');
  final otherTab = web.window.open('about:blank', '_blank');
  try {
    await hidden;
    await whileHidden?.call();
    final visible = waitFor('visible');
    otherTab?.close();
    await visible;
  } finally {
    otherTab?.close();
  }
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition,
  String reason,
) async {
  final deadline = DateTime.now().add(_browserStepLimit);
  while (!condition() && DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(condition(), isTrue, reason: reason);
}

Future<void> _pumpUntilNotice(
  WidgetTester tester,
  Finder finder,
  Duration limit, {
  required bool visible,
}) async {
  final deadline = DateTime.now().add(limit);
  while (finder.evaluate().isNotEmpty != visible &&
      DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(finder, visible ? findsOneWidget : findsNothing);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Restoring browser visibility during an outage gives one pause and one recovery',
    (tester) async {
      final transport = StreamController<RealtimeTransportStatus>();
      addTearDown(transport.close);
      final realtime = InvalidationService.forTesting(
        const Stream.empty(),
        transportStatuses: transport.stream,
      );
      addTearDown(realtime.dispose);
      final sync = RealtimeSyncCase(realtime);
      Future<void> changePhase(
        RealtimeTransportPhase phase,
        RealtimeConnectionPhase expectedPhase,
        RealtimeReconnectCause cause,
      ) async {
        final reached = sync.connectionStatuses.firstWhere(
          (s) => s.phase == expectedPhase,
        );
        transport.add(
          RealtimeTransportStatus(
            accountId: 'Uviewer000001',
            connectionEpoch: 1,
            phase: phase,
            cause: cause,
          ),
        );
        await reached.timeout(_browserStepLimit);
      }

      GetIt.I.registerSingleton<RealtimeSyncCase>(sync);
      addTearDown(GetIt.I.reset);
      final statuses = RealtimeStatusCubit.forTesting(
        sync,
        pausedDelay: _pausedDelay,
      );
      addTearDown(statuses.close);
      final catchUps = <RealtimeCatchUp>[];
      addTearDown(sync.catchUps.listen(catchUps.add).cancel);
      final transitions = <(bool, bool)>[];
      var previous = (false, false);
      addTearDown(
        statuses.stream.listen((state) {
          final flags = (state.showPausedBanner, state.showBackOnlineBanner);
          if (flags != previous) {
            previous = flags;
            transitions.add(flags);
          }
        }).cancel,
      );

      const locale = Locale('ru');
      final l10n = lookupL10n(locale);
      await tester.pumpWidget(
        BlocProvider.value(
          value: statuses,
          child: MaterialApp(
            locale: locale,
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: const TenturaResponsiveScope(
              child: Scaffold(
                body: LifecycleHandler(
                  child: RealtimeStatusPresenter(child: SizedBox.expand()),
                ),
              ),
            ),
          ),
        ),
      );
      await changePhase(
        RealtimeTransportPhase.authenticated,
        RealtimeConnectionPhase.authenticated,
        RealtimeReconnectCause.initial,
      );
      await changePhase(
        RealtimeTransportPhase.disconnected,
        RealtimeConnectionPhase.disconnected,
        RealtimeReconnectCause.network,
      );
      final paused = find.text(
        l10n.realtimeUpdatesPausedBanner,
        findRichText: true,
      );
      final recovered = find.text(l10n.connectivityBackOnlineBanner);
      await _pumpUntilNotice(
        tester,
        paused,
        _browserStepLimit,
        visible: true,
      );
      expect(recovered, findsNothing);

      for (var i = 0; i < 3; i++) {
        await _hideAndReturnToTab();
        await tester.pump(const Duration(milliseconds: 150));
      }
      final beforeReconnect = catchUps.length;
      await changePhase(
        RealtimeTransportPhase.authenticated,
        RealtimeConnectionPhase.authenticated,
        RealtimeReconnectCause.network,
      );
      expect(
        beforeReconnect,
        0,
        reason: 'Visibility restores must wait for the socket to reconnect',
      );
      await _pumpUntilNotice(
        tester,
        recovered,
        _browserStepLimit,
        visible: true,
      );
      await _pumpUntilNotice(
        tester,
        recovered,
        kBackOnlineBannerDuration + _browserStepLimit,
        visible: false,
      );
      expect(catchUps, hasLength(1));
      expect(transitions, [(true, false), (false, true), (false, false)]);
      expect(tester.takeException(), isNull);
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );

  testWidgets(
    'Returning to a tab whose connection dropped reconnects at once without an '
    'outage banner',
    (tester) async {
      const accountId = 'Uviewer000001';
      const bannerDelay = kOfflineBannerShowDelay;
      final factory = FakeRealtimeSocketFactory();
      final sockets = factory.sockets;
      var serverReachable = true;
      final reachability = NetworkReachability.forTesting(
        probe: () async => serverReachable,
      );
      addTearDown(reachability.dispose);
      final remote = RemoteApiService(
        const Env(),
        factory,
        reachability: reachability,
      );
      addTearDown(remote.close);
      final realtime = InvalidationService(remote);
      addTearDown(realtime.dispose);
      final sync = RealtimeSyncCase(realtime);
      final statuses = RealtimeStatusCubit.forTesting(
        sync,
        pausedDelay: bannerDelay,
        reachability: reachability,
      );
      addTearDown(statuses.close);
      GetIt.I
        ..registerSingleton<NetworkReachability>(reachability)
        ..registerSingleton<NetworkReachabilityPort>(reachability)
        ..registerSingleton<RemoteApiService>(remote)
        ..registerSingleton<RealtimeSyncPort>(realtime)
        ..registerSingleton<RealtimeSyncCase>(sync)
        ..registerSingleton<RealtimeStatusCubit>(statuses);
      addTearDown(GetIt.I.reset);
      final catchUps = <RealtimeCatchUp>[];
      addTearDown(sync.catchUps.listen(catchUps.add).cancel);
      var outageShown = false;
      addTearDown(
        statuses.stream.listen((state) {
          outageShown |= state.showPausedBanner || state.showOfflineBanner;
        }).cancel,
      );

      const locale = Locale('ru');
      final l10n = lookupL10n(locale);
      await tester.pumpWidget(
        BlocProvider.value(
          value: statuses,
          child: MaterialApp(
            locale: locale,
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: const TenturaResponsiveScope(
              child: Scaffold(
                body: LifecycleHandler(
                  child: RealtimeStatusPresenter(child: SizedBox.expand()),
                ),
              ),
            ),
          ),
        ),
      );

      Future<void> connect(FakeRealtimeSocket socket) async {
        socket.open();
        await _pumpUntil(
          tester,
          () => socket.authenticationRequested,
          'An opened socket authenticates',
        );
        socket.acceptAuthentication();
        await _pumpUntil(
          tester,
          () => statuses.state.phase == RealtimeConnectionPhase.authenticated,
          'The live connection is up',
        );
      }

      await remote.setAuth(
        seed: base64Encode(Uint8List(32)),
        authTokenFetcher: (_, _) async => Credentials(
          userId: accountId,
          accessToken: 'token',
          expiresAt: DateTime.timestamp().add(const Duration(hours: 1)),
        ),
      );
      await remote.bindRealtimeAccount(accountId);
      await connect(sockets.single);

      await _hideAndReturnToTab(
        whileHidden: () async {
          serverReachable = false;
          sockets.single.drop();
          reachability.reportTransportFailure();
          // Longer than the banner delay, so a timer left running would fire.
          await Future<void>.delayed(bannerDelay + const Duration(seconds: 1));
          serverReachable = true;
        },
      );
      // Well inside the banner delay, so a slower retry cannot pass for this.
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        sockets,
        hasLength(2),
        reason: 'The return itself opens the replacement connection',
      );
      await connect(sockets.last);

      final paused = find.text(
        l10n.realtimeUpdatesPausedBanner,
        findRichText: true,
      );
      final offline = find.text(l10n.connectivityOfflineBanner);
      final quietUntil = DateTime.now().add(
        bannerDelay + const Duration(seconds: 1),
      );
      while (DateTime.now().isBefore(quietUntil)) {
        await tester.pump(const Duration(milliseconds: 50));
        expect(paused, findsNothing);
        expect(offline, findsNothing);
      }
      expect(outageShown, isFalse, reason: 'Not even for one frame');

      // With the connection live, a return still asks for a catch-up.
      catchUps.clear();
      await _hideAndReturnToTab();
      await _pumpUntil(
        tester,
        () => catchUps.isNotEmpty,
        'The return requests a catch-up',
      );
      expect(
        catchUps.single.reason,
        RealtimeCatchUpReason.webVisibilityRestored,
      );
      expect(sockets, hasLength(2), reason: 'A healthy socket is kept');
      expect(tester.takeException(), isNull);
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );
}
