import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/home/ui/widget/how_tentura_works_content.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/home_tab.dart';

import '../../support/orientation_rows.dart';
import '../../support/typography_expectations.dart';

const _title = 'Welcome to Tentura';
const _intro =
    'Someone you know vouched for you. Tentura is where people get things done.';

Future<void> _pumpContent(
  WidgetTester tester, {
  required String title,
  required String intro,
  void Function(HomeTab)? onOpenTab,
  Size surfaceSize = const Size(800, 1200),
  TextScaler textScaler = TextScaler.noScaling,
  bool scrollable = false,
  Locale locale = const Locale('en'),
}) async {
  tester.view
    ..physicalSize = surfaceSize
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final content = HowTenturaWorksContent(
    title: title,
    intro: intro,
    onOpenTab: onOpenTab,
  );

  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      locale: locale,
      home: MediaQuery(
        data: MediaQueryData(
          size: surfaceSize,
          textScaler: textScaler,
        ),
        child: Scaffold(
          body: scrollable
              ? SingleChildScrollView(
                  child: SizedBox(
                    width: surfaceSize.width,
                    child: content,
                  ),
                )
              : content,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadBundledBodyFont);
  for (final locale in const [Locale('en'), Locale('ru')]) {
    final ru = locale.languageCode == 'ru';
    final names = [
      for (final (en, ruName, _) in orientationDestinations)
        if (ru) ruName else en,
    ];
    for (final interactive in [true, false]) {
      testWidgets(
        'the five $locale orientation rows are ${interactive ? 'named buttons' : 'read-only text'}',
        (tester) async {
          final opened = <HomeTab>[];
          await _pumpContent(
            tester,
            title: _title,
            intro: _intro,
            onOpenTab: interactive ? opened.add : null,
            surfaceSize: const Size(375, 667),
            textScaler: const TextScaler.linear(2),
            scrollable: true,
            locale: locale,
          );
          expect(tester.takeException(), isNull);
          expect(
            tester
                .widgetList<TenturaMenuTile>(orientationRows)
                .map((w) => w.title),
            names,
          );
          for (final (index, name) in names.indexed) {
            final row = orientationRow(name);
            final description = tester.widget<TenturaMenuTile>(row).subtitle;
            expect(description, isNotNull);
            expect(description!.trim(), isNotEmpty);
            if (index == 4) {
              expect(description, contains(ru ? 'Мои люди' : 'My People'));
            }
            final visibleDescription = find.descendant(
              of: row,
              matching: find.text(description),
            );
            expect(visibleDescription, findsOneWidget);
            await tester.ensureVisible(row);
            await tester.pumpAndSettle();
            expect(row.hitTestable(), findsOneWidget);
            expect(
              tester.getSize(row).height,
              greaterThanOrEqualTo(
                math.max(
                  tester.element(row).tt.buttonHeight,
                  kMinInteractiveDimension,
                ),
              ),
            );
            final nameAndDescription = '$name: $description';
            final match = find.bySemanticsLabel(nameAndDescription);
            expect(match, findsOneWidget);
            final node = tester.getSemantics(match);
            final data = node.getSemanticsData();
            expect(node.label, nameAndDescription);
            expect(data.flagsCollection.isButton, interactive);
            expect(data.hasAction(SemanticsAction.tap), interactive);
            expect(node.childrenCount, 0);
            expect(find.bySemanticsLabel(name), findsNothing);
            expect(find.bySemanticsLabel(description), findsNothing);
            await tester.tap(row, warnIfMissed: interactive);
            await tester.pumpAndSettle();
            expect(
              opened,
              interactive
                  ? orientationDestinations.take(index + 1).map((d) => d.$3)
                  : isEmpty,
            );
            expect(tester.takeException(), isNull);
          }
        },
      );
    }
  }
}
