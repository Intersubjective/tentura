import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart' show BlocProvider;
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/app/platform/lifecycle_handler_web.dart';
import 'package:tentura/data/service/invalidation_service.dart';
import 'package:tentura/data/service/remote_api_client/realtime_transport_status.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/realtime/realtime_catch_up.dart';
import 'package:tentura/domain/entity/realtime/realtime_connection_status.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/ui/bloc/realtime_status_cubit.dart'
    show RealtimeStatusCubit, kBackOnlineBannerDuration;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/realtime_status_presenter.dart';

// The cubit unit test pins the production pause delay; this browser test
// exercises visibility and notices without waiting through that delay.
const _pausedDelay = Duration(milliseconds: 250);
const _browserStepLimit = Duration(seconds: 6);

// Use a sibling tab so Chrome itself reports hidden and visible. While the
// test tab is hidden, await DOM events instead of pumping Flutter frames.
Future<void> _hideAndReturnToTab() async {
  Future<web.Event> waitFor(String state) => web.document.onVisibilityChange
      .firstWhere((_) => web.document.visibilityState == state)
      .timeout(_browserStepLimit);

  final hidden = waitFor('hidden');
  final otherTab = web.window.open('about:blank', '_blank');
  try {
    await hidden;
    final visible = waitFor('visible');
    otherTab?.close();
    await visible;
  } finally {
    otherTab?.close();
  }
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
}
