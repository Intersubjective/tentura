import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/data/service/invalidation_service.dart';
import 'package:tentura/data/service/network_reachability.dart';
import 'package:tentura/data/service/network_reachability_browser_web.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/ui/bloc/realtime_status_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/realtime_status_presenter.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'browser offline and online events announce the connectivity status',
    (tester) async {
      final realtime = InvalidationService.forTesting(const Stream.empty());
      addTearDown(realtime.dispose);
      final reachability = NetworkReachability.forTesting(
        browserOnline: browserOnlineChanges(),
      );
      addTearDown(reachability.dispose);
      final cubit = RealtimeStatusCubit.forTesting(
        RealtimeSyncCase(realtime),
        pausedDelay: kRealtimePausedNoticeDelay,
        offlineBannerDelay: Duration.zero,
        reachability: reachability,
      );
      addTearDown(cubit.close);
      const locale = Locale('ru');
      final l10n = lookupL10n(locale);
      await tester.pumpWidget(
        BlocProvider.value(
          value: cubit,
          child: MaterialApp(
            locale: locale,
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: const Scaffold(
              body: RealtimeStatusPresenter(child: SizedBox.expand()),
            ),
          ),
        ),
      );

      final announcements = <String>[];
      for (final (event, copy) in [
        ('offline', l10n.connectivityOfflineBanner),
        ('online', l10n.connectivityBackOnlineBanner),
      ]) {
        web.window.dispatchEvent(web.Event(event));
        await tester.pump();
        await tester.pump();
        final message = find.text(copy);
        expect(message, findsOneWidget);
        for (var node = tester.getSemantics(message); ; node = node.parent!) {
          if (node.getSemanticsData().flagsCollection.isLiveRegion) {
            announcements.add(copy);
            break;
          }
          if (node.parent == null) break;
        }
      }
      expect(announcements, [
        l10n.connectivityOfflineBanner,
        l10n.connectivityBackOnlineBanner,
      ]);
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );
}
