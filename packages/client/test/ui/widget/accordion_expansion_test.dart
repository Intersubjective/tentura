import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/accordion_expansion.dart';

import '../../support/expansion_panel_expectations.dart';
import '../../support/phone_surface.dart';

const _panelTitle = 'Дополнительные сведения';
const _panelBody = 'Сведения о запросе';
final _header = find.text(_panelTitle);
final _body = find.text(_panelBody);
final _fold = find.byType(AccordionExpansionTile);

Future<void> _pumpPanel(
  WidgetTester tester, {
  required ThemeData theme,
  required bool accordionMode,
  bool unframed = false,
}) async {
  await usePhoneSurface(tester);
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      locale: const Locale('ru'),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: Scaffold(
        body: AccordionExpansionGroup(
          accordionMode: accordionMode,
          child: unframed
              ? const AccordionExpansionTile(
                  id: 'details',
                  framed: false,
                  title: Text(_panelTitle),
                  children: [Text(_panelBody)],
                )
              : const AccordionExpansionTile(
                  id: 'details',
                  title: Text(_panelTitle),
                  children: [Text(_panelBody)],
                ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(_header, findsOneWidget);
  expect(_body, findsNothing);
}

Future<void> _openPanel(WidgetTester tester) async {
  await tester.tap(_header);
  await tester.pumpAndSettle();
  expect(_body.hitTestable(), findsOneWidget);
  expect(tester.takeException(), isNull);
}

void main() {
  for (final (mode, accordionMode) in [
    ('exclusive', true),
    ('independent', false),
  ]) {
    group('$mode expansion panel', () {
      testWidgets('draws 16 px divider frames when closed and open', (
        tester,
      ) async {
        await _pumpPanel(
          tester,
          theme: TenturaTheme.light(),
          accordionMode: accordionMode,
        );
        final divider = tester.element(_fold).tt.divider;
        final collapsed = paintedExpansionFrame(tester, _fold, _header);
        await _openPanel(tester);
        final expanded = paintedExpansionFrame(tester, _fold, _header);

        final frame = insetDividerFrame(divider);
        expect([collapsed, expanded], orderedEquals([frame, frame]));
      });

      testWidgets(
        'draws the surrounding theme’s distinct closed and open frames',
        (tester) async {
          const collapsedShape = RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(7)),
            side: BorderSide(color: Colors.teal, width: 2),
          );
          const expandedShape = RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(5)),
            side: BorderSide(color: Colors.purple, width: 3),
          );
          await _pumpPanel(
            tester,
            theme: TenturaTheme.light().copyWith(
              expansionTileTheme: const ExpansionTileThemeData(
                collapsedShape: collapsedShape,
                shape: expandedShape,
              ),
            ),
            accordionMode: accordionMode,
          );
          final collapsed = paintedExpansionFrame(tester, _fold, _header);
          await _openPanel(tester);
          final expanded = paintedExpansionFrame(tester, _fold, _header);

          expect([collapsed, expanded], [collapsedShape, expandedShape]);
        },
      );

      testWidgets(
        'unframed header keeps no frame or tile padding when closed and open',
        (tester) async {
          await _pumpPanel(
            tester,
            theme: TenturaTheme.light(),
            accordionMode: accordionMode,
            unframed: true,
          );
          (ShapeBorder, EdgeInsetsGeometry?) appearance() => (
            paintedExpansionFrame(tester, _fold, _header),
            tester
                .widget<ListTile>(find.widgetWithText(ListTile, _panelTitle))
                .contentPadding,
          );
          final collapsed = appearance();
          await _openPanel(tester);
          final expanded = appearance();

          const unframed = (Border(), EdgeInsets.zero);
          expect([collapsed, expanded], [unframed, unframed]);
        },
      );
    });
  }

  Widget wrap(Widget child, {required Size size}) {
    return MediaQuery(
      data: MediaQueryData(size: size),
      child: MaterialApp(
        theme: TenturaTheme.light(),
        home: Scaffold(body: child),
      ),
    );
  }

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
