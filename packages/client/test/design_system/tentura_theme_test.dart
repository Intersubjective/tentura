import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../support/expansion_panel_expectations.dart';
import '../support/phone_surface.dart';
import '../support/typography_expectations.dart';
import '../support/unread_marker_expectations.dart';

Future<void> _pumpControl(
  WidgetTester tester,
  Widget control, {
  ThemeData? theme,
}) async {
  await usePhoneSurface(tester);
  await tester.pumpWidget(
    MaterialApp(
      theme: theme ?? TenturaTheme.light(),
      locale: const Locale('ru'),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: Scaffold(body: Center(child: control)),
    ),
  );
}

void main() {
  group('Material surface and control themes', () {
    for (final (mode, theme) in [
      ('light', TenturaTheme.light()),
      ('dark', TenturaTheme.dark()),
    ]) {
      final scheme = theme.colorScheme;
      final tokens = theme.extension<TenturaTokens>()!;
      final card = scheme.surfaceContainerLowest;

      test('$mode small labels keep secondary ink on page and card', () {
        final ink = theme.textTheme.labelSmall!.color!;
        expect(ink, scheme.onSurfaceVariant);
        for (final surface in [scheme.surface, card]) {
          final levels = [ink.computeLuminance(), surface.computeLuminance()]
            ..sort();
          expect(
            (levels.last + 0.05) / (levels.first + 0.05),
            greaterThanOrEqualTo(4.5),
          );
        }
      });

      test('$mode expansion panel theme uses 16 px divider frames', () {
        expect(TenturaRadii.inset, 16);
        final style = theme.expansionTileTheme;
        final frame = insetDividerFrame(tokens.divider);
        expect(
          [style.collapsedShape, style.shape],
          orderedEquals([frame, frame]),
          reason: 'collapsed and expanded theme shapes, respectively',
        );
      });

      test('$mode Material cards have a borderless 24 px card surface', () {
        final style = theme.cardTheme;
        expect(
          (color: style.color, elevation: style.elevation, shape: style.shape),
          (
            color: card,
            elevation: 0.0,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(24)),
            ),
          ),
        );
      });

      test('$mode inputs have an inset fill and a primary focus border', () {
        final style = theme.inputDecorationTheme;
        final enabled = style.enabledBorder ?? style.border;
        expect(
          (
            filled: style.filled,
            fill: style.fillColor,
            enabledSide: enabled?.borderSide,
            focusedSide: style.focusedBorder?.borderSide,
          ),
          (
            filled: true,
            fill: scheme.surfaceContainerHigh,
            enabledSide: BorderSide.none,
            focusedSide: BorderSide(color: scheme.primary, width: 2),
          ),
        );
      });

      test(
        '$mode sheets use a rounded card surface and a visible drag handle',
        () {
          final sheet = theme.bottomSheetTheme;
          final corners = _roundedCorners(sheet.shape);
          expect(
            (
              color: sheet.backgroundColor,
              modalColor: sheet.modalBackgroundColor ?? sheet.backgroundColor,
              topLeft: corners?.topLeft,
              topRight: corners?.topRight,
              showHandle: sheet.showDragHandle,
              handleSize: sheet.dragHandleSize,
              handleColor: sheet.dragHandleColor,
            ),
            (
              color: card,
              modalColor: card,
              topLeft: const Radius.circular(28),
              topRight: const Radius.circular(28),
              showHandle: true,
              handleSize: const Size(32, 4),
              handleColor: scheme.outlineVariant,
            ),
          );
        },
      );

      test('$mode dialogs have a card surface with 28 px corners', () {
        final dialog = theme.dialogTheme;
        expect(
          (
            color: dialog.backgroundColor,
            corners: _roundedCorners(dialog.shape),
          ),
          (color: card, corners: const BorderRadius.all(Radius.circular(28))),
        );
      });

      test(
        '$mode dividers, menus, FABs, icons and app bars use their tonal roles',
        () {
          final divider = theme.dividerTheme;
          final menu = theme.popupMenuTheme;
          final fab = theme.floatingActionButtonTheme;
          final icon = theme.iconTheme;
          final appBar = theme.appBarTheme;
          const controlCorners = BorderRadius.all(Radius.circular(16));
          expect(
            (
              divider: (divider.thickness, divider.color),
              menu: (menu.color, _roundedCorners(menu.shape)),
              fab: (fab.backgroundColor, _roundedCorners(fab.shape)),
              icon: (icon.color, icon.size),
              appBar: (
                appBar.backgroundColor,
                appBar.elevation,
                appBar.scrolledUnderElevation,
              ),
            ),
            (
              divider: (1.0, tokens.divider),
              menu: (card, controlCorners),
              fab: (scheme.primaryContainer, controlCorners),
              icon: (tokens.icon, 24.0),
              appBar: (scheme.surface, 0.0, 0.0),
            ),
          );
        },
      );

      test(
        '$mode switches show a check on the primary track when selected',
        () {
          final style = theme.switchTheme;
          const selected = {WidgetState.selected};
          expect(
            (
              selectedIcon: style.thumbIcon?.resolve(selected)?.icon,
              selectedTrack: style.trackColor?.resolve(selected),
              restingTrack: style.trackColor?.resolve({}),
            ),
            (
              selectedIcon: Icons.check,
              selectedTrack: scheme.primary,
              restingTrack: tokens.insetStrong,
            ),
          );
        },
      );
    }

    testWidgets(
      'one- and two-line ListTiles render at 56 and 72 px with standard density',
      (
        tester,
      ) async {
        const single = ValueKey('single-line tile');
        const twoLine = ValueKey('two-line tile');
        await _pumpControl(
          tester,
          const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(key: single, title: Text('Рядом')),
              ListTile(
                key: twoLine,
                title: Text('Запросы'),
                subtitle: Text('Сегодня'),
              ),
            ],
          ),
        );

        final theme = Theme.of(tester.element(find.byKey(single)));
        expect(
          (
            oneLine: tester.getSize(find.byKey(single)).height,
            twoLines: tester.getSize(find.byKey(twoLine)).height,
            density: theme.visualDensity,
          ),
          (oneLine: 56.0, twoLines: 72.0, density: VisualDensity.standard),
        );
      },
    );
  });

  group('Material navigation themes', () {
    for (final (mode, theme) in [
      ('light', TenturaTheme.light()),
      ('dark', TenturaTheme.dark()),
    ]) {
      final tokens = theme.extension<TenturaTokens>()!;
      final scheme = theme.colorScheme;
      final label = theme.textTheme.labelMedium!;

      (double?, double?) metrics(TextStyle? style) =>
          (style?.fontSize, style?.height);

      test(
        '$mode bottom navigation theme styles the surface, indicator and labels',
        () {
          final bar = theme.navigationBarTheme;
          expect(
            (
              bar.backgroundColor,
              bar.elevation,
              bar.surfaceTintColor,
              bar.height,
              bar.indicatorColor,
              metrics(bar.labelTextStyle?.resolve({WidgetState.selected})),
              metrics(bar.labelTextStyle?.resolve({})),
            ),
            (
              tokens.navSurface,
              0.0,
              Colors.transparent,
              80.0,
              scheme.secondaryContainer,
              metrics(label),
              metrics(label),
            ),
          );
          expect(bar.height, tokens.bottomNavHeight);
        },
      );

      test(
        '$mode rail theme styles the surface, widths, indicator and labels',
        () {
          final rail = theme.navigationRailTheme;
          expect(
            (
              rail.backgroundColor,
              rail.minWidth,
              rail.minExtendedWidth,
              rail.indicatorColor,
              metrics(rail.selectedLabelTextStyle),
              metrics(rail.unselectedLabelTextStyle),
            ),
            (
              tokens.frame,
              88.0,
              220.0,
              scheme.secondaryContainer,
              metrics(label),
              metrics(label),
            ),
          );
        },
      );
    }
  });

  group('Material tab theme', () {
    for (final (mode, theme) in [
      ('light', TenturaTheme.light()),
      ('dark', TenturaTheme.dark()),
    ]) {
      test(
        '$mode tabs style both labels and paint a rounded primary underline',
        () {
          final tabs = theme.tabBarTheme;
          final scheme = theme.colorScheme;
          final tokens = theme.extension<TenturaTokens>()!;

          (double?, double?, FontWeight?) metrics(TextStyle? style) {
            final size = style?.fontSize;
            final height = style?.height;
            return (
              size,
              size == null || height == null ? null : size * height,
              style?.fontWeight,
            );
          }

          expect(
            (
              selectedColor: tabs.labelColor,
              unselectedColor: tabs.unselectedLabelColor,
              selectedMetrics: metrics(tabs.labelStyle),
              unselectedMetrics: metrics(tabs.unselectedLabelStyle),
              indicatorSize: tabs.indicatorSize,
              dividerColor: tabs.dividerColor,
              dividerHeight: tabs.dividerHeight,
            ),
            (
              selectedColor: scheme.primary,
              unselectedColor: scheme.onSurfaceVariant,
              selectedMetrics: (14.0, 20.0, FontWeight.w600),
              unselectedMetrics: (14.0, 20.0, FontWeight.w500),
              indicatorSize: TabBarIndicatorSize.label,
              dividerColor: tokens.divider,
              dividerHeight: 1.0,
            ),
          );

          final indicator = tabs.indicator;
          expect(indicator, isNotNull);
          final painter = indicator!.createBoxPainter();
          addTearDown(painter.dispose);
          final canvas = TestRecordingCanvas();
          painter.paint(
            canvas,
            Offset.zero,
            const ImageConfiguration(
              size: Size(60, 48),
              textDirection: TextDirection.ltr,
            ),
          );
          final shapes = canvas.invocations
              .map((record) => record.invocation)
              .where((call) => call.memberName == #drawRRect);
          expect(shapes, hasLength(1));
          final [shape as RRect, paint as Paint] =
              shapes.single.positionalArguments;
          expect(shape.height, 3);
          expect(shape.tlRadiusX, greaterThan(0));
          expect(shape.trRadiusX, greaterThan(0));
          expect(shape.blRadius, Radius.zero);
          expect(shape.brRadius, Radius.zero);
          // Paint stores color channels as 32-bit floats.
          expect(paint.color, isSameColorAs(scheme.primary, threshold: 1e-7));
          expect(paint.style, PaintingStyle.fill);
        },
      );
    }
  });

  group('Component styling', () {
    for (final (kind, buildButton) in <(String, Widget Function())>[
      (
        'FilledButton',
        () => FilledButton.icon(
          onPressed: () {},
          icon: const Icon(Icons.add),
          label: const Text('Добавить'),
        ),
      ),
      (
        'FilledButton.tonal',
        () => FilledButton.tonalIcon(
          onPressed: () {},
          icon: const Icon(Icons.add),
          label: const Text('Добавить'),
        ),
      ),
      (
        'OutlinedButton',
        () => OutlinedButton.icon(
          onPressed: () {},
          icon: const Icon(Icons.add),
          label: const Text('Добавить'),
        ),
      ),
      (
        'TextButton',
        () => TextButton.icon(
          onPressed: () {},
          icon: const Icon(Icons.add),
          label: const Text('Добавить'),
        ),
      ),
    ]) {
      testWidgets('$kind renders with the shared button geometry and colors', (
        tester,
      ) async {
        const controlKey = Key('button');
        await _pumpControl(
          tester,
          KeyedSubtree(key: controlKey, child: buildButton()),
        );

        final surface = find.descendant(
          of: find.byKey(controlKey),
          matching: find.byType(Material),
        );
        final material = tester.widget<Material>(surface);
        final scheme = Theme.of(tester.element(surface)).colorScheme;
        final icon = find.byIcon(Icons.add);
        final label = find.text('Добавить');
        final buttonRect = tester.getRect(surface);
        final iconRect = tester.getRect(icon);
        final labelRect = tester.getRect(label);
        final labelStyle = tester
            .renderObject<RenderParagraph>(label)
            .text
            .style;
        final (background, foreground) = switch (kind) {
          'FilledButton' => (scheme.primary, scheme.onPrimary),
          'FilledButton.tonal' => (
            scheme.secondaryContainer,
            scheme.onSecondaryContainer,
          ),
          _ => (Colors.transparent, scheme.primary),
        };

        expect(buttonRect.height, 40);
        expect(material.shape, isA<StadiumBorder>());
        expect(tester.getSize(icon), const Size.square(20));
        expect(labelRect.left - iconRect.right, closeTo(8, 0.01));
        expect(iconRect.left - buttonRect.left, closeTo(24, 0.01));
        expect(buttonRect.right - labelRect.right, closeTo(24, 0.01));
        if (kind == 'OutlinedButton') {
          expect(
            material.shape,
            isA<StadiumBorder>().having(
              (shape) => shape.side,
              'side',
              BorderSide(color: scheme.outline),
            ),
          );
        }
        expect(material.color, background);
        expectRobotoFlexStyle(
          labelStyle,
          size: 14,
          lineHeight: 20,
          weight: 600,
          color: foreground,
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets(
      'FilterChip has a padded tap target and shows a check when selected',
      (
        tester,
      ) async {
        var selected = false;
        await _pumpControl(
          tester,
          StatefulBuilder(
            builder: (context, setState) => FilterChip(
              label: const Text('Рядом'),
              selected: selected,
              onSelected: (value) => setState(() => selected = value),
            ),
          ),
        );

        final chip = find.byType(FilterChip);
        final ink = find.descendant(of: chip, matching: find.byType(Ink));
        final surface = find.descendant(
          of: chip,
          matching: find.byType(Material),
        );
        final scheme = Theme.of(tester.element(chip)).colorScheme;
        final idle = tester.widget<Ink>(ink).decoration! as ShapeDecoration;
        final checkIcon = find.descendant(
          of: chip,
          matching: find.byIcon(Icons.check),
        );
        expect(checkIcon, findsNothing);
        expect(ink, isNot(paints..something(_isCheckmarkStroke)));
        final target = tester.getRect(chip);
        final visible = tester.getRect(surface);
        expect(target.height, greaterThanOrEqualTo(48));
        expect(target.width, greaterThanOrEqualTo(48));
        final edge = target.topCenter + const Offset(0, 1);
        expect(visible.contains(edge), isFalse);
        await tester.tapAt(edge);
        await tester.pumpAndSettle();
        expect(selected, isTrue);
        // Stock Flutter paints the glyph rather than building an Icon.
        if (checkIcon.evaluate().isEmpty) {
          expect(
            ink,
            paints..something(_isCheckmarkStroke),
            reason: 'Selection must show a checkmark',
          );
        } else {
          expect(checkIcon, findsOneWidget);
          final icon = tester.widget<Icon>(checkIcon);
          final iconTheme = IconTheme.of(tester.element(checkIcon));
          expect(tester.getSize(checkIcon).shortestSide, greaterThan(0));
          expect((icon.color ?? iconTheme.color)!.a, greaterThan(0));
          expect(iconTheme.opacity ?? 1, greaterThan(0));
        }

        expect(visible.height, greaterThanOrEqualTo(32));
        expect(
          idle.shape,
          isA<RoundedRectangleBorder>()
              .having(
                (shape) => shape.borderRadius,
                'radius',
                BorderRadius.circular(8),
              )
              .having(
                (shape) => shape.side,
                'side',
                BorderSide(color: scheme.outline),
              ),
        );
        expect(idle.color, Colors.transparent);
        final active = tester.widget<Ink>(ink).decoration! as ShapeDecoration;
        expect(active.color, scheme.secondaryContainer);
        expect((active.shape as OutlinedBorder).side, BorderSide.none);
        expect(tester.takeException(), isNull);
      },
    );

    for (final theme in unreadMarkerThemes) {
      testWidgets(
        'Unread marker: Material badges paint accent dots and readable tabular counts in ${theme.brightness.name}',
        (
          tester,
        ) async {
          const dotKey = Key('dot');
          const countKey = Key('count');
          await _pumpControl(
            tester,
            const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Badge(key: dotKey),
                Badge(key: countKey, label: Text('3')),
              ],
            ),
            theme: theme,
          );

          final dot = _materialBadgePill(dotKey);
          final count = _materialBadgePill(countKey);
          final context = tester.element(count);
          final scheme = Theme.of(context).colorScheme;
          final badgeTheme = Theme.of(context).badgeTheme;
          expect(
            (badgeTheme.backgroundColor, badgeTheme.textColor),
            (scheme.primary, scheme.onPrimary),
          );
          expect(tester.getSize(dot), const Size.square(8));
          expect(tester.getSize(count).height, greaterThanOrEqualTo(18));
          for (final pill in [dot, count]) {
            final decoration =
                tester.widget<DecoratedBox>(pill).decoration as ShapeDecoration;
            expect(decoration.color, scheme.primary);
          }
          expectUnreadMarker(
            tester,
            find.byKey(dotKey),
            surfaces: [theme.scaffoldBackgroundColor],
          );
          expectUnreadMarker(
            tester,
            find.byKey(countKey),
            label: '3',
            surfaces: [theme.scaffoldBackgroundColor],
          );
          final style = tester
              .renderObject<RenderParagraph>(find.text('3'))
              .text
              .style;
          expectRobotoFlexStyle(
            style,
            size: 12,
            lineHeight: 16,
            weight: 600,
            color: scheme.onPrimary,
          );
          expect(
            style!.fontFeatures,
            contains(const FontFeature.tabularFigures()),
          );
        },
      );
    }
  });

  for (final (width, windowClass, pageSize, pageLine, detailSize, detailLine)
      in const [
        (375.0, WindowClass.compact, 36.0, 40.0, 28.0, 34.0),
        (720.0, WindowClass.regular, 44.0, 48.0, 36.0, 42.0),
        (1024.0, WindowClass.expanded, 44.0, 48.0, 36.0, 42.0),
      ]) {
    testWidgets(
      'Roboto Flex typography supplies every theme role at ${windowClass.name} width',
      (tester) async {
        late TextTheme text;
        await tester.pumpWidget(
          MaterialApp(
            theme: TenturaTheme.light(),
            home: MediaQuery(
              data: MediaQueryData(size: Size(width, 667)),
              child: TenturaResponsiveScope(
                child: Builder(
                  builder: (context) {
                    expect(context.windowClass, windowClass);
                    text = Theme.of(context).textTheme;
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ),
          ),
        );
        for (final (role, style, size, lineHeight, weight) in [
          ('displaySmall', text.displaySmall, pageSize, pageLine, 700),
          ('headlineSmall', text.headlineSmall, detailSize, detailLine, 650),
          ('displayLarge', text.displayLarge, 57.0, 64.0, 400),
          ('displayMedium', text.displayMedium, 45.0, 52.0, 400),
          ('headlineLarge', text.headlineLarge, 32.0, 40.0, 650),
          ('headlineMedium', text.headlineMedium, 28.0, 36.0, 650),
          ('titleLarge', text.titleLarge, 20.0, 26.0, 650),
          ('titleMedium', text.titleMedium, 18.0, 24.0, 600),
          ('titleSmall', text.titleSmall, 16.0, 22.0, 600),
          ('bodyLarge', text.bodyLarge, 18.0, 26.0, 400),
          ('bodyMedium', text.bodyMedium, 16.0, 24.0, 400),
          ('bodySmall', text.bodySmall, 14.0, 20.0, 400),
          ('labelLarge', text.labelLarge, 14.0, 20.0, 600),
          ('labelMedium', text.labelMedium, 12.0, 16.0, 600),
          ('labelSmall', text.labelSmall, 12.0, 16.0, 650),
        ]) {
          expectRobotoFlexStyle(
            style,
            size: size,
            lineHeight: lineHeight,
            weight: weight,
            role: role,
            letterSpacing: role == 'labelSmall' ? 0.5 : null,
          );
        }
      },
    );
  }

  testWidgets('TenturaTheme exposes TenturaTokens extension', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        home: Builder(
          builder: (context) {
            final tt = context.tt;
            return Scaffold(
              body: Text(
                'x',
                style: TenturaText.status(tt.info),
              ),
            );
          },
        ),
      ),
    );
    expect(find.text('x'), findsOneWidget);
  });

  testWidgets('TenturaStatusText renders', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        home: const Scaffold(
          body: TenturaStatusText('active', tone: TenturaTone.good),
        ),
      ),
    );
    expect(find.text('active'), findsOneWidget);
  });

  testWidgets('NavigationBar selected label uses onSurface (light)', (
    tester,
  ) async {
    late ColorScheme scheme;
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        home: Builder(
          builder: (context) {
            scheme = Theme.of(context).colorScheme;
            return Scaffold(
              bottomNavigationBar: NavigationBar(
                destinations: const [
                  NavigationDestination(
                    icon: Icon(Icons.inbox_outlined),
                    selectedIcon: Icon(Icons.inbox),
                    label: 'A',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.work_outline),
                    selectedIcon: Icon(Icons.work),
                    label: 'B',
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );

    final barFinder = find.byType(NavigationBar);
    expect(barFinder, findsOneWidget);

    final selectedLabel = tester.widget<Text>(
      find.descendant(of: barFinder, matching: find.text('A')),
    );
    final unselectedLabel = tester.widget<Text>(
      find.descendant(of: barFinder, matching: find.text('B')),
    );

    expect(selectedLabel.style?.color, scheme.onSurface);
    expect(unselectedLabel.style?.color, scheme.onSurfaceVariant);

    final selectedIconCtx = tester.element(
      find.descendant(of: barFinder, matching: find.byIcon(Icons.inbox)),
    );
    // Same tonal indicator in both modes (UI review #196).
    expect(IconTheme.of(selectedIconCtx).color, scheme.onSecondaryContainer);
  });

  testWidgets('NavigationBar selected label uses onSurface (dark)', (
    tester,
  ) async {
    late ColorScheme scheme;
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.dark(),
        home: Builder(
          builder: (context) {
            scheme = Theme.of(context).colorScheme;
            return Scaffold(
              bottomNavigationBar: NavigationBar(
                destinations: const [
                  NavigationDestination(
                    icon: Icon(Icons.inbox_outlined),
                    selectedIcon: Icon(Icons.inbox),
                    label: 'A',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.work_outline),
                    selectedIcon: Icon(Icons.work),
                    label: 'B',
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );

    final barFinder = find.byType(NavigationBar);
    expect(barFinder, findsOneWidget);

    final selectedLabel = tester.widget<Text>(
      find.descendant(of: barFinder, matching: find.text('A')),
    );
    final unselectedLabel = tester.widget<Text>(
      find.descendant(of: barFinder, matching: find.text('B')),
    );

    expect(selectedLabel.style?.color, scheme.onSurface);
    expect(unselectedLabel.style?.color, scheme.onSurfaceVariant);

    final selectedIconCtx = tester.element(
      find.descendant(of: barFinder, matching: find.byIcon(Icons.inbox)),
    );
    expect(
      IconTheme.of(selectedIconCtx).color,
      scheme.onSecondaryContainer,
    );
  });
}

Finder _materialBadgePill(Key key) => find.descendant(
  of: find.byKey(key),
  matching: find.byType(DecoratedBox),
);

BorderRadius? _roundedCorners(ShapeBorder? shape) =>
    shape is RoundedRectangleBorder
    ? shape.borderRadius.resolve(TextDirection.ltr)
    : null;

// Material's check uses an open stroke that goes down to a corner, then up
// again, with both legs pointing right. A chip outline or selection fill
// does not match these directions.
bool _isCheckmarkStroke(Symbol method, List<dynamic> arguments) {
  if (method != #drawPath) return false;
  final path = arguments.first as Path;
  final paint = arguments[1] as Paint;
  if (paint.style != PaintingStyle.stroke ||
      paint.strokeWidth <= 0 ||
      paint.color.a <= 0) {
    return false;
  }
  final contours = path.computeMetrics().toList();
  if (contours.length != 1) return false;
  final outline = contours.single;
  if (outline.isClosed || outline.length < 8) return false;
  final firstLeg = outline.getTangentForOffset(outline.length * 0.15)!.vector;
  final secondLeg = outline.getTangentForOffset(outline.length * 0.75)!.vector;
  return firstLeg.dx > 0 &&
      firstLeg.dy > 0 &&
      secondLeg.dx > 0 &&
      secondLeg.dy < 0;
}
