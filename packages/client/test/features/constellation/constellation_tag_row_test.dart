import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/components/person_tag_chip.dart';
import 'package:tentura/design_system/tentura_theme.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_tag_lens_cubit.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_row.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/ui/l10n/l10n.dart';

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
}) => tester.pumpWidget(
  MaterialApp(
    locale: const Locale('en'),
    theme: TenturaTheme.light(),
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    home: Scaffold(
      body: ConstellationTagRow(
        ownTags: ownTags,
        autoTags: const [],
        filter: filter,
        onToggleOwn: onToggleOwn ?? (_) {},
        onToggleAuto: (_) {},
        onModeChanged: onModeChanged ?? (_) {},
        onAddTag: onAddTag ?? () {},
      ),
    ),
  ),
);

Future<void> _pumpInteractiveRow(
  WidgetTester tester,
  ConstellationTagLensCubit lens,
  ConstellationTagRowLayout layout,
  Locale locale,
) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: Scaffold(
        body: BlocBuilder<ConstellationTagLensCubit, ConstellationTagFilter>(
          bloc: lens,
          builder: (_, filter) => ConstellationTagRow(
            layout: layout,
            ownTags: const [_neighbour, _helped],
            autoTags: ConstellationAutoTagKind.values,
            filter: filter,
            onToggleOwn: lens.toggleOwn,
            onToggleAuto: lens.toggleAuto,
            onModeChanged: lens.setMode,
            onAddTag: () {},
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('Field tag row rules and icons', () {
    for (final layout in ConstellationTagRowLayout.values) {
      for (final locale in [const Locale('en'), const Locale('ru')]) {
        testWidgets('the ${layout.name} row announces the active rule and '
            'returns to union after deselection in ${locale.languageCode}', (
          tester,
        ) async {
          if (locale.languageCode == 'ru') await usePhoneSurface(tester);
          final lens = ConstellationTagLensCubit();
          addTearDown(lens.close);
          await _pumpInteractiveRow(tester, lens, layout, locale);
          final l10n = lookupL10n(locale);
          final union = l10n.constellationTagModeOr;
          final intersection = l10n.constellationTagModeAnd;
          final advanced = find.byKey(ConstellationTagRow.modeToggleKey);

          Future<void> tap(Finder control) async {
            await tester.ensureVisible(control);
            await tester.pumpAndSettle();
            await tester.tap(control);
            await tester.pumpAndSettle();
          }

          void expectNoRule() {
            expect(advanced, findsNothing);
            expect(find.text(union), findsNothing);
            expect(find.text(intersection), findsNothing);
          }

          void expectRule(String active, String inactive) {
            expect(advanced, findsOneWidget);
            expect(find.text(active).hitTestable(), findsOneWidget);
            expect(
              find.bySemanticsLabel(RegExp(RegExp.escape(active))),
              findsWidgets,
            );
            expect(find.text(inactive), findsNothing);
          }

          expectNoRule();
          await tap(find.text(_neighbour.name));
          expectNoRule();
          // Count an own and an automatic tag together.
          final second = find.text(l10n.constellationAutoTagITrust);
          await tap(second);
          expectRule(union, intersection);
          await tap(advanced);
          expectRule(intersection, union);
          await tap(second);
          expectNoRule();
          await tap(second);
          expectRule(union, intersection);
        });
      }

      testWidgets('the ${layout.name} row shows tag glyphs and leading icons', (
        tester,
      ) async {
        final lens = ConstellationTagLensCubit()
          ..toggleOwn(_neighbour.id)
          ..toggleOwn(_helped.id);
        addTearDown(lens.close);
        await _pumpInteractiveRow(tester, lens, layout, const Locale('en'));

        for (final tag in [_neighbour, _helped]) {
          final chip = find.ancestor(
            of: find.text(tag.name),
            matching: find.byType(PersonTagChip),
          );
          expect(
            find.descendant(of: chip, matching: find.text(tag.glyph)),
            findsOneWidget,
          );
        }
        final missingIcons = <String>[];
        final l10n = lookupL10n(const Locale('en'));
        for (final kind in ConstellationAutoTagKind.values) {
          final label = constellationAutoTagName(l10n, kind);
          final chip = find.ancestor(
            of: find.text(label),
            matching: find.byType(AutoTagChip),
          );
          expect(chip, findsOneWidget);
          // The chips are unselected, so a selection check mark cannot pass.
          final icons = find.descendant(of: chip, matching: find.byType(Icon));
          if (icons.evaluate().isEmpty) missingIcons.add(label);
        }
        final advanced = find.byKey(ConstellationTagRow.modeToggleKey);
        expect(advanced, findsOneWidget);
        if (find
            .descendant(of: advanced, matching: find.byType(Icon))
            .evaluate()
            .isEmpty) {
          missingIcons.add('Advanced');
        }
        expect(missingIcons, isEmpty, reason: 'Controls missing their icons');
      });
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
