import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_row.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/typography_expectations.dart';
import 'support/forward_screen_wire_harness.dart';

const _longest = 'Константин Константинопольский-Преображенский';

ForwardScreenWire _wire() {
  final wire = ForwardScreenWire(
    people: [
      wireForwardPerson('U00000000001', 'Марина Котова', score: 100),
      wireForwardPerson(
        'U00000000002',
        'Игорь Лапшин',
        score: 90,
        pausedUntil: DateTime.now().add(const Duration(days: 9)),
      ),
      wireForwardPerson('U00000000003', _longest, score: 80),
      wireForwardPerson(
        'U00000000004',
        'Sanne de Vries',
        score: 70,
        kind: 'via_connection',
        viaName: 'Марина Котова',
      ),
      wireForwardPerson(
        'U00000000005',
        _longest,
        score: 60,
        kind: 'via_connection',
        viaName: _longest,
      ),
    ],
  );
  wire.tags['Соседи'] = ['U00000000001'];
  return wire;
}

Finder _details(String id) =>
    find.byKey(TestIds.key(TestIds.forwardRecipientDetails(id)));

Rect _textRect(WidgetTester tester, String id, String text) => tester.getRect(
  find.descendant(of: forwardRow(id), matching: find.text(text)),
);

void main() {
  setUpAll(loadBundledBodyFont);

  testWidgets('375x667 RU: rows are 56 dp and no control covers a name', (
    tester,
  ) async {
    await _wire().run(tester, () async {
      // One caption at most: why not, through whom, or nothing.
      for (final (id, caption) in [
        ('U00000000001', null),
        ('U00000000002', 'Не берёт запросы до'),
        ('U00000000004', 'поручился Марина Котова'),
      ]) {
        await revealInForwardList(tester, forwardRow(id));
        expect(tester.getSize(forwardRow(id)).height, 56, reason: id);
        final shown = find.descendant(
          of: forwardRow(id),
          matching: find.byType(ForwardRecipientCaptionText),
        );
        expect(shown, caption == null ? findsNothing : findsOneWidget);
        if (caption != null) {
          expect(
            find.descendant(of: shown, matching: find.textContaining(caption)),
            findsOneWidget,
          );
        }
      }
      // A person who cannot be picked has no checkbox and no empty slot.
      expect(forwardCheckbox('U00000000002'), findsNothing);

      for (final id in ['U00000000003', 'U00000000005']) {
        await revealInForwardList(tester, forwardRow(id));
        final name = _textRect(tester, id, _longest);
        expect(
          name.overlaps(tester.getRect(forwardCheckbox(id))),
          isFalse,
          reason: 'the checkbox must not cover the name',
        );
        expect(name.overlaps(tester.getRect(_details(id))), isFalse);
        expect(name.width, greaterThan(180));
      }
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('375x667 RU: selecting shows no reasons control', (tester) async {
    final wire = _wire();
    await wire.run(tester, () async {
      await tester.tap(find.text('Марина Котова').first);
      await tester.pumpAndSettle();
      expect(wire.cubit.state.selectedIds, {'U00000000001'});
      expect(find.byIcon(Icons.label_outline), findsNothing);
      expect(
        find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == 'CapabilityChipSet',
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('375x667 RU: the avatar opens the card and does not select', (
    tester,
  ) async {
    final wire = _wire();
    await wire.run(tester, () async {
      await tester.tap(_details('U00000000001'));
      await tester.pumpAndSettle();
      expect(wire.cubit.state.selectedIds, isEmpty);
      final sheet = find.byType(BottomSheet);
      expect(sheet, findsOneWidget);
      expect(
        find.descendant(of: sheet, matching: find.text('Соседи')),
        findsOneWidget,
        reason: 'the card shows the tags the viewer gave this person',
      );
      final chip = find.descendant(
        of: sheet,
        matching: find.byType(PersonTagChip),
      );
      expect(
        tester.widget<PersonTagChip>(chip).appearance,
        PersonTagChipAppearance.field,
        reason: 'in its colour, as on the Field',
      );
      expect(find.textContaining('Совпадает'), findsNothing);

      await tester.tap(find.widgetWithText(FilledButton, 'Выбрать'));
      await tester.pumpAndSettle();
      expect(wire.cubit.state.selectedIds, {'U00000000001'});
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('375x667 RU, text scale 2: rows grow and nothing is clipped', (
    tester,
  ) async {
    await _wire().run(tester, textScale: 2, () async {
      for (final id in [
        'U00000000001',
        'U00000000002',
        'U00000000003',
        'U00000000004',
        'U00000000005',
      ]) {
        await revealInForwardList(tester, forwardRow(id));
        final row = tester.getRect(forwardRow(id));
        expect(row.height, greaterThanOrEqualTo(56));
        for (final text in tester.widgetList<Text>(
          find.descendant(of: forwardRow(id), matching: find.byType(Text)),
        )) {
          expect(text.maxLines, anyOf(isNull, 1));
          final rect = tester.getRect(find.byWidget(text));
          expect(row.contains(rect.topLeft), isTrue);
          expect(row.expandToInclude(rect), row);
        }
      }
      expect(
        tester.getSize(forwardRow('U00000000005')).height,
        greaterThan(56),
      );
      expect(tester.takeException(), isNull);
    });
  });
}
