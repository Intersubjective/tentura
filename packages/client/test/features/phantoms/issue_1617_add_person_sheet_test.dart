import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/home/ui/widget/home_rail_layout.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';

import '../../support/people_tags_widget_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import 'fixtures/open_add_person.dart';

const _launchLabel = 'Open add person';

final class _EmptyWire {
  final sent = <WireSent>[];
  Future<Map<String, dynamic>> respond(WireSent call) async => {};
}

Future<void> _settle(WidgetTester tester) => tester.pumpAndSettle(
  const Duration(milliseconds: 40),
  EnginePhase.sendSemanticsUpdate,
  const Duration(seconds: 3),
);

Finder _nameField(L10n copy) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.labelText == copy.personCreateName,
);

Future<void> _openSheet(
  WidgetTester tester, {
  required Size surface,
  Locale locale = const Locale('ru'),
  bool showHomeBar = false,
  Object? initialName = omittedInitialName,
}) async {
  final open = bindAddPerson(
    initialName: initialName,
    position: const ConstellationAnchorPosition(
      xUnits: 1,
      yUnits: 1,
      coordinateSpaceVersion: 1,
    ),
    onImportContacts: (_) async {},
  );
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = surface;
  addTearDown(tester.view.reset);
  final records = _EmptyWire();
  await withRemoteWire(
    {},
    records.sent,
    (remote) async {
      final services = GetIt.I..pushNewScope();
      addTearDown(services.popScope);
      services
        ..registerSingleton<Logger>(Logger.detached('Issue1617AddPerson'))
        ..registerSingleton<PhantomRepositoryPort>(PhantomRepository(remote));

      final launcher = Builder(
        builder: (context) => TextButton(
          onPressed: () => open(context),
          child: const Text(_launchLabel),
        ),
      );
      await tester.pumpPeopleTagsWidget(
        MaterialApp(
          locale: locale,
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: showHomeBar
              ? HomeRailLayout.compact(
                  bottomBar: HomeBottomNavigationBar(
                    selectedIndex: 0,
                    onDestinationSelected: (_) {},
                    destinations: const [
                      HomeNavDestination(
                        icon: Icon(Icons.map_outlined),
                        selectedIcon: Icon(Icons.map),
                        label: 'Карта',
                      ),
                    ],
                  ),
                  child: Navigator(
                    onGenerateRoute: (_) => MaterialPageRoute<void>(
                      builder: (_) => Scaffold(body: launcher),
                    ),
                  ),
                )
              : Scaffold(body: launcher),
        ),
      );
      await tester.tap(find.text(_launchLabel));
      await _settle(tester);
    },
    responseFor: records.respond,
  );
}

