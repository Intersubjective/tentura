import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/domain/constellation_tag_filter.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_row.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../support/phone_surface.dart';

/// The × remove affordance, whether drawn as a text glyph or a close icon.
final _removeControl = find.byWidgetPredicate(
  (widget) =>
      (widget is Text && widget.data == '×') ||
      (widget is Icon &&
          (widget.icon == Icons.close || widget.icon == Icons.clear)),
);

/// The ✦ mark, whether drawn as plain text, a rich text span or an icon.
final _sparkle = find.byWidgetPredicate(
  (widget) =>
      (widget is Text &&
          (widget.data ?? widget.textSpan?.toPlainText() ?? '').contains(
            '✦',
          )) ||
      (widget is RichText && widget.text.toPlainText().contains('✦')) ||
      (widget is Icon && widget.icon == Icons.auto_awesome),
);

Finder _personChipShape(BoxShape shape) => find.descendant(
  of: find.byType(PersonTagChip),
  matching: find.byWidgetPredicate(
    (widget) =>
        widget is DecoratedBox &&
        widget.decoration is BoxDecoration &&
        (widget.decoration as BoxDecoration).shape == shape,
  ),
);

/// Field appearance: the glyph in the accent colour with no disc or dot,
/// on the swatch container, the name in the swatch's onContainer colour.
void _expectFieldOwnChip(
  WidgetTester tester,
  Finder chip,
  PersonTag tag,
  TenturaTagSwatch swatch,
) {
  final glyph = find.descendant(of: chip, matching: find.text(tag.glyph));
  expect(glyph, findsOneWidget);
  expect(tester.widget<Text>(glyph).style?.color, swatch.accent);
  expect(_personChipShape(BoxShape.circle), findsNothing);
  final fills = find.descendant(
    of: chip,
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is DecoratedBox &&
          widget.decoration is BoxDecoration &&
          (widget.decoration as BoxDecoration).color == swatch.container,
    ),
  );
  expect(fills, findsOneWidget);
  final name = tester.renderObject<RenderParagraph>(
    find.descendant(of: chip, matching: find.text(tag.name)),
  );
  expect(name.text.style?.color, swatch.onContainer);
}

final _chipBoundaryKey = GlobalKey();

Future<void> _pump(
  WidgetTester tester,
  Widget chip, {
  ThemeData? theme,
  Locale locale = const Locale('en'),
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: theme ?? TenturaTheme.light(),
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: Scaffold(
          body: Center(
            child: RepaintBoundary(key: _chipBoundaryKey, child: chip),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

enum _Outline { none, dashed, solid }

/// Rasterises the chip (at 1 logical pixel per image pixel, so the result
/// does not depend on the test device pixel ratio) and classifies its
/// outline from the pixels of the straight middle of both the top and the
/// bottom edge: [_Outline.solid] when both edges have a row inked across the
/// whole run, [_Outline.dashed] when both edges carry ink but have gaps,
/// [_Outline.none] otherwise.
Future<_Outline> _classifyOutline(WidgetTester tester) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_chipBoundaryKey),
  );
  late final Uint8List rgba;
  late final int width;
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    width = image.width;
    rgba = (await image.toByteData())!.buffer.asUint8List();
    image.dispose();
  });
  final height = rgba.length ~/ 4 ~/ width;

  int pixel(int x, int y) {
    final i = (y * width + x) * 4;
    return (rgba[i] << 24) |
        (rgba[i + 1] << 16) |
        (rgba[i + 2] << 8) |
        rgba[i + 3];
  }

  bool differs(int a, int b) {
    for (var shift = 0; shift < 32; shift += 8) {
      if (((a >> shift) & 0xFF) - ((b >> shift) & 0xFF) > 24 ||
          ((b >> shift) & 0xFF) - ((a >> shift) & 0xFF) > 24) {
        return true;
      }
    }
    return false;
  }

  // Background = most common colour of the whole chip (fill or transparent).
  final counts = <int, int>{};
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      counts.update(pixel(x, y), (n) => n + 1, ifAbsent: () => 1);
    }
  }
  final background = counts.entries
      .reduce((a, b) => a.value >= b.value ? a : b)
      .key;

  final from = width ~/ 4;
  final to = width - width ~/ 4;
  _Outline classifyBand(Iterable<int> rows) {
    var anyInk = false;
    for (final y in rows) {
      var inked = 0;
      for (var x = from; x < to; x++) {
        if (differs(pixel(x, y), background)) inked++;
      }
      if (inked > 0) anyInk = true;
      if (inked == to - from) return _Outline.solid;
    }
    return anyInk ? _Outline.dashed : _Outline.none;
  }

  final rows = height < 8 ? height : 4;
  final top = classifyBand([for (var y = 0; y < rows; y++) y]);
  final bottom = classifyBand([
    for (var y = height - 1; y >= height - rows; y--) y,
  ]);
  return top == bottom ? top : _Outline.none;
}

