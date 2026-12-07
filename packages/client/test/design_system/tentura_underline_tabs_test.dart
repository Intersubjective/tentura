import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../support/count_badge_expectations.dart';
import '../support/phone_surface.dart';

Widget _tabsHarness({
  required Widget child,
  required double width,
  WindowClass? windowClass,
}) {
  final wc = windowClass ?? windowClassForWidth(width);
  final baseTheme = TenturaTheme.light();
  final tokens = (baseTheme.extension<TenturaTokens>() ?? TenturaTokens.light)
      .applyWindowClass(wc);
  return MaterialApp(
    theme: baseTheme.copyWith(
      extensions: [
        tokens,
        ...baseTheme.extensions.values.where((e) => e is! TenturaTokens),
      ],
    ),
    home: MediaQuery(
      data: MediaQueryData(size: Size(width, 800)),
      child: Scaffold(body: child),
    ),
  );
}

void main() {
  group('Component styling', () {
    Future<void> pumpCount(WidgetTester tester, {double scale = 1}) =>
        tester.pumpWidget(
          MaterialApp(
            theme: TenturaTheme.light(),
            locale: const Locale('ru'),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(scale),
              ),
              child: child!,
            ),
            home: Scaffold(
              body: TenturaUnderlineTabs(
                tabs: const ['Люди', 'План'],
                selectedIndex: 1,
                onChanged: (_) {},
                badges: const [7, null],
              ),
            ),
          ),
        );

    testWidgets('a tab count defaults to the neutral count badge', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      await pumpCount(tester);

      final badge = countBadgeWithLabel('7');
      final tokens = tester.element(badge).tt;
      expectCountBadge(
        tester,
        badge: badge,
        count: '7',
        background: tokens.neutralCounter,
        foreground: tokens.onNeutralCounter,
      );
    });

    testWidgets(
      'a count badge keeps a 20 px minimum and grows to fit 2× text',
      (
        tester,
      ) async {
        await usePhoneSurface(tester);
        await pumpCount(tester);
        final badge = countBadgeWithLabel('7');
        final pill = countBadgePill(badge);
        final naturalHeight = tester.getSize(pill).height;

        await pumpCount(tester, scale: 0.5);
        final smallTextWidth = tester.getSize(pill).width;

        await pumpCount(tester, scale: 2);
        final label = find.descendant(of: badge, matching: find.text('7'));
        final paragraph = tester.renderObject<RenderParagraph>(label);
        final style = paragraph.text.style!;
        final badgeRect = tester.getRect(pill);
        final labelRect = tester.getRect(label);
        final painter = TextPainter(
          text: paragraph.text,
          textDirection: TextDirection.ltr,
          textScaler: const TextScaler.linear(2),
        )..layout();
        addTearDown(painter.dispose);

        expect(
          paragraph.textScaler.scale(style.fontSize!),
          style.fontSize! * 2,
        );
        expect(badgeRect.height, greaterThan(naturalHeight));
        expect(labelRect.height, greaterThanOrEqualTo(painter.height));
        expect(labelRect.width, greaterThanOrEqualTo(painter.width));
        expect(badgeRect.top, lessThanOrEqualTo(labelRect.top));
        expect(badgeRect.bottom, greaterThanOrEqualTo(labelRect.bottom));
        expect(badgeRect.left, lessThanOrEqualTo(labelRect.left));
        expect(badgeRect.right, greaterThanOrEqualTo(labelRect.right));
        expect(naturalHeight, greaterThanOrEqualTo(20));
        expect(smallTextWidth, greaterThanOrEqualTo(20));
        expect(tester.takeException(), isNull);
      },
    );
  });

  testWidgets(
    'TenturaUnderlineTabs attention uses AnimatedBuilder when motion enabled',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          home: Scaffold(
            body: TenturaUnderlineTabs(
              tabs: const ['A', 'B', 'C'],
              selectedIndex: 1,
              onChanged: (_) {},
              attentionIndex: 1,
              attentionActive: true,
            ),
          ),
        ),
      );
      await tester.pump();
      final tabsFinder = find.byType(TenturaUnderlineTabs);
      expect(tabsFinder, findsOneWidget);
      expect(
        find.descendant(
          of: tabsFinder,
          matching: find.byType(AnimatedBuilder),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'TenturaUnderlineTabs attention skips AnimatedBuilder when disableAnimations',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Scaffold(
              body: TenturaUnderlineTabs(
                tabs: const ['A', 'B', 'C'],
                selectedIndex: 1,
                onChanged: (_) {},
                attentionIndex: 1,
                attentionActive: true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final tabsFinder = find.byType(TenturaUnderlineTabs);
      expect(tabsFinder, findsOneWidget);
      expect(
        find.descendant(
          of: tabsFinder,
          matching: find.byType(AnimatedBuilder),
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'TenturaUnderlineTabs shows primary and secondary badge on same tab',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          home: Scaffold(
            body: TenturaUnderlineTabs(
              tabs: const ['A', 'B', 'C'],
              selectedIndex: 1,
              onChanged: (_) {},
              badges: const [null, 2, null],
              secondaryBadges: const [null, 3, null],
            ),
          ),
        ),
      );
      await tester.pump();
      final tabsFinder = find.byType(TenturaUnderlineTabs);
      expect(tabsFinder, findsOneWidget);
      expect(
        find.descendant(of: tabsFinder, matching: find.text('2')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: tabsFinder, matching: find.text('3')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'TenturaUnderlineTabs primary badge can opt into attention',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          home: Scaffold(
            body: TenturaUnderlineTabs(
              tabs: const ['A', 'B', 'C'],
              selectedIndex: 1,
              onChanged: (_) {},
              badges: const [null, 2, null],
              attentionBadgeTabs: const {1},
            ),
          ),
        ),
      );
      await tester.pump();

      final badge = countBadgePill(countBadgeWithLabel('2'));
      expect(
        tester.widget<DecoratedBox>(badge).decoration,
        isA<BoxDecoration>().having(
          (decoration) => decoration.color,
          'color',
          TenturaTokens.light.attentionCounter,
        ),
      );
    },
  );

  testWidgets(
    'TenturaUnderlineTabs plainText counts skip TenturaCountBadge',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          home: Scaffold(
            body: TenturaUnderlineTabs(
              tabs: const ['A', 'B'],
              selectedIndex: 0,
              onChanged: (_) {},
              badges: const [4, null],
              countStyle: TenturaTabCountStyle.plainText,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(TenturaCountBadge), findsNothing);
      expect(find.text('4'), findsOneWidget);
    },
  );

  testWidgets(
    'TenturaUnderlineTabs with icons shows labels when wide enough',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          home: Scaffold(
            body: SizedBox(
              width: 600,
              child: TenturaUnderlineTabs(
                tabs: const ['Threads', 'People', 'Log'],
                icons: const [
                  Icons.forum_outlined,
                  Icons.people_outline,
                  Icons.history_outlined,
                ],
                selectedIndex: 0,
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Threads'), findsOneWidget);
      expect(find.text('People'), findsOneWidget);
      expect(find.text('Log'), findsOneWidget);
      expect(find.byIcon(Icons.forum_outlined), findsOneWidget);
      expect(find.byIcon(Icons.people_outline), findsOneWidget);
      expect(find.byIcon(Icons.history_outlined), findsOneWidget);
    },
  );

  testWidgets(
    'TenturaUnderlineTabs with icons hides labels when slots are tight',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          home: Scaffold(
            body: SizedBox(
              width: 240,
              child: TenturaUnderlineTabs(
                tabs: const ['Threads', 'People', 'Journal'],
                icons: const [
                  Icons.forum_outlined,
                  Icons.people_outline,
                  Icons.history_outlined,
                ],
                selectedIndex: 0,
                onChanged: (_) {},
                badges: const [null, 2, null],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Threads'), findsNothing);
      expect(find.text('People'), findsNothing);
      expect(find.text('Journal'), findsNothing);
      expect(find.byIcon(Icons.forum_outlined), findsOneWidget);
      expect(find.byIcon(Icons.people_outline), findsOneWidget);
      expect(find.byIcon(Icons.history_outlined), findsOneWidget);
      expect(find.byType(TenturaCountBadge), findsOneWidget);

      final threadsSemantics = tester.getSemantics(
        find.byIcon(Icons.forum_outlined),
      );
      expect(
        threadsSemantics.label,
        contains('Threads'),
      );
    },
  );

  testWidgets(
    'TenturaUnderlineTabs badges do not force label hide when icon+text fits',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          home: Scaffold(
            body: SizedBox(
              width: 600,
              child: TenturaUnderlineTabs(
                tabs: const ['Threads', 'People', 'Log'],
                icons: const [
                  Icons.forum_outlined,
                  Icons.people_outline,
                  Icons.history_outlined,
                ],
                selectedIndex: 1,
                onChanged: (_) {},
                badges: const [null, 2, null],
                secondaryBadges: const [null, 3, null],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Threads'), findsOneWidget);
      expect(find.text('People'), findsOneWidget);
      expect(find.text('Log'), findsOneWidget);
      expect(find.byType(TenturaCountBadge), findsNWidgets(2));
    },
  );

  testWidgets(
    'TenturaUnderlineTabs without icons keeps text when narrow',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          home: Scaffold(
            body: SizedBox(
              width: 180,
              child: TenturaUnderlineTabs(
                tabs: const ['Threads', 'People', 'Journal'],
                selectedIndex: 0,
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Threads'), findsOneWidget);
      expect(find.text('People'), findsOneWidget);
      expect(find.text('Journal'), findsOneWidget);
      expect(find.byType(Icon), findsNothing);
    },
  );

  testWidgets(
    'TenturaUnderlineTabs without compactIconTabs keeps equal-width Expanded cells',
    (tester) async {
      await tester.pumpWidget(
        _tabsHarness(
          width: 400,
          child: SizedBox(
            width: 400,
            child: TenturaUnderlineTabs(
              tabs: const ['One', 'Two', 'Three'],
              icons: const [
                Icons.star_outline,
                Icons.favorite_outline,
                Icons.history_outlined,
              ],
              selectedIndex: 0,
              onChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();

      final inkWells = tester.renderObjectList<RenderBox>(
        find.descendant(
          of: find.byType(TenturaUnderlineTabs),
          matching: find.byType(InkWell),
        ),
      );
      expect(inkWells.length, 3);
      final widths = inkWells.map((box) => box.size.width).toList();
      expect(widths[0], closeTo(400 / 3, 0.01));
      expect(widths[1], closeTo(400 / 3, 0.01));
      expect(widths[2], closeTo(400 / 3, 0.01));
    },
  );

  testWidgets(
    'TenturaUnderlineTabs compactIconTabs uses tabCompactWidth and hides label',
    (tester) async {
      await tester.pumpWidget(
        _tabsHarness(
          width: 360,
          child: SizedBox(
            width: 360,
            child: TenturaUnderlineTabs(
              tabs: const ['Now', 'Chat', 'People'],
              icons: const [
                Icons.bolt_outlined,
                Icons.forum_outlined,
                Icons.people_outline,
              ],
              compactIconTabs: const {2},
              selectedIndex: 2,
              onChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();

      final tt = TenturaTokens.light.applyWindowClass(WindowClass.compact);
      expect(find.text('People'), findsNothing);
      expect(find.text('Now'), findsOneWidget);
      expect(find.text('Chat'), findsOneWidget);

      final peopleIcon = find.byIcon(Icons.people_outline);
      final peopleInkWell = tester.renderObject<RenderBox>(
        find.ancestor(of: peopleIcon, matching: find.byType(InkWell)),
      );
      expect(peopleInkWell.size.width, tt.tabCompactWidth);

      final inkWells = tester.renderObjectList<RenderBox>(
        find.descendant(
          of: find.byType(TenturaUnderlineTabs),
          matching: find.byType(InkWell),
        ),
      );
      final flexWidths = inkWells
          .map((box) => box.size.width)
          .where((w) => w != tt.tabCompactWidth)
          .toList();
      expect(flexWidths.length, 2);
      expect(flexWidths[0], closeTo(flexWidths[1], 0.01));
      expect(
        flexWidths[0] + flexWidths[1] + tt.tabCompactWidth,
        closeTo(360, 0.01),
      );
    },
  );

  testWidgets(
    'TenturaUnderlineTabs compactIconTabs exposes tooltip and semantics',
    (tester) async {
      await tester.pumpWidget(
        _tabsHarness(
          width: 360,
          child: TenturaUnderlineTabs(
            tabs: const ['Now', 'Chat', 'People'],
            icons: const [
              Icons.bolt_outlined,
              Icons.forum_outlined,
              Icons.people_outline,
            ],
            compactIconTabs: const {2},
            selectedIndex: 1,
            onChanged: (_) {},
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(Tooltip), findsOneWidget);
      final tooltip = tester.widget<Tooltip>(find.byType(Tooltip));
      expect(tooltip.message, 'People');

      final peopleSemantics = tester.getSemantics(
        find.byIcon(Icons.people_outline),
      );
      expect(peopleSemantics.label, contains('People'));
      expect(peopleSemantics.hasFlag(SemanticsFlag.isButton), isTrue);
      expect(peopleSemantics.hasFlag(SemanticsFlag.isSelected), isFalse);
    },
  );

  testWidgets(
    'TenturaUnderlineTabs compactIconTabs selected exposes selected semantics',
    (tester) async {
      await tester.pumpWidget(
        _tabsHarness(
          width: 360,
          child: TenturaUnderlineTabs(
            tabs: const ['Now', 'Chat', 'People'],
            icons: const [
              Icons.bolt_outlined,
              Icons.forum_outlined,
              Icons.people_outline,
            ],
            compactIconTabs: const {2},
            selectedIndex: 2,
            onChanged: (_) {},
          ),
        ),
      );
      await tester.pump();

      final peopleSemantics = tester.getSemantics(
        find.byIcon(Icons.people_outline),
      );
      expect(peopleSemantics.hasFlag(SemanticsFlag.isSelected), isTrue);
    },
  );

  testWidgets(
    'TenturaUnderlineTabs _labelsFit reserves compact slot so flex labels show',
    (tester) async {
      // Without the fixed slot, three equal columns would hide all labels.
      await tester.pumpWidget(
        _tabsHarness(
          width: 280,
          child: SizedBox(
            width: 280,
            child: TenturaUnderlineTabs(
              tabs: const ['Now', 'Chat', 'People'],
              icons: const [
                Icons.bolt_outlined,
                Icons.forum_outlined,
                Icons.people_outline,
              ],
              compactIconTabs: const {2},
              selectedIndex: 0,
              onChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Now'), findsOneWidget);
      expect(find.text('Chat'), findsOneWidget);
      expect(find.text('People'), findsNothing);
    },
  );

  testWidgets(
    'TenturaUnderlineTabs compactIconTabs badge overlay prefers primary',
    (tester) async {
      await tester.pumpWidget(
        _tabsHarness(
          width: 360,
          child: TenturaUnderlineTabs(
            tabs: const ['Now', 'Chat', 'People'],
            icons: const [
              Icons.bolt_outlined,
              Icons.forum_outlined,
              Icons.people_outline,
            ],
            compactIconTabs: const {2},
            selectedIndex: 0,
            onChanged: (_) {},
            badges: const [null, null, 2],
            secondaryBadges: const [null, null, 3],
            attentionBadgeTabs: const {2},
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(TenturaCountBadge), findsOneWidget);
      final badge = countBadgePill(countBadgeWithLabel('2'));
      expect(
        tester.widget<DecoratedBox>(badge).decoration,
        isA<BoxDecoration>().having(
          (decoration) => decoration.color,
          'color',
          TenturaTokens.light.attentionCounter,
        ),
      );
      expect(find.text('3'), findsNothing);
    },
  );

  testWidgets(
    'TenturaUnderlineTabs compactIconTabs badge overlay shows secondary alone',
    (tester) async {
      await tester.pumpWidget(
        _tabsHarness(
          width: 360,
          child: TenturaUnderlineTabs(
            tabs: const ['Now', 'Chat', 'People'],
            icons: const [
              Icons.bolt_outlined,
              Icons.forum_outlined,
              Icons.people_outline,
            ],
            compactIconTabs: const {2},
            selectedIndex: 0,
            onChanged: (_) {},
            secondaryBadges: const [null, null, 3],
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(TenturaCountBadge), findsOneWidget);
      final badge = countBadgePill(countBadgeWithLabel('3'));
      expect(
        tester.widget<DecoratedBox>(badge).decoration,
        isA<BoxDecoration>().having(
          (decoration) => decoration.color,
          'color',
          TenturaTokens.light.neutralCounter,
        ),
      );
    },
  );

  testWidgets(
    'TenturaUnderlineTabs every cell hit target is at least 48dp tall',
    (tester) async {
      for (final wc in WindowClass.values) {
        final width = switch (wc) {
          WindowClass.compact => 360.0,
          WindowClass.regular => 700.0,
          WindowClass.expanded => 900.0,
        };
        await tester.pumpWidget(
          _tabsHarness(
            width: width,
            windowClass: wc,
            child: SizedBox(
              width: width,
              child: TenturaUnderlineTabs(
                tabs: const ['Now', 'Chat', 'People'],
                icons: const [
                  Icons.bolt_outlined,
                  Icons.forum_outlined,
                  Icons.people_outline,
                ],
                compactIconTabs: const {2},
                selectedIndex: 0,
                onChanged: (_) {},
              ),
            ),
          ),
        );
        await tester.pump();

        for (final inkWell in find.byType(InkWell).evaluate()) {
          final size = (inkWell.renderObject! as RenderBox).size;
          expect(
            size.height,
            greaterThanOrEqualTo(kMinInteractiveDimension),
            reason: 'InkWell height at $wc',
          );
        }
      }
    },
  );

  testWidgets('active indicator spans its slot; counts sit by their label', (
    tester,
  ) async {
    await tester.pumpWidget(
      _tabsHarness(
        width: 390,
        child: TenturaUnderlineTabs(
          tabs: const ['All', 'Unread'],
          selectedIndex: 0,
          onChanged: (_) {},
          badges: const [null, 2],
          countStyle: TenturaTabCountStyle.plainText,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final indicators = tester
        .widgetList<SizedBox>(find.byType(SizedBox))
        .where((b) => b.height == 2)
        .map((b) => b.width)
        .toList();
    expect(indicators, isNotEmpty);
    expect(indicators.every((w) => w == double.infinity), isTrue);

    final label = tester.getRect(find.text('Unread'));
    final count = tester.getRect(find.text('2'));
    expect(count.left - label.right, lessThan(16));
  });

  // #609: when icon+label does not fit an equal slot, the row keeps its
  // words and drops the icons before it gives up on the labels.
  group('label fit ladder', () {
    Future<void> pumpRow(WidgetTester tester, double width) async {
      await tester.pumpWidget(
        _tabsHarness(
          width: width,
          child: SizedBox(
            width: width,
            child: TenturaUnderlineTabs(
              tabs: const ['Now', 'Chat', 'People'],
              icons: const [
                Icons.bolt_outlined,
                Icons.forum_outlined,
                Icons.people_outline,
              ],
              selectedIndex: 0,
              onChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('labels without icons when only the icons do not fit', (
      tester,
    ) async {
      // Test font, 13 px: «People» is 78 px, with its icon 104 px; the
      // slot is 90 px.
      await pumpRow(tester, 270);

      for (final label in const ['Now', 'Chat', 'People']) {
        expect(find.text(label), findsOneWidget);
        expect(
          tester
              .renderObject<RenderParagraph>(find.text(label))
              .didExceedMaxLines,
          isFalse,
          reason: '$label is cut',
        );
      }
      expect(find.byIcon(Icons.bolt_outlined), findsNothing);
      expect(find.byIcon(Icons.forum_outlined), findsNothing);
      expect(find.byIcon(Icons.people_outline), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('guard: icon and label together when both fit', (
      tester,
    ) async {
      await pumpRow(tester, 420);

      expect(find.text('People'), findsOneWidget);
      expect(find.byIcon(Icons.people_outline), findsOneWidget);
      expect(find.byIcon(Icons.bolt_outlined), findsOneWidget);
    });

    testWidgets('guard: icons only when even a label alone does not fit', (
      tester,
    ) async {
      await pumpRow(tester, 210);

      expect(find.text('People'), findsNothing);
      expect(find.text('Now'), findsNothing);
      expect(find.byIcon(Icons.people_outline), findsOneWidget);
      expect(find.byIcon(Icons.bolt_outlined), findsOneWidget);
    });
  });
}
