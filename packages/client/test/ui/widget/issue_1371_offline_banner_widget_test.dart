import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/data/service/network_reachability.dart';
import 'package:tentura/design_system/components/tentura_circular_progress.dart';
import 'package:tentura/design_system/tentura_theme.dart';
import 'package:tentura/domain/entity/realtime/realtime_connection_status.dart';
import 'package:tentura/ui/bloc/realtime_status_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/realtime_status_presenter.dart';

import '../../support/phone_surface.dart';
import '../../support/test_realtime_sync.dart';

const _authenticated = RealtimeConnectionStatus(
  connectionEpoch: 1,
  phase: RealtimeConnectionPhase.authenticated,
  accountId: 'U-me',
);

void main() {
  testWidgets(
    'offline banner shows spinner and RU copy at phone width (#1371)',
    (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final l10n = lookupL10n(const Locale('ru'));
      final realtime = buildTestRealtimeSync();
      final reachability = NetworkReachability.forTesting();
      final cubit = RealtimeStatusCubit.forTesting(
        realtime.case_,
        pausedDelay: Duration.zero,
        offlineBannerDelay: Duration.zero,
        reachability: reachability,
      );
      addTearDown(() async {
        await cubit.close();
        await reachability.dispose();
        await realtime.port.dispose();
      });

      await tester.pumpWidget(
        BlocProvider.value(
          value: cubit,
          child: MaterialApp(
            locale: const Locale('ru'),
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: const RealtimeStatusPresenter(child: Placeholder()),
          ),
        ),
      );
      realtime.port.emitStatus(_authenticated);
      await tester.pump();

      reachability.reportTransportFailure();
      await tester.pump(const Duration(milliseconds: 16));

      expect(find.text(l10n.connectivityOfflineBanner), findsOneWidget);
      expect(find.byType(TenturaCircularProgress), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );
}
