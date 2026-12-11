// #444: the Request status sheet had no Cancel or ✕.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_status_bottom_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'beacon_view_case_test_support.dart';
import 'beacon_view_initial_load_test.dart';

void main() {
  _testHeader(
    kPhoneSurface,
    const Locale('ru'),
    'Расширенные изменения. Для обычных изменений используйте основное действие в запросе.',
  );
  _testHeader(
    const Size(1280, 800),
    const Locale('en'),
    'Advanced changes. For routine changes, use the main action on the Request.',
  );
}

void _testHeader(Size size, Locale locale, String hint) {
  const author = Profile(id: 'Uauthor', displayName: 'Author');
  const beaconId = 'Bstatus01';

  testWidgets('the status header and Close work at $size', (tester) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final cubit = (await tester.runAsync(() async {
      final cubit = BeaconViewCubit(
        id: beaconId,
        myProfile: author,
        beaconViewCase: buildTestBeaconViewCase(
          beaconRepo: TrackingBeaconRepository()
            ..fetchByIdHandler = (_) async => Beacon(
              id: beaconId,
              title: 'Status beacon',
              createdAt: DateTime.utc(2026),
              updatedAt: DateTime.utc(2026),
              author: author,
            ),
        ),
        effects: FakeUiEffectPort(),
      );
      await pumpUntil(cubit.stream, () => cubit.state.beaconContextLoaded);
      return cubit;
    }))!;
    addTearDown(cubit.close);
    final l10n = lookupL10n(locale);

    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: locale,
        home: MediaQuery(
          data: MediaQueryData(size: size),
          child: TenturaResponsiveScope(
            child: Scaffold(
              body: Builder(
                builder: (ctx) => TextButton(
                  onPressed: () => showBeaconViewUpdateStatusSheet(
                    ctx,
                    cubit.state,
                    cubit,
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.beaconStatusSheetTitle), findsOneWidget);
    expect(
      tester.widget<TenturaSheetHeader>(find.byType(TenturaSheetHeader)).title,
      l10n.beaconStatusSheetTitle,
    );

    expect(find.text(hint), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip(l10n.buttonClose));
    await tester.pumpAndSettle();

    expect(find.text(l10n.beaconStatusSheetTitle), findsNothing);
  });
}
