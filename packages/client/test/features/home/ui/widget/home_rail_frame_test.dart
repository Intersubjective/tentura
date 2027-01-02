@Tags(['repo-files'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/home_tab.dart';

import '../../../../support/fake_app_navigator.dart';
import '../../../profile/profile_people_test_fixture.dart';
import '../rail_expectations.dart';

Future<void> _pump(
  WidgetTester tester, {
  Size size = expandedWindow,
  ThemeData? theme,
  ProfileCubit? viewer,
  Locale locale = const Locale('en'),
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      builder: (_, child) => viewer == null
          ? child!
          : BlocProvider.value(value: viewer, child: child),
      theme: theme ?? TenturaTheme.light(),
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: const TenturaResponsiveScope(
        child: HomeRailFrame(
          selectedTab: HomeTab.work,
          child: Scaffold(body: Text('Request detail')),
        ),
      ),
    ),
  );
}

void main() {
  for (final (locale, labels) in const [
    (Locale('en'), ['Chat', 'Request', 'Person']),
    (Locale('ru'), ['Чат', 'Запрос', 'Человек']),
  ]) {
    testWidgets('1440×900 $locale rail opens each creation flow', (
      tester,
    ) async {
      await withWireOwnProfile(tester, (viewer, sent) async {
        final navigator = registerFakeAppNavigator();
        await _pump(tester, locale: locale, viewer: viewer);
        await tester.pumpAndSettle();
        for (final label in labels) {
          await tester.tap(railFab);
          await tester.pumpAndSettle();
          expect(
            tester
                .widgetList<TenturaMenuItemLabel>(
                  find.byType(TenturaMenuItemLabel),
                )
                .map((item) => item.label),
            labels,
          );
          await tester.tap(find.text(label));
          await tester.pumpAndSettle();
        }
        expect(navigator.named('createPost'), hasLength(1));
        expect(navigator.named('createBeacon'), hasLength(1));
        final l10n = lookupL10n(locale);
        expect(find.text(l10n.personCreateTitle), findsOneWidget);
        expect(personNameField(l10n), findsOneWidget);
        expectNoInviteWrite(sent);
        expect(tester.takeException(), isNull);
      }, surface: expandedWindow);
    });
  }

  for (final (size, extended) in [
    (regularWindow, false),
    (expandedWindow, true),
  ]) {
    testWidgets(
      'pushed route shows all rail labels at ${size.width.toInt()} pixels',
      (tester) async {
        await _pump(tester, size: size);
        expectRailWidth(tester, extended: extended);
      },
    );

    testWidgets(
      'pushed route has a styled create FAB at ${size.width.toInt()} pixels',
      (tester) async {
        final navigator = registerFakeAppNavigator();
        final locale = extended ? const Locale('ru') : const Locale('en');
        await _pump(tester, size: size, locale: locale);
        expectRailFab(tester);
        final l10n = lookupL10n(locale);
        final name = extended ? l10n.buttonCreate : l10n.newBeacon;
        expect(find.bySemanticsLabel(name), findsOneWidget);
        expect(railCreate(name).hitTestable(), findsOneWidget);
        await tester.tap(railCreate(name));
        await tester.pumpAndSettle();
        if (extended) {
          await tester.tap(find.text(l10n.postCreateMenuRequest));
          await tester.pumpAndSettle();
        }
        expect(navigator.intents, [const NavIntent('createBeacon')]);
      },
    );
  }

  testWidgets('pushed route emphasizes the selected Requests destination', (
    tester,
  ) async {
    await _pump(tester, size: regularWindow);
    expectRailSelection(tester);
  });

  for (final (mode, theme) in [
    ('light', TenturaTheme.light()),
    ('dark', TenturaTheme.dark()),
  ]) {
    for (final size in [regularWindow, expandedWindow]) {
      testWidgets(
        '$mode pushed route and its rail share the frame color at ${size.width.toInt()} pixels',
        (tester) async {
          await _pump(tester, size: size, theme: theme);
          expectRailAndPaneFrame(tester);
        },
      );
    }
  }

  testWidgets(
    'a short Russian pushed route can scroll to every rail control and open Profile',
    (tester) async {
      final navigator = registerFakeAppNavigator();
      await _pump(tester, size: shortWindow, locale: const Locale('ru'));
      await revealShortRailControls(tester);
      await tester.tap(railLabel('Профиль'));
      await tester.pump();
      expect(navigator.intents, [
        const NavIntent('openHomeTab', {'tab': HomeTab.me}),
      ]);
    },
  );
}
