import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_picker.dart';
import 'package:tentura/features/forward/ui/widget/forward_tag_picker.dart';
import 'package:tentura/features/people_tags/ui/widget/people_tag_filter_menu.dart';

import '../../support/typography_expectations.dart';
import 'support/forward_screen_wire_harness.dart';

const _marina = 'Umarina000001';
const _joost = 'Ujoost0000001';
const _igor = 'Uigor00000001';
const _olga = 'Uolga00000001';
const _sanne = 'Usanne0000001';

ForwardScreenWire _wire() {
  final wire = ForwardScreenWire(
    people: [
      wireForwardPerson(_marina, 'Марина Котова', score: 100),
      wireForwardPerson(_joost, 'Joost van den Berg', score: 90),
      wireForwardPerson(
        _igor,
        'Игорь Лапшин',
        score: 80,
        pausedUntil: DateTime.now().add(const Duration(days: 9)),
      ),
      wireForwardPerson(_olga, 'Ольга Римская', score: 70),
      wireForwardPerson(_sanne, 'Sanne de Vries', score: 60),
    ],
  );
  wire.involvement['forwardedToIds'] = [_joost];
  wire.tags['Соседи по дому'] = [_marina, _joost, _igor];
  wire.tags['Музыканты'] = [_marina, _olga];
  return wire;
}

final _button = find.byKey(PeopleTagFilterMenu.buttonKey);

// The menu button passes its key on to the item it builds, hence two matches.
Finder _items(String tag) =>
    find.byKey(PeopleTagFilterMenu.itemKey('T-$tag')).hitTestable();

Finder _item(String tag) => _items(tag).first;

void main() {
  setUpAll(loadBundledBodyFont);

  testWidgets('375x667 RU: tags narrow the list and do not select', (
    tester,
  ) async {
    final wire = _wire();
    await wire.run(tester, () async {
      expect(find.byType(TenturaSearchField).hitTestable(), findsOneWidget);
      expect(find.byType(ForwardTagCloud), findsNothing);
      await revealInForwardList(tester, forwardRow(_sanne));
      await tester.tap(find.text('Sanne de Vries'));
      await tester.pumpAndSettle();

      await tester.tap(_button);
      await tester.pumpAndSettle();
      await tester.tap(_item('Соседи по дому'));
      await tester.pumpAndSettle();
      expect(_item('Музыканты'), findsOneWidget, reason: 'menu stays open');
      expect(
        await forwardListed(tester),
        unorderedEquals({_marina, _joost, _igor}),
      );
      await tester.tap(_item('Музыканты'));
      await tester.pumpAndSettle();
      expect(
        await forwardListed(tester),
        unorderedEquals({_marina, _joost, _igor, _olga}),
        reason: 'union',
      );
      expect(wire.cubit.state.selectedIds, {_sanne});

      await tester.tap(find.byKey(PeopleTagFilterMenu.doneKey));
      await tester.pumpAndSettle();
      expect(_items('Музыканты'), findsNothing);
      expect(find.text('Теги · 2'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(ForwardRecipientPicker.filterBarKey),
          matching: find.text(
            'Соседи по дому, Музыканты 4',
            findRichText: true,
          ),
        ),
        findsOneWidget,
      );

      // Joost is in the chain and Игорь takes no requests.
      expect(find.text('Выбрать новых (2)'), findsOneWidget);
      await tester.tap(find.byKey(ForwardRecipientPicker.selectAllKey));
      await tester.pumpAndSettle();
      expect(wire.cubit.state.selectedIds, {_sanne, _marina, _olga});

      await tester.tap(find.byKey(ForwardRecipientPicker.closeFilterKey));
      await tester.pumpAndSettle();
      expect(find.byKey(ForwardRecipientPicker.filterBarKey), findsNothing);
      expect(await forwardListed(tester), contains(_sanne));
      expect(wire.cubit.state.selectedIds, {_sanne, _marina, _olga});
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('375x667 RU: Back closes the menu, then leaves', (tester) async {
    final wire = _wire();
    await wire.run(tester, () async {
      await tester.tap(_button);
      await tester.pumpAndSettle();
      expect(_item('Музыканты'), findsOneWidget);
      expect(TenturaOpenMenus.closeTopmost(), isTrue);
      await tester.pumpAndSettle();
      expect(_items('Музыканты'), findsNothing);
      expect(find.byType(ForwardRecipientPicker), findsOneWidget);
      expect(TenturaOpenMenus.closeTopmost(), isFalse);
    });
  });

  testWidgets('375x667 RU: search works inside the filter', (tester) async {
    final wire = _wire();
    await wire.run(tester, () async {
      wire.cubit.toggleTagFilter('T-Музыканты', [_marina, _olga]);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'римск');
      await tester.pumpAndSettle();
      // The label floats above the field: the top bar must not cut it.
      expect(
        tester.getTopLeft(find.text('Имя или умение')).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(find.byType(AppBar)).dy),
      );
      expect(await forwardListed(tester), unorderedEquals({_olga}));
    });
  });

  testWidgets('1440x900: the tags are chips, there is no menu', (
    tester,
  ) async {
    final wire = _wire();
    await wire.run(tester, size: kWideForwardSurface, () async {
      expect(_button, findsNothing);
      await tester.tap(
        find.byKey(const ValueKey('forward-tag-chip-T-Музыканты')),
      );
      await tester.pumpAndSettle();
      expect(await forwardListed(tester), unorderedEquals({_marina, _olga}));
      expect(wire.cubit.state.selectedIds, isEmpty);
      expect(find.text('Выбрать всех (2)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('opened from a tag: filtered, its people selected', (
    tester,
  ) async {
    final wire = _wire();
    await wire.run(tester, initialTagIds: {'T-Музыканты'}, () async {
      expect(await forwardListed(tester), unorderedEquals({_marina, _olga}));
      expect(wire.cubit.state.selectedIds, {_marina, _olga});
    });
  });

  testWidgets('375x667 RU, text scale 2: ten tags fit the menu', (
    tester,
  ) async {
    final wire = _wire();
    for (var i = 0; i < 8; i++) {
      wire.tags['Очень длинное название тега $i'] = [_marina];
    }
    await wire.run(tester, textScale: 2, () async {
      await tester.tap(_button);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(PeopleTagFilterMenu.doneKey));
      await tester.pumpAndSettle();
      expect(
        find.byKey(PeopleTagFilterMenu.doneKey).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
