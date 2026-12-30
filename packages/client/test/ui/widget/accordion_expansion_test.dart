import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_theme.dart';
import 'package:tentura/ui/widget/accordion_expansion.dart';

import '../../support/expansion_tile_outline.dart';

void main() {
  Widget wrap(Widget child, {required Size size}) {
    return MediaQuery(
      data: MediaQueryData(size: size),
      child: MaterialApp(
        theme: TenturaTheme.light(),
        home: Scaffold(body: child),
      ),
    );
  }

  group('AccordionExpansionTile outlines', () {
    for (final accordionMode in [true, false]) {
      final mode = accordionMode ? 'accordion mode' : 'independent mode';
      final heading = find.text('Details');
      final body = find.text('Expanded details');
      final tile = find.byType(AccordionExpansionTile);

      Future<void> pumpFold(
        WidgetTester tester,
        ThemeData theme, {
        bool unframed = false,
      }) async {
        const title = Text('Details');
        const children = [Text('Expanded details')];
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: AccordionExpansionGroup(
                // Remount collapsed when switching between the two variants.
                key: ValueKey(unframed),
                accordionMode: accordionMode,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (unframed)
                      const AccordionExpansionTile(
                        id: 'details',
                        framed: false,
                        title: title,
                        children: children,
                      )
                    else
                      const AccordionExpansionTile(
                        id: 'details',
                        title: title,
                        children: children,
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      Future<({ShapeBorder collapsed, ShapeBorder expanded})> openFold(
        WidgetTester tester,
      ) async {
        expect(body, findsNothing);
        final collapsed = paintedExpansionOutline(tester, tile).shape;
        await tester.tap(heading);
        await tester.pumpAndSettle();
        expect(body, findsOneWidget);
        return (
          collapsed: collapsed,
          expanded: paintedExpansionOutline(tester, tile).shape,
        );
      }

      testWidgets('default framed fold has an inset divider outline in $mode', (
        tester,
      ) async {
        final theme = TenturaTheme.light();
        await pumpFold(tester, theme);
        final outline = insetExpansionOutline(theme);
        expect(await openFold(tester), (collapsed: outline, expanded: outline));
      });

      testWidgets('only framed folds inherit the outline in $mode', (
        tester,
      ) async {
        final light = TenturaTheme.light();
        await pumpFold(tester, light, unframed: true);

        void expectUnframed(String state) {
          final (:shape, :bounds) = paintedExpansionOutline(tester, tile);
          final direction = Directionality.of(tester.element(tile));
          expect(
            (Canvas canvas) =>
                shape.paint(canvas, bounds, textDirection: direction),
            isNot(
              paints..something(
                (_, arguments) => arguments.whereType<Paint>().any(
                  (paint) => paint.color.a > 0,
                ),
              ),
            ),
            reason: '$state unframed fold must not paint an outline',
          );
          // Sample just inside the edges; Path.contains excludes boundary
          // points and a rounded corner would leave these points outside.
          final corners = bounds.deflate(0.1);
          final path = shape.getOuterPath(bounds, textDirection: direction);
          expect(
            [
              corners.topLeft,
              corners.topRight,
              corners.bottomLeft,
              corners.bottomRight,
            ],
            everyElement(predicate<Offset>(path.contains)),
            reason: '$state unframed fold must have square corners',
          );
          expect(
            tester.getTopLeft(heading).dx,
            tester.getTopLeft(tile).dx,
            reason: '$state unframed heading starts at the tile edge',
          );
        }

        expect(body, findsNothing);
        expectUnframed('collapsed');
        await tester.tap(heading);
        await tester.pumpAndSettle();
        expect(body, findsOneWidget);
        expectUnframed('expanded');

        const collapsed = RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(7)),
          side: BorderSide(color: Color(0xFFF44336)),
        );
        const expanded = RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(11)),
          side: BorderSide(color: Color(0xFF2196F3), width: 2),
        );
        final custom = light.copyWith(
          expansionTileTheme: const ExpansionTileThemeData(
            collapsedShape: collapsed,
            shape: expanded,
          ),
        );
        await pumpFold(tester, custom);
        expect(await openFold(tester), (
          collapsed: collapsed,
          expanded: expanded,
        ));
      });
    }
  });

  group('AccordionExpansionGroup compact', () {
    const compact = Size(375, 812);

    testWidgets('opening second tile collapses first', (tester) async {
      await tester.binding.setSurfaceSize(compact);
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        wrap(
          const AccordionExpansionGroup(
            accordionMode: true,
            initialExpandedId: 'a',
            child: Column(
              children: [
                AccordionExpansionTile(
                  id: 'a',
                  title: Text('Section A'),
                  children: [Text('Body A')],
                ),
                AccordionExpansionTile(
                  id: 'b',
                  title: Text('Section B'),
                  children: [Text('Body B')],
                ),
              ],
            ),
          ),
          size: compact,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Body A'), findsOneWidget);
      expect(find.text('Body B'), findsNothing);

      await tester.tap(find.text('Section B'));
      await tester.pumpAndSettle();

      expect(find.text('Body A'), findsNothing);
      expect(find.text('Body B'), findsOneWidget);
    });

    testWidgets('requestedExpandedId update switches open section', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(compact);
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        wrap(
          StatefulBuilder(
            builder: (context, setState) {
              return const AccordionExpansionGroup(
                accordionMode: true,
                initialExpandedId: 'a',
                requestedExpandedId: 'b',
                child: Column(
                  children: [
                    AccordionExpansionTile(
                      id: 'a',
                      title: Text('Section A'),
                      children: [Text('Body A')],
                    ),
                    AccordionExpansionTile(
                      id: 'b',
                      title: Text('Section B'),
                      children: [Text('Body B')],
                    ),
                  ],
                ),
              );
            },
          ),
          size: compact,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Body B'), findsOneWidget);
      expect(find.text('Body A'), findsNothing);
    });
  });

  group('AccordionExpansionGroup regular', () {
    const regular = Size(800, 600);

    testWidgets('both tiles can stay expanded', (tester) async {
      await tester.binding.setSurfaceSize(regular);
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        wrap(
          const AccordionExpansionGroup(
            accordionMode: false,
            child: Column(
              children: [
                AccordionExpansionTile(
                  id: 'a',
                  initiallyExpanded: true,
                  title: Text('Section A'),
                  children: [Text('Body A')],
                ),
                AccordionExpansionTile(
                  id: 'b',
                  initiallyExpanded: true,
                  title: Text('Section B'),
                  children: [Text('Body B')],
                ),
              ],
            ),
          ),
          size: regular,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Body A'), findsOneWidget);
      expect(find.text('Body B'), findsOneWidget);
    });
  });

  group('AccordionExpansionGroup PageStorage isolation', () {
    const regular = Size(800, 600);

    Widget buildAtSharedSlot({Key? groupKey}) => ListView(
      key: const PageStorageKey<String>('shared-slot'),
      children: [
        SizedBox(
          height: 2000,
          child: AccordionExpansionGroup(
            key: groupKey,
            accordionMode: false,
            child: const Column(
              children: [
                AccordionExpansionTile(
                  id: 'a',
                  title: Text('Section A'),
                  children: [Text('Body A')],
                ),
              ],
            ),
          ),
        ),
      ],
    );

    testWidgets(
      'tile does not crash reading a scrollable-owned PageStorage slot',
      (tester) async {
        // A ListView's own scroll position and a nested AccordionExpansionTile
        // with no distinguishing key of its own both resolve to the same
        // PageStorage identifier when the ListView carries the only
        // PageStorageKey in the ancestry (as updates_screen.dart's
        // CustomScrollView does). Scrolling writes a non-bool value into that
        // shared slot; remounting the tile afterwards used to crash reading
        // it back as `bool?`.
        await tester.pumpWidget(wrap(buildAtSharedSlot(), size: regular));
        await tester.pumpAndSettle();

        await tester.drag(find.byType(ListView), const Offset(0, -300));
        await tester.pumpAndSettle();

        await tester.pumpWidget(
          wrap(buildAtSharedSlot(groupKey: UniqueKey()), size: regular),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
      },
    );
  });

  group('AccordionExpansionTile onExpansionChanged', () {
    const regular = Size(800, 600);

    testWidgets('callback fires when title is tapped', (tester) async {
      await tester.binding.setSurfaceSize(regular);
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final opens = <bool>[];
      await tester.pumpWidget(
        wrap(
          AccordionExpansionGroup(
            accordionMode: false,
            child: Column(
              children: [
                AccordionExpansionTile(
                  id: 'a',
                  title: const Text('Section A'),
                  onExpansionChanged: opens.add,
                  children: const [Text('Body A')],
                ),
              ],
            ),
          ),
          size: regular,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Body A'), findsNothing);

      await tester.tap(find.text('Section A'));
      await tester.pumpAndSettle();

      expect(opens, [true]);
      expect(find.text('Body A'), findsOneWidget);

      await tester.tap(find.text('Section A'));
      await tester.pumpAndSettle();

      expect(opens, [true, false]);
    });
  });

  group('AccordionExpansionTile headerAction', () {
    const regular = Size(800, 600);

    testWidgets('tapping headerAction does not collapse expanded body', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(regular);
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        wrap(
          AccordionExpansionGroup(
            accordionMode: false,
            child: Column(
              children: [
                AccordionExpansionTile(
                  id: 'a',
                  initiallyExpanded: true,
                  title: const Text('Section A'),
                  headerAction: OutlinedButton(
                    onPressed: () {},
                    child: const Text('Action'),
                  ),
                  children: const [Text('Body A')],
                ),
              ],
            ),
          ),
          size: regular,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Body A'), findsOneWidget);

      await tester.tap(find.text('Action'));
      await tester.pumpAndSettle();

      expect(find.text('Body A'), findsOneWidget);
    });
  });
}
