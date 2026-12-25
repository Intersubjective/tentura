import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/app/platform/lifecycle_handler.dart';
import 'package:tentura/domain/entity/realtime/realtime_catch_up.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/ui/bloc/realtime_status_cubit.dart';

import '../../support/app_resume_harness.dart';
import '../../support/test_realtime_sync.dart';

void main() {
  testWidgets('native resume requests projection catch-up', (tester) async {
    final realtime = buildTestRealtimeSync();
    GetIt.I.registerSingleton<RealtimeSyncCase>(realtime.case_);
    final catchUps = <RealtimeCatchUp>[];
    final sub = realtime.case_.catchUps.listen(catchUps.add);
    await tester.pumpWidget(
      const LifecycleHandler(
        attachNotificationRouting: false,
        child: SizedBox(),
      ),
    );

    tester.binding.handleAppLifecycleStateChanged(
      AppLifecycleState.paused,
    );
    tester.binding.handleAppLifecycleStateChanged(
      AppLifecycleState.resumed,
    );
    await tester.pump();

    expect(catchUps, hasLength(1));
    expect(catchUps.single.reason, RealtimeCatchUpReason.appResumed);
    await tester.pumpWidget(const SizedBox());
    unawaited(sub.cancel());
  });

  const tick = Duration(milliseconds: 1);

  for (final (hiddenAs, direct) in const [
    (AppLifecycleState.hidden, false),
    (AppLifecycleState.paused, false),
    (AppLifecycleState.hidden, true),
    (AppLifecycleState.paused, true),
  ]) {
    final from = direct ? '${hiddenAs.name} directly' : hiddenAs.name;
    testWidgets(
      'native resume from $from reconnects and probes at once and '
      'counts the banner delays from the resume',
      (tester) => withResumableApp(tester, (app) async {
        await app.signIn();
        await app.hide(as: hiddenAs, direct: direct);
        await app.loseServer();
        await app.elapse(const Duration(seconds: 5));
        final socketsBefore = app.sockets.length;
        app.probeTimes.clear();
        await app.returnToApp(direct: direct);

        expect(app.sockets, hasLength(socketsBefore + 1));
        expect(app.probeTimes, hasLength(1));

        app.sockets.last.drop();
        await app.settle();
        await app.elapse(kOfflineBannerShowDelay - tick);
        expect(app.outageEverShown, isFalse);
        await app.elapse(tick);
        expect(app.offlineShown, isTrue);
        await app.elapse(
          kRealtimePausedNoticeDelay - kOfflineBannerShowDelay - tick,
        );
        expect(app.pausedShown, isFalse);
        await app.elapse(tick);
        expect(app.pausedShown, isTrue);
      }),
    );

    testWidgets(
      'native resume from $from checks a live socket and still '
      'requests the resume catch-up',
      (tester) => withResumableApp(tester, (app) async {
        await app.signIn();
        final socket = app.sockets.single;
        await app.hide(as: hiddenAs, direct: direct);
        final pingsBefore = socket.pings;
        await app.returnToApp(direct: direct);
        expect(socket.pings, pingsBefore + 1);

        await app.elapse(const Duration(seconds: 1));
        expect(
          app.catchUps.map((catchUp) => catchUp.reason),
          [RealtimeCatchUpReason.appResumed],
        );
        expect(app.sockets, [socket]);
      }),
    );
  }

  testWidgets(
    'losing focus keeps the socket and a running banner delay; only leaving '
    'the screen starts them afresh',
    (tester) => withResumableApp(tester, (app) async {
      await app.signIn();
      app.sockets.single.drop();
      await app.settle();
      // The delay runs from the drop, 8 s before the focus is lost.
      await app.elapse(const Duration(seconds: 8));
      await app.loseAndRegainFocus();
      expect(app.sockets, hasLength(1));
      await app.elapse(const Duration(seconds: 2) - tick);
      expect(app.pausedShown, isFalse);
      await app.elapse(tick);
      expect(app.pausedShown, isTrue, reason: '10 s after the drop');
      expect(app.sockets, hasLength(1));

      await app.hide();
      await app.returnToApp();
      expect(app.sockets, hasLength(2));
    }),
  );
}
