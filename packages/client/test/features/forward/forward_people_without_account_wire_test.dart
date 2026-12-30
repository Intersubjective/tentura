// People without an account in the recipient list, over the real path: the
// viewer's own list, the pending forwards and one link per person.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_temporary_outline.dart';
import 'package:tentura/features/forward/domain/forward_target_profile.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/forward/ui/message/forward_messages.dart';
import 'package:tentura/features/forward/ui/widget/forward_handover_links_sheet.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_picker.dart';
import 'package:tentura/features/forward/ui/widget/forward_send_form.dart';
import 'package:tentura/ui/dialog/share_code_dialog.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/typography_expectations.dart';
import 'support/forward_screen_wire_harness.dart';
import 'support/forward_transparency_harness.dart';
import 'support/picker_add_person_driver.dart';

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

const _created = ForwardScreenWire.createdPhantomId;
final _ru = lookupL10n(const Locale('ru'));
final _newPersonTitle = _ru.personCreateTitle;
const _enteredName = 'Маша Волкова';
const _fieldName = 'Мария Волкова';
final _picker = find.byType(ForwardRecipientPicker);
final _addPerson = find.text(_ru.personCreateEntry);
final _inviteRow = find.byKey(TestIds.key(TestIds.forwardInviteNewPerson));
final _inviteIcon = find.byKey(ForwardRecipientPicker.inviteIconKey);
final _search = find.widgetWithText(TextField, _ru.forwardOverlaySearchHint);

enum _Eligibility {
  revoked('the ID is absent from the refreshed field'),
  foreignOwner('the returned person belongs to someone else'),
  alreadyForwarded('the viewer already sent a non-lapsed forward'),
  lapsed('the viewer’s previous forward lapsed'),
  otherSender('only another sender forwarded to the person');

  const _Eligibility(this.description);
  final String description;
}

enum _InvalidateRefresh {
  newerLoad('a newer candidate load'),
  accountSwitch('the viewer switches accounts'),
  cubitClose('the cubit closes');

  const _InvalidateRefresh(this.description);
  final String description;
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target.hitTestable());
  await tester.pumpAndSettle();
}

Future<void> _openAddPerson(WidgetTester tester) async {
  await _tap(tester, _addPerson);
  expect(find.text(_newPersonTitle), findsOneWidget);
}

Future<void> _savePerson(WidgetTester tester) async {
  await tester.enterText(
    find.widgetWithText(TextField, _ru.personCreateName),
    _enteredName,
  );
  await tester.pumpAndSettle();
  await _tap(tester, find.text(_ru.personCreateAddToMap));
}

Future<void> _dismissSavedPerson(WidgetTester tester) =>
    _tap(tester, find.text(_ru.personCreateNotNow));

void _expectCreateThenRead(ForwardScreenWire wire) {
  final create = wire.sentNamed('PhantomCreate').single;
  expect(create.variables['name'], _enteredName);
  expect(create.variables['position'], isNull);
  expect(
    wire.sent.skip(wire.sent.indexOf(create) + 1).map((op) => op.operationName),
    contains('ConstellationFieldFetch'),
  );
}

void _expectOnlyCreate(ForwardScreenWire wire) => expect(
  wire.sentMutations.map((op) => op.operationName),
  ['PhantomCreate'],
);

Future<void> _expectTickedPerson(
  WidgetTester tester,
  ForwardScreenWire wire,
  Set<String> selected,
) async {
  final semantics = tester.ensureSemantics();
  try {
    expect(wire.cubit.state.selectedIds, selected);
    expect(
      wire.cubit.state.candidates.where((row) => row.id == _created),
      hasLength(1),
    );
    await revealInForwardList(tester, forwardRow(_created));
    expect(forwardRow(_created), findsOneWidget);
    expect(
      tester.getSemantics(forwardCheckbox(_created)),
      isSemantics(hasCheckedState: true, isChecked: true),
    );
  } finally {
    semantics.dispose();
  }
}

