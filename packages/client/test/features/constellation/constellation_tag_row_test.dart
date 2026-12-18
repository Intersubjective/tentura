import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/domain/constellation_tag_filter.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_row.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/semantics_free_tooltip.dart';

import '../../support/phone_surface.dart';

const _modeToggle = ValueKey('constellation-tag-mode-toggle');

const _neighbour = PersonTag(
  id: 'T1',
  name: 'Neighbour',
  glyph: 'N',
  color: 0,
  ord: 0,
);
const _helped = PersonTag(
  id: 'T2',
  name: 'Helped me',
  glyph: 'H',
  color: 1,
  ord: 1,
);

Future<void> _pump(
  WidgetTester tester, {
  List<PersonTag> ownTags = const [],
  ConstellationTagFilter filter = const ConstellationTagFilter(),
  ValueChanged<String>? onToggleOwn,
  ValueChanged<ConstellationTagFilterMode>? onModeChanged,
  VoidCallback? onAddTag,
  VoidCallback? onShowAll,
  Locale locale = const Locale('en'),
  List<ConstellationAutoTagKind> autoTags = const [],
  ValueChanged<ConstellationAutoTagKind>? onToggleAuto,
}) => tester.pumpWidget(
  MaterialApp(
    locale: locale,
    theme: TenturaTheme.light(),
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    home: Scaffold(
      body: ConstellationTagRow(
        ownTags: ownTags,
        autoTags: autoTags,
        filter: filter,
        onToggleOwn: onToggleOwn ?? (_) {},
        onToggleAuto: onToggleAuto ?? (_) {},
        onModeChanged: onModeChanged ?? (_) {},
        onAddTag: onAddTag ?? () {},
        onShowAll: onShowAll ?? () {},
      ),
    ),
  ),
);

