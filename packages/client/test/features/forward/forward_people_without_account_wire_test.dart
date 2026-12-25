// People without an account in the recipient list, over the real path: the
// viewer's own list, the pending forwards and one link per person.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_temporary_outline.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/forward/ui/message/forward_messages.dart';
import 'package:tentura/features/forward/ui/widget/forward_handover_links_sheet.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_picker.dart';
import 'package:tentura/features/forward/ui/widget/forward_send_form.dart';
import 'package:tentura/ui/dialog/share_code_dialog.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/typography_expectations.dart';
import 'support/forward_screen_wire_harness.dart';

const _anna = 'Uanna00000001';
const _boris = 'Uboris0000001';
const _gena = 'PHgena0000001';
const _dina = 'PHdina0000001';
const _sent = 'PHsent0000001';

ForwardScreenWire _wire() =>
    ForwardScreenWire(
        people: [
          wireForwardPerson(_anna, 'Анна Белова', score: 90),
          wireForwardPerson(_boris, 'Борис Ли', score: 80),
        ],
      )
      ..phantoms.addAll({
        _gena: 'Гена автосервис',
        _dina: 'Дина няня',
        _sent: 'Семён с дачи',
      });

final _footer = find.byKey(TestIds.key(TestIds.forwardSubmit));
final _send = find.byKey(TestIds.key(TestIds.forwardSendFormSubmit));

Finder _in(String id, Finder target) =>
    find.descendant(of: forwardRow(id), matching: target);

Finder _linkOf(String id) => find.byKey(forwardHandoverRowKey(id));

Future<void> _pick(WidgetTester tester, List<String> ids) async {
  for (final id in ids) {
    await revealInForwardList(tester, forwardCheckbox(id));
    await tester.tap(forwardCheckbox(id));
    await tester.pumpAndSettle();
  }
}

Future<void> _note(WidgetTester tester, String id, String text) async {
  await tester.ensureVisible(find.byKey(ForwardSendForm.noteButtonKey(id)));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ForwardSendForm.noteButtonKey(id)));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.descendant(
      of: find.byKey(ForwardSendForm.recipientKey(id)),
      matching: find.byType(TextField),
    ),
    text,
  );
  await tester.pumpAndSettle();
}

List<Map<String, dynamic>> _linkRequests(ForwardScreenWire wire) => [
  for (final request in wire.sentNamed('ForwardRequestToPlaceholder'))
    request.variables,
];

