import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_picker.dart';
import 'package:tentura/features/forward/ui/widget/forward_tag_picker.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/typography_expectations.dart';
import 'support/forward_screen_wire_harness.dart';

const _anna = 'Uanna00000001';
const _boris = 'Uboris0000001';
const _vera = 'Uvera00000001';
const _gleb = 'Ugleb00000001';
const _dina = 'Udina00000001';
const _far = 'Ufar000000001';

final _invite = find.byKey(TestIds.key(TestIds.forwardInviteNewPerson));
final _chainRow = find.byKey(ForwardRecipientPicker.chainRowKey);
final _filterBar = find.byKey(ForwardRecipientPicker.filterBarKey);
final _inviteIcon = find.byKey(ForwardRecipientPicker.inviteIconKey);
final _search = find.byType(TenturaSearchField);

/// Анна is untouched, Борис got it from someone else, Вера from the viewer,
/// Глеб offered help, Дина withdrew, Фарид is distant.
ForwardScreenWire _wire() {
  final wire = ForwardScreenWire(
    people: [
      wireForwardPerson(_anna, 'Анна Белова', score: 90),
      wireForwardPerson(
        _boris,
        'Борис Гусев',
        kind: 'via_connection',
        viaName: 'Анна',
        score: 80,
      ),
      wireForwardPerson(_vera, 'Вера Ким', score: 70),
      wireForwardPerson(_gleb, 'Глеб Орлов', score: 60),
      wireForwardPerson(
        _dina,
        'Дина Савина',
        score: 50,
        description: 'Чиню велосипеды',
      ),
      wireForwardPerson(_far, 'Фарид Ахметов', kind: 'wider', score: 40),
    ],
  );
  wire.involvement['forwardedToIds'] = [_boris];
  wire.forwardedByMe(_vera);
  wire.involvement['helpOfferedIds'] = [_gleb];
  wire.involvement['withdrawnIds'] = [_dina];
  return wire;
}

double _top(WidgetTester tester, Finder finder) => tester.getTopLeft(finder).dy;

/// The invite row is on screen and above [others].
void _expectInviteFirst(WidgetTester tester, List<Finder> others) {
  expect(_invite.hitTestable(), findsOneWidget);
  for (final other in others) {
    expect(_top(tester, _invite), lessThan(_top(tester, other)));
  }
}

IconData? _badge(String id) {
  final badges = find
      .descendant(of: forwardRow(id), matching: find.byType(TenturaBadgeDisc))
      .evaluate();
  return badges.isEmpty
      ? null
      : (badges.single.widget as TenturaBadgeDisc).icon;
}

