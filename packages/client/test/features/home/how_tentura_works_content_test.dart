import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/home/ui/widget/how_tentura_works_content.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/home_tab.dart';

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
  group('HowTenturaWorksContent', () {
    final en = lookupL10n(const Locale('en'));
    final rows = [
      (en.myWork, en.orientationWhereWork, HomeTab.work),
      (en.inbox, en.orientationWhereInbox, HomeTab.inbox),
      (
        en.constellationNavLabel,
        en.orientationWhereField,
        HomeTab.constellation,
      ),
      (en.network, en.orientationWhereNetwork, HomeTab.network),
    ];

    testWidgets('one named button per orientation row', (tester) async {
      await _pumpContent(
        tester,
        title: _title,
        intro: _intro,
        onOpenTab: (_) {},
      );

      expect(find.byIcon(Icons.chevron_right), findsNWidgets(4));
      for (final (label, description, _) in rows) {
        expect(find.text(description), findsOneWidget);
        final name = en.orientationWhereSemantics(label, description);
        final nodes = find.semantics.byLabel(name).evaluate();
        expect(nodes, hasLength(1));
        final node = tester.getSemantics(find.bySemanticsLabel(name));
        final data = node.getSemanticsData();
        expect(node.label, name);
        expect(data.flagsCollection.isButton, isTrue);
        expect(data.hasAction(SemanticsAction.tap), isTrue);
        expect(node.childrenCount, 0);
        expect(find.semantics.byLabel(label).evaluate(), isEmpty);
        expect(find.semantics.byLabel(description).evaluate(), isEmpty);
        final tile = find.ancestor(
          of: find.text(description),
          matching: find.byType(TenturaMenuTile),
        );
        expect(tile, findsOneWidget);
        expect(
          find.descendant(of: tile, matching: find.byIcon(Icons.chevron_right)),
          findsOneWidget,
        );
      }
    });

    testWidgets('orientation tiles open their corresponding tabs', (
      tester,
    ) async {
      final opened = <HomeTab>[];
      await _pumpContent(
        tester,
        title: _title,
        intro: _intro,
        onOpenTab: opened.add,
      );

      for (final (label, description, tab) in rows) {
        final row = find.bySemanticsLabel(
          en.orientationWhereSemantics(label, description),
        );
        await tester.tap(row);
        await tester.pumpAndSettle();
        expect(opened.last, tab);
      }

      expect(opened, [
        HomeTab.work,
        HomeTab.inbox,
        HomeTab.constellation,
        HomeTab.network,
      ]);
      expect(find.byType(TenturaMenuTile), findsNWidgets(4));
    });

    testWidgets('every orientation tile meets the minimum row height', (
      tester,
    ) async {
      await _pumpContent(
        tester,
        title: _title,
        intro: _intro,
        onOpenTab: (_) {},
      );

      final tiles = find.byType(TenturaMenuTile);
      expect(tiles, findsNWidgets(4));
      for (final element in tiles.evaluate()) {
        final tile = find.byWidget(element.widget);
        final tt = tester.element(tile).tt;
        expect(
          tester.getSize(tile).height,
          greaterThanOrEqualTo(
            math.max(tt.buttonHeight, kMinInteractiveDimension),
          ),
        );
      }
    });

    testWidgets('orientation tiles without callbacks are read-only', (
      tester,
    ) async {
      await _pumpContent(tester, title: _title, intro: _intro, onOpenTab: null);

      expect(
        tester
            .widgetList<InkWell>(find.byType(InkWell))
            .where(
              (inkWell) => inkWell.onTap != null,
            ),
        isEmpty,
      );
      for (final (label, description, _) in rows) {
        final row = find.bySemanticsLabel(
          en.orientationWhereSemantics(label, description),
        );
        final data = tester.getSemantics(row).getSemanticsData();
        expect(data.flagsCollection.isButton, isFalse);
        expect(data.hasAction(SemanticsAction.tap), isFalse);
        await tester.tap(row, warnIfMissed: false);
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
      expect(find.byType(TenturaMenuTile), findsNWidgets(4));
    });

    testWidgets(
      'renders at text scale 2.0 in a 375x667 surface without overflow',
      (
        tester,
      ) async {
        for (final locale in [const Locale('en'), const Locale('ru')]) {
          await _pumpContent(
            tester,
            title: _title,
            intro: _intro,
            onOpenTab: (_) {},
            surfaceSize: const Size(375, 667),
            textScaler: const TextScaler.linear(2),
            scrollable: true,
            locale: locale,
          );

          final l10n = lookupL10n(locale);
          expect(tester.takeException(), isNull);
          expect(find.text(l10n.orientationHowStep1), findsOneWidget);
          expect(find.text(l10n.orientationWhereNetwork), findsOneWidget);
        }
        expect(find.byType(TenturaMenuTile), findsNWidgets(4));
      },
    );
  });
}