void main() {
  group('Field chrome', () {
    // Field R3 (99ugy 04c) keeps each tag's glyph in the Field tag row; the
    // B2 Field appearance re-tones the container and label around it.
    testWidgets('own tag keeps its accent glyph on the re-toned container', (
      tester,
    ) async {
      const tag = PersonTag(
        id: 'N1',
        name: 'Neighbour',
        glyph: 'N',
        color: 2,
        ord: 0,
      );
      final toggled = <String>[];
      // Exercise the Field caller: default People/profile chips keep their
      // own appearance, and adding a variant without wiring it here is not enough.
      await _pump(
        tester,
        ConstellationTagRow(
          ownTags: const [tag],
          autoTags: const [],
          filter: const ConstellationTagFilter(),
          onToggleOwn: toggled.add,
          onToggleAuto: (_) {},
          onModeChanged: (_) {},
          onAddTag: () {},
        ),
      );
      final chip = find.byType(PersonTagChip);
      final swatch = tester.element(chip).tagColors.swatchFor(tag.color);
      await tester.tap(find.text(tag.name));
      expect(toggled, [tag.id]);
      _expectFieldOwnChip(tester, chip, tag, swatch);
    });

    for (final automatic in [false, true]) {
      testWidgets(
        automatic
            ? 'standalone automatic tag with Field appearance is a solid inset pill'
            : 'standalone own tag with Field appearance keeps its accent glyph',
        (tester) async {
          const tag = PersonTag(
            id: 'workshop',
            name: 'Workshop',
            glyph: 'W',
            color: 2,
            ord: 0,
          );
          await _pump(
            tester,
            automatic
                ? const AutoTagChip(
                    name: 'Mutual contact',
                    enabled: false,
                    appearance: PersonTagChipAppearance.field,
                  )
                : PersonTagChip(
                    name: tag.name,
                    glyph: tag.glyph,
                    colorIndex: tag.color,
                    appearance: PersonTagChipAppearance.field,
                  ),
          );
          final chip = find.byType(automatic ? AutoTagChip : PersonTagChip);
          final context = tester.element(chip);
          if (automatic) {
            final tt = context.tt;
            final shape = find.descendant(
              of: chip,
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is DecoratedBox &&
                    widget.decoration is BoxDecoration,
              ),
            );
            final box =
                tester.widget<DecoratedBox>(shape).decoration as BoxDecoration;
            final label = tester.renderObject<RenderParagraph>(
              find.text('Mutual contact'),
            );
            expect(_sparkle, findsOneWidget);
            expect(
              (
                tester.getSize(shape).height,
                box.borderRadius?.resolve(Directionality.of(context)),
                box.color,
                box.border,
                label.text.style?.color,
              ),
              (
                24,
                BorderRadius.circular(TenturaRadii.tag),
                tt.inset,
                null,
                tt.textMuted,
              ),
            );
            expect(
              find.descendant(
                of: chip,
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is CustomPaint &&
                      (widget.painter != null ||
                          widget.foregroundPainter != null),
                ),
              ),
              findsNothing,
            );
          } else {
            _expectFieldOwnChip(
              tester,
              chip,
              tag,
              context.tagColors.swatchFor(tag.color),
            );
          }
        },
      );
    }
  });

  group('Component styling', () {
    for (final (label, action) in [('Оставить', 'keep'), ('×', 'remove')]) {
      testWidgets('a person tag’s $action action has a 48 px target', (
        tester,
      ) async {
        await usePhoneSurface(tester);
        final activated = <String>[];
        await _pump(
          tester,
          PersonTagChip(
            glyph: 'С',
            name: 'Соседи',
            colorIndex: 2,
            keepLabel: 'Оставить',
            onKeep: () => activated.add('keep'),
            onRemove: () => activated.add('remove'),
          ),
          locale: const Locale('ru'),
        );
        final content = label == '×' ? _removeControl : find.text(label);
        final control = find
            .ancestor(
              of: content,
              matching: find.byWidgetPredicate(
                (widget) => widget is InkResponse && widget.onTap != null,
              ),
            )
            .first;
        final region = tester.getRect(control);
        await tester.tapAt(region.topCenter + const Offset(0, 1));
        expect(activated, [action]);
        expect(region.size.shortestSide, greaterThanOrEqualTo(48));
      });
    }
  });

  group('PersonTagChip', () {
    testWidgets('has no × without onRemove', (tester) async {
      await _pump(
        tester,
        const PersonTagChip(glyph: 'N', name: 'Neighbour', colorIndex: 0),
      );

      expect(_removeControl, findsNothing);
    });

    testWidgets('shows a × that calls onRemove once when given onRemove', (
      tester,
    ) async {
      var removed = 0;
      await _pump(
        tester,
        PersonTagChip(
          glyph: 'N',
          name: 'Neighbour',
          colorIndex: 0,
          onRemove: () => removed++,
        ),
      );

      expect(_removeControl, findsOneWidget);
      await tester.tap(_removeControl);
      await tester.pump();
      expect(removed, 1);
    });

    testWidgets(
      'RU phone compact × delete keeps the chip short but hits 48 dp at the edge',
      (tester) async {
        tester.view.physicalSize = const Size(375, 667);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        var removed = 0;
        await _pump(
          tester,
          Wrap(
            children: [
              PersonTagChip(
                glyph: 'С',
                name: 'Соседи',
                colorIndex: 2,
                compact: true,
                onRemove: () => removed++,
              ),
            ],
          ),
          locale: const Locale('ru'),
        );
        final control = find.ancestor(
          of: _removeControl,
          matching: find.byWidgetPredicate(
            (w) => w is InkResponse && w.onTap != null,
          ),
        );
        final region = tester.getRect(control);
        expect(region.size.shortestSide, greaterThanOrEqualTo(48));
        await tester.tapAt(region.topCenter + const Offset(0, 1));
        await tester.tapAt(region.bottomCenter - const Offset(0, 1));
        await tester.pump();
        expect(removed, 2);
        final painted = find.descendant(
          of: find.byType(PersonTagChip),
          matching: find.byWidgetPredicate(
            (w) =>
                w is DecoratedBox &&
                w.decoration is BoxDecoration &&
                (w.decoration as BoxDecoration).borderRadius != null,
          ),
        );
        expect(tester.getSize(painted.first).height, 24);
        expect(tester.takeException(), isNull);
      },
    );

    for (final brightness in [Brightness.light, Brightness.dark]) {
      testWidgets('$brightness: selected shows check and primary border', (
        tester,
      ) async {
        await _pump(
          tester,
          const PersonTagChip(
            glyph: 'N',
            name: 'Neighbour',
            colorIndex: 2,
            selected: true,
          ),
          theme: brightness == Brightness.light
              ? TenturaTheme.light()
              : TenturaTheme.dark(),
        );

        expect(
          find.descendant(
            of: find.byType(PersonTagChip),
            matching: find.byIcon(Icons.check),
          ),
          findsOneWidget,
        );
      });
    }

    for (final brightness in [Brightness.light, Brightness.dark]) {
      for (final (glyph, selected) in [
        ('N', false),
        ('', false),
        ('N', true),
      ]) {
        testWidgets(
          '$brightness: neutral 24 px tag ($glyph, selected=$selected)',
          (
            tester,
          ) async {
            final dark = brightness == Brightness.dark;
            await _pump(
              tester,
              PersonTagChip(
                glyph: glyph,
                name: 'Neighbour',
                colorIndex: 5,
                selected: selected,
              ),
              theme: dark ? TenturaTheme.dark() : TenturaTheme.light(),
            );

            final chip = find.byType(PersonTagChip);
            final context = tester.element(chip);
            final swatch = context.tagColors.swatchFor(5);
            final onSurface = Theme.of(context).colorScheme.onSurface;
            final shape = _personChipShape(BoxShape.rectangle);
            final decoration =
                tester.widget<DecoratedBox>(shape).decoration as BoxDecoration;
            expect(
              decoration.color,
              dark ? context.tt.chipInCard : context.tt.inset,
            );
            expect(
              decoration.borderRadius,
              BorderRadius.circular(TenturaRadii.tag),
            );
            expect(
              decoration.border?.top.color,
              selected
                  ? Theme.of(context).colorScheme.primary
                  : dark
                  ? const Color(0xFF3E4C59)
                  : null,
            );
            expect(tester.getSize(shape).height, 24);
            expect(
              tester.widget<Text>(find.text('Neighbour')).style,
              TenturaText.labelMedium(onSurface),
            );
            if (!selected) {
              expect(
                tester.getSize(chip).width,
                closeTo(
                  PersonTagChip.readOnlyWidth(context, 'Neighbour'),
                  0.01,
                ),
              );
            }

            final circle = _personChipShape(BoxShape.circle);
            if (glyph.isEmpty) {
              final dot =
                  tester.widget<DecoratedBox>(circle).decoration
                      as BoxDecoration;
              expect(dot.color, swatch.accent);
              expect(tester.getSize(circle), const Size.square(8));
            } else {
              expect(circle, findsNothing);
              expect(
                tester.widget<Text>(find.text(glyph)).style?.color,
                swatch.accent,
              );
            }
          },
        );
      }
    }

    testWidgets('en: speaks "<name>, tag" once', (tester) async {
      final handle = tester.ensureSemantics();
      final l10n = lookupL10n(const Locale('en'));
      await _pump(
        tester,
        const PersonTagChip(glyph: 'N', name: 'Neighbour', colorIndex: 0),
      );

      expect(
        find.bySemanticsLabel(l10n.peopleTagsPersonChipSemantics('Neighbour')),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('ru: speaks "<name>, тег" once', (tester) async {
      final handle = tester.ensureSemantics();
      final l10n = lookupL10n(const Locale('ru'));
      await _pump(
        tester,
        const PersonTagChip(glyph: 'N', name: 'Сосед', colorIndex: 0),
        locale: const Locale('ru'),
      );

      expect(
        find.bySemanticsLabel(l10n.peopleTagsPersonChipSemantics('Сосед')),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('maxWidth caps long names without stretching short chips', (
      tester,
    ) async {
      const maxW = 280.0;
      await _pump(
        tester,
        const PersonTagChip(
          glyph: 'T',
          name: 'Short',
          colorIndex: 0,
          maxWidth: maxW,
        ),
      );
      expect(tester.getSize(find.byType(PersonTagChip)).width, lessThan(140));

      await _pump(
        tester,
        const PersonTagChip(
          glyph: 'L',
          name: 'A very long neighbour tag name that should ellipsize',
          colorIndex: 1,
          maxWidth: maxW,
        ),
      );
      expect(
        tester.getSize(find.byType(PersonTagChip)).width,
        lessThanOrEqualTo(maxW + 0.5),
      );
    });

    testWidgets('375×667 RU: tag name is visible and semantics stay Russian', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final handle = tester.ensureSemantics();
      final l10n = lookupL10n(const Locale('ru'));
      const tagName = 'Мастерская';
      await _pump(
        tester,
        const PersonTagChip(glyph: 'M', name: tagName, colorIndex: 1),
        locale: const Locale('ru'),
      );

      expect(find.text(tagName), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(
        find.bySemanticsLabel(l10n.peopleTagsPersonChipSemantics(tagName)),
        findsOneWidget,
      );
      handle.dispose();
    });
  });

  group('AutoTagChip', () {
    for (final enabled in [true, false]) {
      testWidgets('enabled=$enabled: shows the sparkle mark and the name', (
        tester,
      ) async {
        await _pump(
          tester,
          AutoTagChip(name: 'Mutual contact', enabled: enabled),
        );

        expect(_sparkle, findsOneWidget);
        expect(find.text('Mutual contact'), findsOneWidget);
      });

      testWidgets('enabled=$enabled: never offers a ×', (tester) async {
        await _pump(
          tester,
          AutoTagChip(name: 'Mutual contact', enabled: enabled),
        );

        expect(_removeControl, findsNothing);
      });
    }

    testWidgets('en: speaks "<name>, automatic tag" once', (tester) async {
      final handle = tester.ensureSemantics();
      final l10n = lookupL10n(const Locale('en'));
      await _pump(tester, const AutoTagChip(name: 'Mutual contact'));

      expect(
        find.bySemanticsLabel(
          l10n.peopleTagsAutoChipSemantics('Mutual contact'),
        ),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('ru: speaks "<name>, автоматический тег" once', (tester) async {
      final handle = tester.ensureSemantics();
      final l10n = lookupL10n(const Locale('ru'));
      await _pump(
        tester,
        const AutoTagChip(name: 'Взаимный контакт'),
        locale: const Locale('ru'),
      );

      expect(
        find.bySemanticsLabel(
          l10n.peopleTagsAutoChipSemantics('Взаимный контакт'),
        ),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('selected auto tag shows check and solid primary outline', (
      tester,
    ) async {
      await _pump(
        tester,
        const AutoTagChip(name: 'Mutual contact', selected: true),
      );

      expect(
        find.descendant(
          of: find.byType(AutoTagChip),
          matching: find.byIcon(Icons.check),
        ),
        findsOneWidget,
      );
      expect(await _classifyOutline(tester), _Outline.solid);
    });

    testWidgets('is outlined with a solid border while enabled', (
      tester,
    ) async {
      await _pump(tester, const AutoTagChip(name: 'Mutual contact'));

      expect(await _classifyOutline(tester), _Outline.solid);
    });

    testWidgets('keeps its outline but draws it dashed when disabled', (
      tester,
    ) async {
      await _pump(
        tester,
        const AutoTagChip(name: 'Mutual contact', enabled: false),
      );

      expect(await _classifyOutline(tester), _Outline.dashed);
    });
  });
}