void main() {
  group('Prefilled Russian form', () {
    testWidgets(
      'the focused name and enabled save stay above the phone keyboard at 1.3×',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _openSheet(
          tester,
          surface: kPhoneSurface,
          showHomeBar: true,
          initialName: 'Анна',
        );
        final copy = lookupL10n(const Locale('ru'));
        final name = _nameField(copy);
        final input = find.descendant(
          of: name,
          matching: find.byType(EditableText),
        );
        await tester.tap(name);
        await _settle(tester);
        tester.view.viewInsets = const FakeViewPadding(bottom: 307);
        await _settle(tester);
        final editable = tester.widget<EditableText>(input);
        expect(editable.focusNode.hasFocus, isTrue);
        final save = find.widgetWithText(
          FilledButton,
          copy.personCreateAddToMap,
        );
        for (final control in [name, save]) {
          final rect = tester.getRect(control);
          expect(rect.top, greaterThanOrEqualTo(0));
          expect(rect.bottom, lessThanOrEqualTo(kPhoneSurface.height - 307));
        }
        expect(save.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        expect(editable.controller.text, 'Анна');
        expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
      },
    );

    testWidgets(
      'the desktop dialog is centered and shows the name, save and import',
      (tester) async {
        const surface = Size(1280, 800);
        await _openSheet(tester, surface: surface, initialName: 'Анна');
        final copy = lookupL10n(const Locale('ru'));
        final dialog = find.byType(Dialog);
        expect(dialog, findsOneWidget);
        expect(find.byType(BottomSheet), findsNothing);
        expect(
          tester.getCenter(dialog),
          within<Offset>(distance: 1, from: const Offset(640, 400)),
        );
        final name = _nameField(copy);
        final save = find.widgetWithText(
          FilledButton,
          copy.personCreateAddToMap,
        );
        final import = find.widgetWithText(
          TextButton,
          copy.personCreateImportContacts,
        );
        for (final control in [name, save, import]) {
          expect(
            find.descendant(of: dialog, matching: control).hitTestable(),
            findsOneWidget,
          );
        }
        expect(tester.takeException(), isNull);
        expect(
          tester
              .widget<EditableText>(
                find.descendant(of: name, matching: find.byType(EditableText)),
              )
              .controller
              .text,
          'Анна',
        );
        expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
        expect(tester.widget<TextButton>(import).onPressed, isNotNull);
      },
    );
  });

  testWidgets('Add person sheet uses the root navigator over the home bar', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    await _openSheet(
      tester,
      surface: kPhoneSurface,
      showHomeBar: true,
    );
    final sheet = find.byType(TenturaSheetDismissGuard);
    expect(sheet, findsOneWidget);
    final sheetRect = tester.getRect(sheet);
    final bottomBar = find.byType(HomeBottomNavigationBar);
    expect(bottomBar, findsOneWidget);
    expect(sheetRect.bottom, greaterThan(tester.getRect(bottomBar).top));
  });

  testWidgets('sheet title aligns with body copy in Russian at 375×667', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    await _openSheet(tester, surface: kPhoneSurface);
    final copy = lookupL10n(const Locale('ru'));
    final title = find.text(copy.personCreateTitle);
    final subtitle = find.text(copy.personCreateSubtitle);
    expect(title, findsOneWidget);
    expect(subtitle, findsOneWidget);
    expect(
      tester.getRect(title).left,
      closeTo(tester.getRect(subtitle).left, 0.5),
    );
    expect(tester.takeException(), isNull);
  });

  // The soft keyboard either shrinks the window (web) or reports a bottom
  // inset (native). Nothing here scrolls by hand: focusing the field must be
  // enough.
  for (final (label, surface, keyboard) in [
    ('a 375×360 window', const Size(375, 360), 0.0),
    ('a 307 px inset at 375×667', const Size(375, 667), 307.0),
  ]) {
    testWidgets('name field and primary action stay visible with $label', (
      tester,
    ) async {
      await _openSheet(tester, surface: surface, showHomeBar: true);
      final copy = lookupL10n(const Locale('ru'));
      final name = _nameField(copy);
      await tester.tap(name, warnIfMissed: false);
      await _settle(tester);
      tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
      addTearDown(tester.view.resetViewInsets);
      await _settle(tester);
      await tester.enterText(name, 'Анна');
      await _settle(tester);
      final save = find.widgetWithText(FilledButton, copy.personCreateAddToMap);
      for (final control in [name, save]) {
        final rect = tester.getRect(control);
        expect(rect.top, greaterThanOrEqualTo(0));
        expect(rect.bottom, lessThanOrEqualTo(surface.height - keyboard));
      }
      expect(save.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a very short sheet lets the footer scroll, not overflow', (
    tester,
  ) async {
    const surface = Size(375, 360);
    await _openSheet(tester, surface: surface);
    final copy = lookupL10n(const Locale('ru'));
    tester.view.viewInsets = const FakeViewPadding(bottom: 230);
    addTearDown(tester.view.resetViewInsets);
    await _settle(tester);
    final save = find.widgetWithText(FilledButton, copy.personCreateAddToMap);
    await tester.ensureVisible(save);
    await _settle(tester);
    expect(
      tester.getRect(save).bottom,
      lessThanOrEqualTo(surface.height - 230),
    );
    expect(tester.takeException(), isNull);
  });
}