void main() {
  setUpAll(loadBundledBodyFont);

  testWidgets(
    '375x667 RU: two accounts and two people without one go in one send',
    (tester) async {
      final wire = _wire();
      await wire.run(tester, () async {
        await revealInForwardList(tester, forwardRow(_gena));
        expect(
          _in(_gena, find.byType(ConstellationTemporaryOutline)),
          findsOneWidget,
        );
        expect(_in(_gena, find.text('Ещё не в Тентуре')), findsOneWidget);
        expect(tester.takeException(), isNull);

        await _pick(tester, [_anna, _boris, _gena, _dina]);
        await tester.tap(_footer);
        await tester.pumpAndSettle();
        expect(find.text('Переслать 4 людям'), findsOneWidget);
        await _note(tester, _gena, 'Глянешь машину?');
        await tester.enterText(
          find.byKey(ForwardSendForm.sharedNoteKey),
          'Всем привет',
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Гена автосервис, Дина няня'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.tap(_send);
        await tester.pumpAndSettle();

        final forward = wire.sentNamed('ForwardBeacon').single;
        expect(forward.variables['recipientIds'], [_anna, _boris]);
        final links = _linkRequests(wire);
        expect(
          {for (final v in links) v['phantomId']: v['note']},
          {
            _gena: 'Глянешь машину?',
            _dina: 'Всем привет',
          },
        );
        expect(links.map((v) => v['preapprove']), everyElement(isFalse));
        expect(
          wire.sent.indexOf(forward),
          lessThan(
            wire.sent.indexWhere(
              (r) => r.operationName == 'ForwardRequestToPlaceholder',
            ),
          ),
        );

        expect(find.text('Передайте ссылки сами'), findsOneWidget);
        expect(_linkOf(_gena), findsOneWidget);
        expect(_linkOf(_dina), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(
          find.descendant(
            of: _linkOf(_dina),
            matching: find.text('Дина няня'),
          ),
        );
        await tester.pumpAndSettle();
        final dialog = tester.widget<ShareCodeDialog>(
          find.byType(ShareCodeDialog),
        );
        expect(dialog.header, 'Дина няня');
        expect(dialog.link, startsWith('http'));
        expect(dialog.link, endsWith(forwardPhantomLink(_dina)));
        await tester.tapAt(const Offset(4, 4));
        await tester.pumpAndSettle();
        expect(find.byType(ShareCodeDialog), findsNothing);
        await tester.tap(find.byType(TenturaDismissButton));
        await tester.pumpAndSettle();
        expect(wire.cubit.state.selectedIds, isEmpty);

        // They are in the chain now, sent by the viewer.
        await revealInForwardList(tester, forwardRow(_gena));
        expect(_in(_gena, find.textContaining('от вас')), findsOneWidget);
        expect(forwardCheckbox(_gena), findsNothing);
      });
    },
  );

  testWidgets(
    '375x667 RU: one failed link leaves the other, and only it is retried',
    (tester) async {
      final wire = _wire()..failingPhantoms.add(_dina);
      await wire.run(tester, () async {
        await _pick(tester, [_anna, _gena, _dina]);
        await tester.tap(_footer);
        await tester.pumpAndSettle();
        await _note(tester, _dina, 'Есть вечер?');
        await tester.tap(_send);
        await tester.pumpAndSettle();

        expect(_linkOf(_gena), findsOneWidget);
        expect(_linkOf(_dina), findsNothing);
        await tester.tap(find.byType(TenturaDismissButton));
        await tester.pumpAndSettle();
        expect(wire.cubit.state.selectedIds, {_dina});
        final message = [
          for (final effect in wire.effects.emitted)
            if (effect case ShowMessage(
              message: final ForwardLinksFailedMessage message,
            ))
              message,
        ].single;
        expect(message.toRu, contains('Дина няня'));

        wire.failingPhantoms.clear();
        await tester.tap(_footer);
        await tester.pumpAndSettle();
        expect(find.text('Есть вечер?'), findsOneWidget);
        await tester.tap(_send);
        await tester.pumpAndSettle();
        expect(wire.sentNamed('ForwardBeacon'), hasLength(1));
        expect(_linkRequests(wire).last['phantomId'], _dina);
        expect(_linkRequests(wire).last['note'], 'Есть вечер?');
        expect(_linkRequests(wire), hasLength(3));
        expect(_linkOf(_dina), findsOneWidget);
        expect(_linkOf(_gena), findsNothing);
      });
    },
  );

  testWidgets('375x667 RU: accounts that fail leave everyone picked', (
    tester,
  ) async {
    final wire = _wire()..errors['ForwardBeacon'] = {'message': 'down'};
    await wire.run(tester, () async {
      await _pick(tester, [_anna, _gena]);
      await tester.tap(_footer);
      await tester.pumpAndSettle();
      await tester.tap(_send);
      await tester.pumpAndSettle();
      expect(_linkRequests(wire), isEmpty);
      expect(wire.cubit.state.selectedIds, {_anna, _gena});
    });
  });

  testWidgets(
    '375x667 RU: people from a list shared by others are not offered',
    (
      tester,
    ) async {
      final wire = _wire()..foreignPhantoms['PHmasha000001'] = 'Маша';
      await wire.run(tester, () async {
        expect(
          await forwardListed(tester),
          unorderedEquals([_anna, _boris, _gena, _dina, _sent]),
        );
      });
    },
  );

  testWidgets('375x667 RU: whoever has been sent it cannot be picked again', (
    tester,
  ) async {
    final wire = _wire()
      ..forwardedToPhantom(_sent)
      ..forwardedToPhantom(_gena, state: 'lapsed')
      // Someone else's forward to the same person is not the viewer's.
      ..forwardedToPhantom(_dina, senderId: _anna);
    await wire.run(tester, () async {
      expect(
        wire.cubit.toggleSelection(_sent),
        ForwardSelectionResult.unavailable,
      );
      expect(wire.cubit.state.selectedIds, isEmpty);
      await tester.tap(find.byKey(ForwardRecipientPicker.chainRowKey));
      await tester.pumpAndSettle();
      expect(await forwardListed(tester), [_sent]);
      expect(_in(_sent, find.textContaining('от вас')), findsOneWidget);
      expect(forwardCheckbox(_sent), findsNothing);
      wire.cubit.showChain(show: false);
      await tester.pumpAndSettle();
      await _pick(tester, [_gena, _dina]);
      expect(wire.cubit.state.selectedIds, {_gena, _dina});
    });
  });

  testWidgets('375x667 RU: a tag lists and picks its people without account', (
    tester,
  ) async {
    final wire = _wire()..tags['Соседи'] = [_anna, _gena];
    await wire.run(tester, () async {
      expect(await forwardListed(tester), unorderedEquals([_anna, _gena]));
      expect(wire.cubit.state.selectedIds, {_anna, _gena});
    }, initialTagIds: {'T-Соседи'});
  });

  testWidgets('the list works when the own people cannot be read', (
    tester,
  ) async {
    final wire = _wire()
      ..errors['ConstellationFieldFetch'] = {'message': 'down'};
    await wire.run(tester, () async {
      expect(await forwardListed(tester), [_anna, _boris]);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('the author lets people without an account in as well', (
    tester,
  ) async {
    final wire = _wire()..authoredByViewer = true;
    await wire.run(tester, () async {
      await _pick(tester, [_gena]);
      await tester.tap(find.byKey(ForwardSendForm.preapproveKey));
      await tester.pumpAndSettle();
      await tester.tap(_send);
      await tester.pumpAndSettle();
      expect(wire.sentNamed('ForwardBeacon'), isEmpty);
      expect(_linkRequests(wire).single['preapprove'], isTrue);
      expect(_linkOf(_gena), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, size: kWideForwardSurface);
  });
}