Future<void> _inviteAndKeep(WidgetTester tester, Finder entry) async {
  await _tap(tester, entry);
  expect(
    find.text('Пригласите человека помочь с этим запросом'),
    findsOneWidget,
  );
  expect(find.text(_newPersonTitle), findsNothing);
  await _tap(
    tester,
    find.descendant(
      of: find.byType(ShareCodeDialog),
      matching: find.text('Закрыть'),
    ),
  );
  expect(find.text('Ссылкой не поделились — удалить её?'), findsOneWidget);
  await _tap(tester, find.text('Отмена'));
}

class _HeldField {
  bool started = false;
  final _gate = Completer<void>();

  void release() {
    if (!_gate.isCompleted) _gate.complete();
  }
}

_HeldField _holdNextField(ForwardScreenWire wire) {
  final hold = _HeldField();
  wire.deliverResponse = (request, respond) async {
    if (request.operationName != 'ConstellationFieldFetch' || hold.started) {
      return respond();
    }
    hold.started = true;
    final snapshot = await respond();
    await hold._gate.future;
    return snapshot;
  };
  return hold;
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() ready,
  String event,
) async {
  for (var i = 0; i < 30 && !ready(); i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(ready(), isTrue, reason: 'waiting for $event');
}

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

  for (final (locale, size, scale) in pickerLayouts) {
    final l10n = lookupL10n(locale);
    final label =
        '${locale.languageCode} ${size.width.toInt()}×${size.height.toInt()}';
    for (final action
        in size == const Size(375, 667) && locale.languageCode == 'en'
            ? ['Send', 'invite explicitly']
            : ['invite explicitly']) {
      testWidgets(
        '$label Post forwarding saves a contact without adding a recipient: $action',
        (tester) async {
          final wire = _wire()..servesPost = true;
          await wire.run(
            tester,
            () async {
              Future<void> settle() async {
                await tester.pumpAndSettle();
              }

              expect(wire.cubit.state.beacon?.kind, BeaconKind.post);
              expect(find.text(l10n.forwardPostTitle), findsOneWidget);
              await _pick(tester, [_anna]);
              final route = ModalRoute.of(tester.element(_picker))!;
              final count = find.byWidgetPredicate(
                (widget) =>
                    widget is Text &&
                    [
                      l10n.forwardToCount(1),
                      l10n.forwardNextToCount(1),
                    ].contains(widget.data),
              );
              expect(count, findsOneWidget);
              await openPickerAddPerson(tester, l10n, settle);
              expect(wire.sentMutations, isEmpty);
              expect(tester.takeException(), isNull);
              if (action == 'Send') {
                await closePickerAddPerson(tester, l10n, settle);
                expect(pickerSavedOnlyNotice(l10n), findsNothing);
                expect(wire.sentMutations, isEmpty);
                expect(ModalRoute.of(tester.element(_picker)), same(route));
                expect(route.isCurrent, isTrue);
                expect(wire.cubit.state.selectedIds, {_anna});
                expect(count, findsOneWidget);
                await openPickerAddPerson(tester, l10n, settle);
              }
              await savePickerPerson(tester, l10n, settle);
              expect(ModalRoute.of(tester.element(_picker)), same(route));
              expect(route.isCurrent, isTrue);
              expect(wire.navigator.intents, isEmpty);
              expect(wire.cubit.state.selectedIds, {_anna});
              expect(
                wire.cubit.state.candidates.map((row) => row.id),
                isNot(contains(_created)),
              );
              expect(forwardRow(_created), findsNothing);
              expect(count, findsOneWidget);
              _expectOnlyCreate(wire);
              expect(
                wire.sentNamed('PhantomCreate').single.variables['name'],
                pickerNewPerson,
              );
              expectPickerSavedOnlyMessage(
                tester,
                l10n,
                checkOnScreen: scale == 1.3,
              );
              expect(tester.takeException(), isNull);
              if (action == 'Send') {
                await tapPickerAction(tester, _footer, settle);
                await tapPickerAction(tester, _send, settle);
                final forward = wire.sentNamed('ForwardBeacon').single;
                expect(forward.variables['beaconId'], forwardRequestId);
                expect(forward.variables['recipientIds'], [_anna]);
                expect(wire.sentMutations.map((call) => call.operationName), [
                  'PhantomCreate',
                  'ForwardBeacon',
                ]);
              } else {
                await tapPickerAction(
                  tester,
                  pickerPublicationInvite(l10n),
                  settle,
                );
                expect(find.byType(ShareCodeDialog), findsOneWidget);
                expect(find.text(l10n.personCreateTitle), findsNothing);
                expect(
                  wire
                      .sentNamed('InvitationCreate')
                      .single
                      .variables['beaconId'],
                  forwardRequestId,
                );
              }
              expect(tester.takeException(), isNull);
            },
            locale: locale,
            size: size,
            textScale: scale,
          );
        },
      );
    }
  }

  testWidgets('a Post without forwarding permission has no Add person action', (
    tester,
  ) async {
    final wire = _wire()
      ..servesPost = true
      ..viewerCanForward = false;
    await wire.run(tester, () async {
      expect(find.text(_ru.forwardPostNotAllowed), findsOneWidget);
      expect(_picker, findsNothing);
      expect(pickerAddPerson(_ru), findsNothing);
      expect(wire.sentMutations, isEmpty);
    });
  });

  group('Adding a person while forwarding', () {
    for (final (label, size, scale) in [
      ('phone with enlarged text', const Size(375, 667), 1.3),
      ('desktop with tools beside the list', kWideForwardSurface, 1.0),
      ('short window with the invite in the header', const Size(812, 375), 1.0),
    ]) {
      testWidgets('RU $label: save returns to the picker with one ticked row', (
        tester,
      ) async {
        final wire = _wire();
        wire.afterPhantomCreate = (id, _) => wire.phantoms[id] = _fieldName;
        await wire.run(
          tester,
          () async {
            final route = ModalRoute.of(tester.element(_picker))!;
            if (size == kWideForwardSurface) {
              final tools = tester.getRect(_search);
              final list = tester.getRect(forwardList);
              expect(
                tools.right <= list.left || list.right <= tools.left,
                isTrue,
                reason: 'tools and recipients use separate columns',
              );
              expect(
                tools.top < list.bottom && list.top < tools.bottom,
                isTrue,
                reason: 'tools and recipients share a vertical band',
              );
              expect(_inviteRow, findsOneWidget);
            } else if (size.height < 420) {
              expect(_inviteRow, findsNothing);
              expect(_inviteIcon.hitTestable(), findsOneWidget);
            } else {
              expect(_inviteRow.hitTestable(), findsOneWidget);
            }
            await _openAddPerson(tester);
            expect(wire.sentMutations, isEmpty);
            await _savePerson(tester);
            await _dismissSavedPerson(tester);
            _expectCreateThenRead(wire);
            _expectOnlyCreate(wire);
            await _expectTickedPerson(tester, wire, {_created});
            expect(_in(_created, find.text(_fieldName)), findsOneWidget);
            expect(ModalRoute.of(tester.element(_picker)), same(route));
            expect(route.isCurrent, isTrue);
            expect(wire.navigator.intents, isEmpty);
            expect(tester.takeException(), isNull);
          },
          size: size,
          textScale: scale,
        );
      });
    }

    testWidgets(
      'cancelling the add sheet leaves the picker and its selection',
      (
        tester,
      ) async {
        final wire = _wire();
        await wire.run(tester, () async {
          await _pick(tester, [_anna]);
          final route = ModalRoute.of(tester.element(_picker))!;
          await _openAddPerson(tester);
          final close = find.descendant(
            of: find.byWidgetPredicate(
              (w) => w is TenturaSheetHeader && w.title == _newPersonTitle,
            ),
            matching: find.byType(TenturaDismissButton),
          );
          await _tap(tester, close);
          expect(find.text(_newPersonTitle), findsNothing);
          expect(ModalRoute.of(tester.element(_picker)), same(route));
          expect(route.isCurrent, isTrue);
          expect(wire.cubit.state.selectedIds, {_anna});
          expect(wire.sentMutations, isEmpty);
          expect(wire.navigator.intents, isEmpty);
        });
      },
    );

    testWidgets('the Request invite row and scrolled header icon still mint '
        'Request invitations, separately from Add person', (tester) async {
      final wire = _wire()
        ..people.addAll([
          for (var i = 0; i < 16; i++)
            wireForwardPerson('Uperson$i', 'Человек $i'),
        ]);
      await wire.run(tester, () async {
        await _inviteAndKeep(tester, _inviteRow);
        expect(_inviteIcon, findsNothing);
        await revealInForwardList(tester, forwardRow('Uperson9'));
        expect(_inviteRow.hitTestable(), findsNothing);
        await _inviteAndKeep(tester, _inviteIcon);
        expect(wire.sentMutations.map((op) => op.operationName), [
          'InvitationCreate',
          'InvitationCreate',
        ]);
        expect(
          wire
              .sentNamed('InvitationCreate')
              .map((op) => op.variables['beaconId']),
          everyElement(forwardRequestId),
        );
        // Both existing affordances are invitations; a third, distinct action
        // must open the add sheet without minting anything.
        await rewindForwardList(tester);
        await _openAddPerson(tester);
        expect(wire.sentMutations, hasLength(2));
      });
    });

    testWidgets('Add person follows the host profile', (tester) async {
      final wire = _wire()..viewerCanForward = false;
      await wire.run(tester, () async {
        expect(
          _picker,
          findsNothing,
          reason: 'permission denied on the real page',
        );
        expect(
          find.text(_ru.forwardRequestNotAllowed),
          findsOneWidget,
        );
        expect(_addPerson, findsNothing);
        wire.viewerCanForward = true;
        // Re-enter Forward after the server changes permission. The old
        // denied page's candidate reload is not a permission transition.
        final reopened = ForwardCubit(
          beaconId: forwardRequestId,
          forwardCase: wire.forwardCase,
          effects: wire.effects,
          checkForwardPermission: true,
        );
        addTearDown(reopened.close);
        await pumpForwardTransparencyPage(
          tester,
          cubit: reopened,
          locale: const Locale('ru'),
        );
        expect(_picker, findsOneWidget);
        expect(_search, findsOneWidget);
        expect(pickerAddPerson(_ru), findsOneWidget);
        for (final (label, embedded, profile, id) in [
          (
            'Post-to-Request invite',
            true,
            ForwardTargetProfile.postBudInvite,
            '',
          ),
          ('Request without an ID', false, ForwardTargetProfile.request, ''),
          (
            'new Request recipient step',
            true,
            ForwardTargetProfile.request,
            forwardRequestId,
          ),
          (
            'Post composer',
            true,
            ForwardTargetProfile.post,
            forwardRequestId,
          ),
          ('Post target', false, ForwardTargetProfile.post, forwardRequestId),
        ]) {
          final cubit = ForwardCubit(
            beaconId: id,
            embedded: embedded,
            targetProfile: profile,
            budPostId: profile == ForwardTargetProfile.postBudInvite
                ? 'Bpost'
                : null,
            forwardCase: wire.forwardCase,
            debugSkipInitialLoad: true,
            debugInitialState: reopened.state.copyWith(
              beaconId: id,
              targetProfile: embedded ? profile : null,
              beacon: !embedded && id.isNotEmpty
                  ? reopened.state.beacon!.copyWith(kind: BeaconKind.post)
                  : null,
            ),
            effects: wire.effects,
          );
          addTearDown(cubit.close);
          await pumpForwardTransparencyPage(
            tester,
            cubit: cubit,
            locale: const Locale('ru'),
            picker: Scaffold(
              body: ForwardRecipientPicker(
                beaconId: id,
                embedded: embedded,
                copyProfile: embedded && profile != ForwardTargetProfile.request
                    ? profile
                    : null,
              ),
            ),
          );
          expect(_picker, findsOneWidget, reason: label);
          expect(_search, findsOneWidget, reason: label);
          expect(
            pickerAddPerson(_ru),
            id.isNotEmpty && profile != ForwardTargetProfile.postBudInvite
                ? findsOneWidget
                : findsNothing,
            reason: label,
          );
        }
      });
    });

    testWidgets(
      'a hidden new pick preserves search, tag, notes and preapproval',
      (
        tester,
      ) async {
        final wire = _wire()
          ..authoredByViewer = true
          ..tags['Соседи'] = [_anna, _gena];
        await wire.run(
          tester,
          () async {
            final cubit = wire.cubit;
            expect(cubit.state.selectedIds, {_anna, _gena});
            final filter = cubit.state.tagFilter;
            expect(filter.keys, ['T-Соседи']);
            await tester.enterText(_search, 'Анна');
            await tester.pumpAndSettle();
            expect(await forwardListed(tester), [_anna]);
            await tester.enterText(
              find.byKey(ForwardSendForm.sharedNoteKey),
              'Для всех',
            );
            await _note(tester, _anna, 'Анна, посмотри');
            await _tap(tester, find.byKey(ForwardSendForm.preapproveKey));
            expect(cubit.state.preapprove, isTrue);

            await _openAddPerson(tester);
            await _savePerson(tester);
            await _dismissSavedPerson(tester);

            expect(cubit.state.selectedIds, {_anna, _gena, _created});
            expect(cubit.state.tagFilter, filter);
            expect(tester.widget<TextField>(_search).controller!.text, 'Анна');
            expect(await forwardListed(tester), [_anna]);
            expect(find.text('Переслать 3 людям'), findsOneWidget);
            expect(cubit.state.note, 'Для всех');
            expect(cubit.state.perRecipientNotes, {_anna: 'Анна, посмотри'});
            expect(cubit.state.preapprove, isTrue);
            expect(find.text('Для всех'), findsOneWidget);
            expect(find.text('Анна, посмотри'), findsOneWidget);
            await tester.enterText(_search, '');
            await tester.pumpAndSettle();
            expect(
              await forwardListed(tester),
              unorderedEquals([_anna, _gena]),
            );
            _expectOnlyCreate(wire);
          },
          size: kWideForwardSurface,
          initialTagIds: {'T-Соседи'},
        );
      },
    );

    for (final outcome in _Eligibility.values) {
      testWidgets(
        'creation respects refreshed eligibility: ${outcome.description}',
        (
          tester,
        ) async {
          final wire = _wire();
          wire.afterPhantomCreate = (id, name) {
            switch (outcome) {
              case _Eligibility.revoked:
                wire.phantoms.remove(id);
              case _Eligibility.foreignOwner:
                wire.phantoms.remove(id);
                wire.foreignPhantoms[id] = name;
              case _Eligibility.alreadyForwarded:
                wire.phantoms[id] = _fieldName;
                wire.forwardedToPhantom(id);
              case _Eligibility.lapsed:
                wire.forwardedToPhantom(id, state: 'lapsed');
              case _Eligibility.otherSender:
                wire.forwardedToPhantom(id, senderId: _boris);
            }
          };
          await wire.run(tester, () async {
            await _pick(tester, [_anna, _gena]);
            await _openAddPerson(tester);
            await _savePerson(tester);
            await _dismissSavedPerson(tester);
            _expectCreateThenRead(wire);
            if (outcome == _Eligibility.lapsed ||
                outcome == _Eligibility.otherSender) {
              await _expectTickedPerson(tester, wire, {_anna, _gena, _created});
            } else {
              expect(wire.cubit.state.selectedIds, {_anna, _gena});
              final listed = await forwardListed(tester);
              if (outcome == _Eligibility.alreadyForwarded) {
                // The real row can still be shown as already sent, but not
                // as a selectable row synthesized from the create response.
                if (listed.contains(_created)) {
                  await revealInForwardList(tester, forwardRow(_created));
                  expect(_in(_created, find.text(_fieldName)), findsOneWidget);
                  expect(
                    _in(_created, find.textContaining('от вас')),
                    findsOneWidget,
                  );
                  expect(forwardCheckbox(_created), findsNothing);
                }
                expect(
                  wire.cubit.toggleSelection(_created),
                  ForwardSelectionResult.unavailable,
                );
                expect(wire.cubit.state.selectedIds, {_anna, _gena});
              } else {
                expect(listed, isNot(contains(_created)));
                expect(
                  wire.cubit.state.candidates.map((c) => c.id),
                  isNot(contains(_created)),
                );
              }
            }
            _expectOnlyCreate(wire);
          });
        },
      );
    }

    testWidgets('a failed refresh reports an error and retry selects the '
        'same created person without creating again', (tester) async {
      final wire = _wire();
      wire.afterPhantomCreate = (_, _) {
        wire.errors['ConstellationFieldFetch'] = {'message': 'field down'};
      };
      await wire.run(tester, () async {
        await _pick(tester, [_anna, _gena]);
        wire.cubit
          ..setNote('Для всех')
          ..setRecipientNote(_anna, 'Лично');
        final before = await forwardListed(tester);
        await _openAddPerson(tester);
        final beforeSaveEffects = wire.effects.emitted.length;
        await _savePerson(tester);
        expect(
          wire.effects.emitted
                  .skip(beforeSaveEffects)
                  .whereType<ShowError>()
                  .isNotEmpty ||
              find
                  .widgetWithText(SnackBar, _ru.errorGenericAction)
                  .evaluate()
                  .isNotEmpty,
          isTrue,
          reason: 'a failed refresh must be shown to the viewer',
        );
        await _dismissSavedPerson(tester);
        _expectCreateThenRead(wire);
        expect(await forwardListed(tester), before);
        expect(wire.cubit.state.selectedIds, {_anna, _gena});
        expect(wire.cubit.state.note, 'Для всех');
        expect(wire.cubit.state.perRecipientNotes, {_anna: 'Лично'});
        wire.errors.remove('ConstellationFieldFetch');
        await wire.cubit.refreshAndSelectPlaceholder(_created);
        await tester.pumpAndSettle();
        await _expectTickedPerson(tester, wire, {_anna, _gena, _created});
        _expectOnlyCreate(wire);
      });
    });

    testWidgets(
      'repeated refresh and select never unticks an already selected person',
      (
        tester,
      ) async {
        final wire = _wire();
        await wire.run(tester, () async {
          await _pick(tester, [_anna]);
          await _openAddPerson(tester);
          await _savePerson(tester);
          await _dismissSavedPerson(tester);
          await _expectTickedPerson(tester, wire, {_anna, _created});
          final selections = <Set<String>>[];
          final sub = wire.cubit.stream.listen(
            (state) => selections.add(state.selectedIds),
          );
          addTearDown(sub.cancel);
          await wire.cubit.refreshAndSelectPlaceholder(_created);
          await tester.pumpAndSettle();
          await _expectTickedPerson(tester, wire, {_anna, _created});
          await Future.wait([
            wire.cubit.refreshAndSelectPlaceholder(_created),
            wire.cubit.refreshAndSelectPlaceholder(_created),
          ]);
          await tester.pumpAndSettle();
          await _expectTickedPerson(tester, wire, {_anna, _created});
          expect(selections, everyElement(containsAll([_anna, _created])));
          _expectOnlyCreate(wire);
        });
      },
    );

    testWidgets(
      'an older candidate load cannot remove the newly selected person',
      (
        tester,
      ) async {
        final wire = _wire();
        await wire.run(tester, () async {
          await _pick(tester, [_anna]);
          await _openAddPerson(tester);
          final older = _holdNextField(wire);
          try {
            final load = wire.cubit.reloadCandidates();
            await _pumpUntil(tester, () => older.started, 'older field read');
            await _savePerson(tester);
            await _dismissSavedPerson(tester);
            await _expectTickedPerson(tester, wire, {_anna, _created});
            older.release();
            await load;
            await tester.pumpAndSettle();
            await _expectTickedPerson(tester, wire, {_anna, _created});
          } finally {
            older.release();
          }
        });
      },
    );

    for (final invalidate in _InvalidateRefresh.values) {
      testWidgets(
        'a delayed create refresh does not commit after ${invalidate.description}',
        (tester) async {
          final wire = _wire();
          await wire.run(tester, () async {
            await _pick(tester, [_anna]);
            await _openAddPerson(tester);
            // Establish that saving selects on an uncontested read
            // using the real sheet before replaying it with an invalidation.
            await _savePerson(tester);
            await _dismissSavedPerson(tester);
            await _expectTickedPerson(tester, wire, {_anna, _created});
            await _pick(tester, [
              _created,
            ]); // Deselect it so a late commit is observable.
            wire.phantoms[_created] = 'Устаревшее имя';
            final held = _holdNextField(wire);
            try {
              final refresh = wire.cubit.refreshAndSelectPlaceholder(_created);
              await _pumpUntil(
                tester,
                () => held.started,
                'create refresh field read',
              );
              switch (invalidate) {
                case _InvalidateRefresh.newerLoad:
                  wire.phantoms[_created] = 'Актуальное имя';
                  await wire.cubit.reloadCandidates();
                  await tester.pumpAndSettle();
                  expect(
                    wire.cubit.state.candidates
                        .singleWhere((c) => c.id == _created)
                        .displayName,
                    'Актуальное имя',
                  );
                case _InvalidateRefresh.accountSwitch:
                  wire.accountId = _boris;
                case _InvalidateRefresh.cubitClose:
                  // Leave the page before closing its cubit, as the route
                  // owner does on disposal.
                  await tester.pumpWidget(const SizedBox.shrink());
                  await tester.runAsync(
                    () =>
                        wire.cubit.close().timeout(const Duration(seconds: 2)),
                  );
                  expect(wire.cubit.isClosed, isTrue);
              }
              final before = wire.cubit.state;
              held.release();
              await refresh;
              await tester.pumpAndSettle();
              expect(wire.cubit.state.candidates, before.candidates);
              expect(wire.cubit.state.selectedIds, {_anna});
              expect(tester.takeException(), isNull);
            } finally {
              held.release();
            }
          });
        },
      );
    }

    testWidgets(
      'an eligible contact in the English Request picker is ticked without a save-only notice',
      (tester) async {
        final wire = _wire();
        final en = lookupL10n(const Locale('en'));
        await wire.run(tester, () async {
          Future<void> settle() async {
            await tester.pumpAndSettle();
          }

          await _pick(tester, [_anna]);
          await openPickerAddPerson(tester, en, settle);
          await savePickerPerson(tester, en, settle);
          _expectOnlyCreate(wire);
          await _expectTickedPerson(tester, wire, {_anna, _created});
          expect(pickerSavedOnlyNotice(en), findsNothing);
        }, locale: const Locale('en'));
      },
    );

    testWidgets('only explicit Send forwards to the account and hands over '
        'the created person’s link with their note', (tester) async {
      final wire = _wire();
      await wire.run(tester, () async {
        await _pick(tester, [_anna]);
        await _openAddPerson(tester);
        await _savePerson(tester);
        await _dismissSavedPerson(tester);
        await _expectTickedPerson(tester, wire, {_anna, _created});
        expect(pickerSavedOnlyNotice(_ru), findsNothing);
        await _tap(tester, _footer);
        await _note(tester, _created, 'Посмотри, пожалуйста');
        _expectOnlyCreate(wire);
        await _tap(tester, _send);
        expect(
          wire.sentNamed('ForwardBeacon').single.variables['recipientIds'],
          [_anna],
        );
        expect(_linkRequests(wire).single, containsPair('phantomId', _created));
        expect(
          _linkRequests(wire).single,
          containsPair('note', 'Посмотри, пожалуйста'),
        );
        expect(
          _linkRequests(wire).single,
          containsPair('beaconId', forwardRequestId),
        );
        expect(
          wire.sentMutations.map((op) => op.operationName),
          unorderedEquals([
            'PhantomCreate',
            'ForwardBeacon',
            'ForwardRequestToPlaceholder',
          ]),
        );
        expect(find.text(_ru.forwardHandOverTitle(1)), findsOneWidget);
        final link = find.descendant(
          of: _linkOf(_created),
          matching: find.text(_enteredName),
        );
        await _tap(tester, link);
        expect(
          tester.widget<ShareCodeDialog>(find.byType(ShareCodeDialog)).link,
          endsWith(forwardPhantomLink(_created)),
        );
      });
    });
  });
}
