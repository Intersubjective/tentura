import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/ui/bloc/realtime_status_cubit.dart';

import '../../support/app_resume_harness.dart';

/// The connection drops while the app is away. Coming back must reconnect at
/// once, and the outage banners get their normal delay counted from the return.
void main() {
  const tick = Duration(milliseconds: 1);

  for (final (label, away) in const [
    ('5 s', Duration(seconds: 5)),
    ('10 min', Duration(minutes: 10)),
  ]) {
    group('Returning after $label with a connection dropped meanwhile', () {
      testWidgets(
        'reconnects at once and stays quiet when the server answers in time',
        (tester) => withResumableApp(tester, (app) async {
          await app.signIn();
          await app.hide();
          await app.loseServer();
          await app.elapse(away);

          final socketsBefore = app.sockets.length;
          await app.returnToApp();
          expect(
            app.sockets,
            hasLength(socketsBefore + 1),
            reason: 'The replacement connection must not wait for a timer',
          );

          await app.elapse(const Duration(seconds: 1));
          app.serverReachable = true;
          await app.connect(app.sockets.last);
          await app.elapse(kRealtimePausedNoticeDelay * 2);

          expect(app.reachability.isOnline, isTrue);
          expect(
            app.outageEverShown,
            isFalse,
            reason: 'The outage ended within the grace period',
          );
        }),
      );

      testWidgets(
        'shows the outage banners after their normal delays from the return '
        'when the server stays unreachable',
        (tester) => withResumableApp(tester, (app) async {
          await app.signIn();
          await app.hide();
          await app.loseServer();
          await app.elapse(away);
          await app.returnToApp();
          app.sockets.last.drop();
          await app.settle();

          await app.elapse(kOfflineBannerShowDelay - tick);
          expect(app.outageEverShown, isFalse);
          await app.elapse(tick);
          expect(app.offlineShown, isTrue);
          expect(app.pausedShown, isFalse);

          await app.elapse(
            kRealtimePausedNoticeDelay - kOfflineBannerShowDelay - tick,
          );
          expect(app.pausedShown, isFalse);
          await app.elapse(tick);
          expect(app.pausedShown, isTrue);
          expect(app.offlineShown, isTrue);
        }),
      );
    });
  }
}