void main() {
  group('Field chrome', () {
    for (final (locale, title, selectedTitle) in [
      (const Locale('en'), 'All tags', 'All tags, 2 selected'),
      (const Locale('ru'), 'Все теги', 'Все теги, выбрано: 2'),
    ]) {
      testWidgets(
        '$locale: the All tags button has one name and opens the tag list',
        (tester) async {
          await usePhoneSurface(tester);
          final semantics = tester.ensureSemantics();
          try {
            var opened = 0;
            final button = find.byKey(ConstellationTagRow.allTagsButtonKey);
            final glyph = find.descendant(
              of: button,
              matching: find.byIcon(Icons.label_outline),
            );
            final ttInfo = <(double?, Color?, Color)>[];
            final accessibleNames = <(String, String, String)>[];
            for (final selected in [false, true]) {
              await _pump(
                tester,
                locale: locale,
                onShowAll: () => opened++,
                ownTags: selected ? [_neighbour, _helped] : const [],
                filter: selected
                    ? const ConstellationTagFilter(selectedOwn: {'T1', 'T2'})
                    : const ConstellationTagFilter(),
              );
              if (!selected) {
                expect(find.byType(PersonTagChip), findsNothing);
                expect(
                  find.text(lookupL10n(locale).constellationTagRowAdd),
                  findsOneWidget,
                );
              }
              expect(
                find.bySemanticsLabel(selected ? selectedTitle : title),
                findsOneWidget,
              );
              final tooltip = find.ancestor(
                of: button,
                matching: find.byType(SemanticsFreeTooltip),
              );
              expect(
                tester.widget<SemanticsFreeTooltip>(tooltip).message,
                title,
              );
              final data = tester.getSemantics(button).getSemanticsData();
              final names = <String>[];
              bool visit(SemanticsNode node) {
                if (node.isMergedIntoParent) return true;
                final data = node.getSemanticsData();
                names.addAll(
                  [
                    data.label,
                    data.tooltip,
                  ].where((text) => text.contains(title)),
                );
                node.visitChildren(visit);
                return true;
              }

              visit(
                tester
                    .binding
                    .renderViews
                    .single
                    .owner!
                    .semanticsOwner!
                    .rootSemanticsNode!,
              );
              accessibleNames.add((
                data.label,
                data.tooltip,
                names.join(' | '),
              ));
              final icon = tester.widget<Icon>(glyph);
              final context = tester.element(glyph);
              final inherited = IconTheme.of(context);
              ttInfo.add((
                icon.size ?? inherited.size,
                icon.color ?? inherited.color,
                context.tt.icon,
              ));
              await tester.tap(button);
              await tester.pumpAndSettle();
              expect(opened, selected ? 2 : 1);
              expect(tester.takeException(), isNull);
            }
            expect(accessibleNames, [
              (title, '', title),
              (selectedTitle, '', selectedTitle),
            ]);
            for (final (size, color, neutral) in ttInfo) {
              expect((size, color), (20, neutral));
            }
          } finally {
            semantics.dispose();
          }
        },
      );
    }

    for (final selected in [false, true]) {
      testWidgets(
        'automatic tag shows a solid inset pill inside a full tap target (selected: $selected)',
        (tester) async {
          await usePhoneSurface(tester);
          const kind = ConstellationAutoTagKind.mutualContact;
          final toggled = <ConstellationAutoTagKind>[];
          const locale = Locale('ru');
          await _pump(
            tester,
            locale: locale,
            autoTags: [kind],
            onToggleAuto: toggled.add,
            filter: selected
                ? const ConstellationTagFilter(selectedAuto: {kind})
                : const ConstellationTagFilter(),
          );
          final chip = find.byType(AutoTagChip);
          final target = find.ancestor(
            of: chip,
            matching: find.byType(InkWell),
          );
          await tester.ensureVisible(target);
          final region = tester.getRect(target);
          expect(region.size.shortestSide, greaterThanOrEqualTo(48));
          await tester.tapAt(region.topCenter + const Offset(0, 1));
          await tester.pumpAndSettle();
          expect(toggled, [kind]);
          expect(tester.takeException(), isNull);

          final label = find.text(
            constellationAutoTagName(lookupL10n(locale), kind),
          );
          final paint = tester.renderObject<RenderParagraph>(label);
          final tt = tester.element(chip).tt;
          final shape = find.descendant(
            of: chip,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is DecoratedBox && widget.decoration is BoxDecoration,
            ),
          );
          final decoration =
              tester.widget<DecoratedBox>(shape).decoration as BoxDecoration;
          final sparkle = find.descendant(
            of: chip,
            matching: find.text('✦', findRichText: true),
          );
          final customOutlines = find.descendant(
            of: chip,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is CustomPaint &&
                  (widget.painter != null || widget.foregroundPainter != null),
            ),
          );
          expect(sparkle, findsOneWidget);
          expect(
            (
              tester.getSize(shape).height,
              decoration.borderRadius?.resolve(
                Directionality.of(tester.element(chip)),
              ),
              decoration.color,
              decoration.border,
              paint.text.style?.color,
              customOutlines.evaluate().length,
            ),
            (
              24,
              BorderRadius.circular(TenturaRadii.tag),
              tt.inset,
              null,
              tt.textMuted,
              0,
            ),
          );
        },
      );
    }
  });

  group('Component styling', () {
    for (final layout in ConstellationTagRowLayout.values) {
      testWidgets(
        'Field tag toggles have 48 px targets in the ${layout.name} row',
        (
          tester,
        ) async {
          await usePhoneSurface(tester);
          final activated = <Object>[];
          final autoTag = ConstellationAutoTagKind.values.first;
          await tester.pumpWidget(
            MaterialApp(
              locale: const Locale('ru'),
              theme: TenturaTheme.light(),
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              home: Scaffold(
                body: ConstellationTagRow(
                  ownTags: const [_neighbour],
                  autoTags: [autoTag],
                  filter: const ConstellationTagFilter(),
                  onToggleOwn: activated.add,
                  onToggleAuto: activated.add,
                  onModeChanged: (_) {},
                  onAddTag: () {},
                  layout: layout,
                ),
              ),
            ),
          );

          final regions = <String, Size>{};
          for (final (type, name) in [
            (PersonTagChip, 'own tag'),
            (AutoTagChip, 'automatic tag'),
          ]) {
            final action = find.ancestor(
              of: find.byType(type),
              matching: find.byType(InkWell),
            );
            expect(action, findsOneWidget);
            await tester.ensureVisible(action);
            final region = tester.getRect(action);
            regions[name] = region.size;
            await tester.tapAt(region.topCenter + const Offset(0, 1));
            await tester.pump();
          }
          expect(activated, [_neighbour.id, autoTag]);
          expect(
            regions.entries.where((entry) => entry.value.shortestSide < 48),
            isEmpty,
            reason: 'Tags with a tappable region smaller than 48 × 48',
          );
        },
      );
    }
  });

  group('ConstellationTagRow', () {
    testWidgets('without own tags row 1 is a single "+ Tag"', (tester) async {
      var added = 0;
      await _pump(tester, onAddTag: () => added++);

      expect(find.text('+ Tag'), findsOneWidget);
      expect(find.byType(PersonTagChip), findsNothing);
      expect(find.textContaining('More'), findsNothing);
      // No counters of any kind: not a "More N", not a per-tag count.
      expect(
        find.byWidgetPredicate(
          (w) => w is Text && RegExp(r'\d').hasMatch(w.data ?? ''),
        ),
        findsNothing,
      );
      expect(find.byKey(_modeToggle), findsNothing);

      await tester.tap(find.text('+ Tag'));
      expect(added, 1);
    });

    testWidgets('own tags show as chips and tapping one toggles it', (
      tester,
    ) async {
      final toggled = <String>[];
      await _pump(
        tester,
        ownTags: const [_neighbour, _helped],
        onToggleOwn: toggled.add,
      );

      expect(find.byType(PersonTagChip), findsNWidgets(2));
      expect(find.text('+ Tag'), findsNothing);

      await tester.tap(find.text('Helped me'));
      expect(toggled, ['T2']);
    });

    testWidgets('selected own tag shows a check mark in the scroll row', (
      tester,
    ) async {
      await _pump(
        tester,
        ownTags: const [_neighbour, _helped],
        filter: const ConstellationTagFilter(selectedOwn: {'T1'}),
      );

      expect(
        find.descendant(
          of: find.byType(PersonTagChip),
          matching: find.byIcon(Icons.check),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the and/or switch appears only with two tags selected', (
      tester,
    ) async {
      await _pump(
        tester,
        ownTags: const [_neighbour, _helped],
        filter: const ConstellationTagFilter(selectedOwn: {'T1'}),
      );
      expect(find.byKey(_modeToggle), findsNothing);

      await _pump(
        tester,
        ownTags: const [_neighbour, _helped],
        filter: const ConstellationTagFilter(selectedOwn: {'T1', 'T2'}),
      );
      expect(find.byKey(_modeToggle), findsOneWidget);
    });

    testWidgets('the switch asks for "and" when the filter is on "or"', (
      tester,
    ) async {
      final modes = <ConstellationTagFilterMode>[];
      await _pump(
        tester,
        ownTags: const [_neighbour, _helped],
        filter: const ConstellationTagFilter(selectedOwn: {'T1', 'T2'}),
        onModeChanged: modes.add,
      );

      await tester.tap(find.byKey(_modeToggle));

      expect(modes, [ConstellationTagFilterMode.and]);
    });
  });
}