void main() {
  setUpAll(loadBundledBodyFont);

  testWidgets('375x667 RU: invite, chain, sections, then a collapsed network', (
    tester,
  ) async {
    final wire = _wire()..suggested.add(_dina);
    await wire.run(tester, () async {
      final canHelp = find.byKey(ForwardRecipientPicker.canHelpSectionKey);
      final direct = find.byKey(ForwardRecipientPicker.directSectionKey);
      _expectInviteFirst(tester, [_chainRow, canHelp, direct]);
      expect(_top(tester, _chainRow), lessThan(_top(tester, canHelp)));
      expect(_top(tester, canHelp), lessThan(_top(tester, direct)));
      expect(find.text('Могут помочь'), findsOneWidget);
      expect(find.text('Получит ссылку на этот запрос'), findsOneWidget);

      // People in the chain stay in their sections, marked. Suggested people
      // are not repeated there.
      expect(await forwardListed(tester), [_dina, _anna, _vera, _boris, _gleb]);
      for (final (id, icon) in [
        (_dina, Icons.remove),
        (_anna, null),
        (_vera, Icons.arrow_forward),
        (_gleb, Icons.favorite),
        (_boris, Icons.arrow_forward),
      ]) {
        await revealInForwardList(tester, forwardRow(id));
        expect(_badge(id), icon, reason: id);
      }

      final expander = find.byKey(ForwardRecipientPicker.widerExpanderKey);
      await revealInForwardList(tester, expander);
      expect(forwardRow(_far), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('375x667 RU: the chain row opens as many people as it counts', (
    tester,
  ) async {
    final wire = _wire();
    await wire.run(tester, () async {
      expect(
        find.descendant(
          of: _chainRow,
          matching: find.text('Уже в цепочке 4', findRichText: true),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Анна Белова'));
      await tester.pumpAndSettle();
      await tester.tap(_chainRow);
      await tester.pumpAndSettle();
      expect(
        await forwardListed(tester),
        unorderedEquals({_boris, _vera, _gleb, _dina}),
      );
      _expectInviteFirst(tester, [_chainRow, _filterBar]);
      expect(
        find.descendant(
          of: _filterBar,
          matching: find.text('В цепочке 4', findRichText: true),
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<TenturaListRow>(_chainRow).selected,
        isTrue,
        reason: 'it stays, so nothing below it moves',
      );
      // «Select all» belongs to tags.
      expect(find.byKey(ForwardRecipientPicker.selectAllKey), findsNothing);

      await tester.tap(find.byKey(ForwardRecipientPicker.closeFilterKey));
      await tester.pumpAndSettle();
      expect(_chainRow, findsOneWidget);
      expect(await forwardListed(tester), contains(_anna));
      expect(wire.cubit.state.selectedIds, {_anna});
    });
  });

  testWidgets('375x667 RU: the invite row is first with a tag filter', (
    tester,
  ) async {
    final wire = _wire();
    wire.tags['Соседи'] = [_anna, _vera];
    await wire.run(tester, () async {
      wire.cubit.toggleTagFilter('T-Соседи', [_anna, _vera]);
      await tester.pumpAndSettle();
      expect(await forwardListed(tester), unorderedEquals({_anna, _vera}));
      _expectInviteFirst(tester, [_filterBar, forwardRow(_anna)]);
    });
  });

  testWidgets('375x667 RU: results by name, then by description', (
    tester,
  ) async {
    final wire = _wire();
    wire.people.add(
      wireForwardPerson('Uvelo00000001', 'Велосипедов Иван', score: 10),
    );
    await wire.run(tester, () async {
      await tester.enterText(_search, 'велосипед');
      await tester.pumpAndSettle();
      final byName = find.byKey(ForwardRecipientPicker.byNameSectionKey);
      final canHelp = find.byKey(ForwardRecipientPicker.canHelpSectionKey);
      _expectInviteFirst(tester, [byName, canHelp]);
      expect(_top(tester, byName), lessThan(_top(tester, canHelp)));
      expect(find.text('Пригласить нового человека'), findsOneWidget);
      expect(await forwardListed(tester), ['Uvelo00000001', _dina]);
    });
  });

  testWidgets('375x667 RU: nobody found offers to invite by that name', (
    tester,
  ) async {
    final wire = _wire();
    await wire.run(tester, () async {
      await tester.enterText(_search, 'Зинаида');
      await tester.pumpAndSettle();
      final empty = find.text('Среди ваших людей никого не нашли.');
      expect(find.text('Пригласить: Зинаида'), findsOneWidget);
      _expectInviteFirst(tester, [empty]);

      await tester.tap(_invite);
      await tester.pumpAndSettle();
      final created = wire.sentNamed('InvitationCreate').single.variables;
      expect(created['addresseeName'], 'Зинаида');
      expect(created['beaconId'], isNotEmpty);
    });
  });

  testWidgets('375x667 RU: with no connections only the invite is offered', (
    tester,
  ) async {
    final wire = ForwardScreenWire(people: []);
    wire.tags['Соседи'] = [_anna];
    await wire.run(tester, () async {
      final hint = find.text('Здесь появятся ваши люди');
      _expectInviteFirst(tester, [hint]);
      expect(_search, findsNothing);
      expect(find.byKey(ForwardTagsButton.buttonKey), findsNothing);
      expect(_chainRow, findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('375x667 RU: the invite moves to the top bar on scroll', (
    tester,
  ) async {
    final wire = _wire();
    wire.people.addAll([
      for (var i = 0; i < 30; i++)
        wireForwardPerson('Umany00000${100 + i}', 'Человек $i', score: 5),
    ]);
    await wire.run(tester, () async {
      expect(_inviteIcon, findsNothing);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(_invite.hitTestable(), findsNothing);
      expect(
        find.descendant(
          of: find.byType(TenturaTopBar),
          matching: _inviteIcon.hitTestable(),
        ),
        findsOneWidget,
      );
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 600));
      await tester.pumpAndSettle();
      expect(_inviteIcon, findsNothing);
    });
  });

  testWidgets('the footer appears with the first pick and can clear it', (
    tester,
  ) async {
    final wire = _wire();
    await wire.run(tester, () async {
      final send = find.byKey(TestIds.key(TestIds.forwardSubmit));
      final clear = find.byKey(TestIds.key(TestIds.forwardClearSelection));
      expect(send, findsNothing);
      await tester.tap(find.text('Анна Белова'));
      await tester.pumpAndSettle();
      expect(send.hitTestable(), findsOneWidget);
      await tester.tap(clear);
      await tester.pumpAndSettle();
      expect(wire.cubit.state.selectedIds, isEmpty);
      expect(send, findsNothing);
    });
  });
}
