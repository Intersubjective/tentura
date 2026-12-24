import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/data/service/network_reachability.dart';
import 'package:tentura/domain/entity/realtime/realtime_connection_status.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/bloc/realtime_status_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/realtime_status_presenter.dart';

import '../../support/notice_expectations.dart';
import '../../support/phone_surface.dart';
import '../../support/test_realtime_sync.dart';

const _childKey = Key('presenter-child');

const _disconnected = RealtimeConnectionStatus(
  connectionEpoch: 1,
  phase: RealtimeConnectionPhase.disconnected,
  accountId: 'U-me',
);

Future<void> _pumpPresenter(
  WidgetTester tester,
  RealtimeStatusCubit cubit, {
  Locale locale = const Locale('ru'),
}) async {
  await tester.pumpWidget(
    BlocProvider.value(
      value: cubit,
      child: MaterialApp(
        locale: locale,
        scaffoldMessengerKey: snackbarKey,
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: const Scaffold(
          body: RealtimeStatusPresenter(
            child: Placeholder(key: _childKey),
          ),
        ),
      ),
    ),
  );
}

void main() {
  for (final recovered in [false, true]) {
    testWidgets(
      '${recovered ? 'back online' : 'offline'} announces a full-width shared status bar',
      (tester) async {
        await usePhoneSurface(tester);
        final realtime = buildTestRealtimeSync();
        addTearDown(realtime.port.dispose);
        final reachability = NetworkReachability.forTesting();
        addTearDown(reachability.dispose);
        final cubit = RealtimeStatusCubit.forTesting(
          realtime.case_,
          pausedDelay: kRealtimePausedNoticeDelay,
          offlineBannerDelay: Duration.zero,
          reachability: reachability,
        );
        addTearDown(cubit.close);
        await _pumpPresenter(tester, cubit);
        reachability.reportTransportFailure();
        await tester.pump();
        if (recovered) {
          reachability.reportSuccess();
          await tester.pump();
        }

        final l10n = lookupL10n(const Locale('ru'));
        final copy = recovered
            ? l10n.connectivityBackOnlineBanner
            : l10n.connectivityOfflineBanner;
        final message = find.text(copy);
        expect(message, findsOneWidget);
        expectNoticeMessageSemantics(copy);
        final notice = find.ancestor(of: message, matching: findNotice());
        expect(notice, findsOneWidget);
        expectNoticeWrapper(notice, message: message, wrapper: null);
        expect(
          tester.widget<TenturaNotice>(notice).tone,
          recovered ? TenturaTone.good : TenturaTone.warn,
        );
        expectNoticeBar(tester, notice);
        var node = tester.getSemantics(message);
        while (!node.getSemanticsData().flagsCollection.isLiveRegion &&
            node.parent != null) {
          node = node.parent!;
        }
        expect(node.getSemanticsData().flagsCollection.isLiveRegion, isTrue);
        if (recovered) {
          await tester.pump(kBackOnlineBannerDuration);
          expect(message, findsNothing);
        }
      },
    );
  }

  testWidgets('paused notice is a snack that does not move the child (#1061)', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    final realtime = buildTestRealtimeSync();
    const pausedDelay = Duration(milliseconds: 50);
    final cubit = RealtimeStatusCubit.forTesting(
      realtime.case_,
      pausedDelay: pausedDelay,
    );
    addTearDown(() async {
      await cubit.close();
      await realtime.port.dispose();
    });
    await _pumpPresenter(tester, cubit);

    realtime.port.emitStatus(_disconnected);
    await tester.pump();
    final topBefore = tester.getTopLeft(find.byKey(_childKey)).dy;

    await tester.pump(pausedDelay);
    await tester.pump();

    expect(cubit.state.showPausedBanner, isTrue);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.byIcon(Icons.sync_problem_outlined), findsNothing);
    expect(tester.getTopLeft(find.byKey(_childKey)).dy, topBefore);

    realtime.port.emitStatus(
      const RealtimeConnectionStatus(
        connectionEpoch: 2,
        phase: RealtimeConnectionPhase.authenticated,
        accountId: 'U-me',
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(cubit.state.showPausedBanner, isFalse);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('only one paused snack per outage episode', (tester) async {
    final realtime = buildTestRealtimeSync();
    const shortDelay = Duration(milliseconds: 30);
    final cubit = RealtimeStatusCubit.forTesting(
      realtime.case_,
      pausedDelay: shortDelay,
    );
    addTearDown(() async {
      await cubit.close();
      await realtime.port.dispose();
    });
    await _pumpPresenter(tester, cubit, locale: const Locale('en'));

    realtime.port.emitStatus(_disconnected);
    await tester.pump();
    await tester.pump(shortDelay);
    await tester.pump();

    expect(cubit.state.showPausedBanner, isTrue);
    expect(find.byType(SnackBar), findsOneWidget);
    var snackBars = tester.widgetList<SnackBar>(find.byType(SnackBar));
    expect(snackBars.length, 1);

    realtime.port.emitStatus(
      const RealtimeConnectionStatus(
        connectionEpoch: 1,
        phase: RealtimeConnectionPhase.connecting,
        accountId: 'U-me',
      ),
    );
    await tester.pump();
    await tester.pump(shortDelay);
    await tester.pump();

    snackBars = tester.widgetList<SnackBar>(find.byType(SnackBar));
    expect(snackBars.length, 1);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
