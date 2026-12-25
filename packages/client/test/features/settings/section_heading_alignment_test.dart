import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/beacon_create/ui/widget/info_tab.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/beacon_create_case_factory.dart';
import '../../support/phone_surface.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../beacon_create/fake_beacon_ports.dart';

void main() {
  testWidgets(
    'Settings section heading shares start edge with its card, RU 375×667',
    (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final l10n = lookupL10n(const Locale('ru'));
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          locale: const Locale('ru'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: TenturaResponsiveScope(
            child: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TenturaMenuGroup(
                      title: l10n.settingsSectionAccount,
                      children: [
                        TenturaMenuTile(
                          icon: Icons.lock_outline,
                          title: 'Способы входа',
                          onTap: () {},
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final title = find.text(l10n.settingsSectionAccount);
      expect(title, findsOneWidget);
      final headingStart = tester.getTopLeft(title).dx;
      final cardStart = tester.getTopLeft(find.byType(Card)).dx;
      expect(headingStart, closeTo(cardStart, .5));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Request composer Details heading shares start edge, RU 375×667',
    (
      tester,
    ) async {
      GetIt.I.registerSingleton<Env>(const Env(googleMapsApiKey: 'test-key'));
      addTearDown(() async {
        if (GetIt.I.isRegistered<Env>()) {
          await GetIt.I.unregister<Env>();
        }
      });

      await usePhoneSurface(tester);
      final l10n = lookupL10n(const Locale('ru'));
      final cubit = BeaconCreateCubit(
        beaconCreateCase: buildBeaconCreateCase(beacons: FakeBeaconWritePort()),
        effects: FakeUiEffectPort(),
      );
      addTearDown(cubit.close);

      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          locale: const Locale('ru'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: TenturaResponsiveScope(
            child: Scaffold(
              body: BlocProvider<BeaconCreateCubit>.value(
                value: cubit,
                child: const Form(child: InfoTab()),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text(l10n.beaconCreateDetailsLabel),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      final heading = find.text(l10n.beaconCreateDetailsLabel);
      expect(heading, findsOneWidget);
      expect(l10n.beaconCreateDetailsLabel, 'Детали');
      final group = find.ancestor(
        of: heading,
        matching: find.byType(TenturaMenuGroup),
      );
      final card = find.descendant(of: group, matching: find.byType(Card));
      expect(card, findsOneWidget);
      expect(
        tester.getTopLeft(heading).dx,
        closeTo(tester.getTopLeft(card).dx, .5),
      );
      expect(tester.takeException(), isNull);
    },
  );
}
