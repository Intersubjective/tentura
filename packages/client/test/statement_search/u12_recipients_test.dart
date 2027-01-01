import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:logging/logging.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_view/ui/widget/unified_forward_row.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/use_case/person_forward_case.dart';
import 'package:tentura/features/forward/ui/bloc/person_forward_cubit.dart';
import 'package:tentura/features/forward/ui/message/forward_messages.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_picker.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_row.dart';
import 'package:tentura/features/forward/ui/widget/forward_send_form.dart';
import 'package:tentura/features/forward/ui/widget/forward_tag_picker.dart';
import 'package:tentura/features/inbox/ui/bloc/inbox_cubit.dart';
import 'package:tentura/features/inbox/ui/screen/inbox_rejected_screen.dart';
import 'package:tentura/features/inbox/ui/screen/inbox_watching_screen.dart';
import 'package:tentura/features/inbox/ui/widget/attention_mini_card.dart';
import 'package:tentura/features/inbox/ui/widget/inbox_watchlist_row.dart';
import 'package:tentura/features/inbox/ui/widget/request_attention_card.dart';
import 'package:tentura/features/inbox/ui/widget/request_attention_card_mapper.dart';
import 'package:tentura/features/profile/data/repository/profile_repository.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/ui/test_ids.dart';

import '../features/auth/auth_test_helpers.dart';
import '../features/beacon_view/placeholder_forwards_visibility_test.dart'
    show openForwardHistory;
import '../features/contacts/contacts_case_test.dart'
    show FakeContactsRepository, StreamingAuthLocal;
import '../features/forward/support/forward_screen_wire_harness.dart';
import '../features/forward/support/forward_transparency_harness.dart';
import '../features/forward/support/forward_transparency_wire_fixture.dart';
import '../features/forward/support/person_forward_dialog_host.dart';
import '../features/inbox/forward_removal_wire_support.dart';
import '../support/fake_app_navigator.dart';
import '../support/field_search_wire.dart';
import '../support/keyboard_focus.dart';
import '../support/mock_stack_router_scope.dart';
import '../support/phone_surface.dart';
import '../support/profile_screen_harness.dart' show LoadedOwnProfile;
import '../support/remote_wire_harness.dart';
import '../support/test_realtime_sync.dart';
import '../support/typography_expectations.dart';
import '../support/users_fetch_by_ids_wire.dart';
import '../ui/effect/fake_ui_effect_port.dart';

import 'u11_suggestions_test.dart' show exercisePostPickers;

const _alex = 'Ualex00000001';
const _dina = 'Udina00000001';
const _both = {_alex, _dina};
const _author = Profile(id: 'Uquote0000001', displayName: 'Nina Reed');
const _quote = 'Alex repairs vintage touring bikes after work.';
const _forDina = 'Meet at the bridge';
const _forAlex = 'Bring a wrench';
const _en = Locale('en');
const _ru = Locale('ru');
final _history = {
  _en:
      'People who can see you and this Request will see by name that you forwarded it.',
  _ru:
      'Те, кому видны ваш профиль и этот запрос, увидят, что его переслали именно вы.',
};
final _footer = find.byKey(TestIds.key(TestIds.forwardSubmit));
final _send = find.byKey(TestIds.key(TestIds.forwardSendFormSubmit));
final _form = find.byType(ForwardSendForm);
final _card = find.byWidgetPredicate((w) => w is BottomSheet || w is Dialog);
Finder _in(Finder parent, Finder target) =>
    find.descendant(of: parent, matching: target);
Finder _text(String text) => find.textContaining(text, findRichText: true);
Finder _row(String id) => find.byKey(ForwardSendForm.recipientKey(id));
Finder _editor(String id) => _in(_row(id), find.byType(TextField));
Finder _remove(String id) => find.byKey(ForwardSendForm.removeKey(id));

class _Recipients extends ForwardScreenWire {
  _Recipients({String alex = 'Alex', String dina = 'Dina'})
    : super(
        people: [
          wireForwardPerson(_alex, alex, score: 90),
          wireForwardPerson(_dina, dina),
          wireForwardPerson('Uboris0000001', 'Boris', score: 5),
        ],
      );

  bool evidence = false;

  // Delay reads begun by Forward, never the mutation itself: a mutation
  // recorded by the wire is already too late to cancel.
  Future<void>? confirmationGate;

  @override
  Future<Map<String, dynamic>> respond(WireSent request) async {
    if (request.operationName != 'ForwardBeacon' && confirmationGate != null) {
      await confirmationGate;
    }
    switch (request.operationName) {
      case 'ForwardSuggestions':
        final query = request.variables['query'] as String? ?? '';
        return {
          '__typename': 'query_root',
          'forwardSuggestions': {
            '__typename': 'v2_ForwardSuggestions',
            'availability': 'ready',
            'query': query.isEmpty ? 'Bring a ladder' : query,
            'people': [
              if (evidence && query.isEmpty)
                searchPerson(
                  const Profile(id: _alex, displayName: 'Alex'),
                  quote: searchQuote(_author, _quote),
                ),
            ],
          },
        };
      case 'UsersFetchByIds':
        return {
          '__typename': 'query_root',
          'user': [
            for (final id in (request.variables['ids'] as List).cast<String>())
              {
                ...wireUserRow(id),
                'display_name': id == _author.id
                    ? _author.displayName
                    : people.firstWhere((p) => p['id'] == id)['displayName'],
              },
          ],
        };
      case 'ForwardCandidateContextFetch':
        return {
          '__typename': 'query_root',
          'forwardCandidateContext': {
            '__typename': 'ForwardCandidateContext',
            'status': 'longPath',
            'candidate_joined_at': '2020-03-04T00:00:00.000Z',
            'nodes': <Object>[],
          },
        };
      default:
        return super.respond(request);
    }
  }

  void refresh([RealtimeEntityKind kind = RealtimeEntityKind.forward]) =>
      realtime.emitChange(
        RealtimeEntityChange(
          kind: kind,
          aggregateId: kind == RealtimeEntityKind.forward
              ? forwardRequestId
              : forwardViewer.id,
          actorUserId: forwardViewer.id,
          operation: RealtimeOperation.update,
          source: RealtimeChangeSource.serverInvalidation,
        ),
      );

  Future<void> open(
    WidgetTester t,
    Future<void> Function() body, {
    Size size = kPhoneSurface,
    Locale locale = _en,
  }) => run(
    t,
    () async {
      await _settle(t);
      expect(
        MediaQuery.sizeOf(t.element(find.byType(ForwardRecipientPicker))),
        size,
      );
      await body();
    },
    size: size,
    locale: locale,
    withCandidateDetails: true,
  );

  void unsent(Set<String> ids) {
    expect(cubit.state.selectedIds, ids);
    expect(sentNamed('ForwardBeacon'), isEmpty);
  }
}

Future<void> _settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(seconds: 1));
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, Finder target) async {
  expect(target, findsOneWidget);
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  expect(target.hitTestable(), findsOneWidget);
  final view = t.view;
  if (view.viewInsets.bottom > 0) {
    final keyboardTop =
        (view.physicalSize.height - view.viewInsets.bottom) /
        view.devicePixelRatio;
    expect(
      t.getCenter(target).dy,
      lessThan(keyboardTop),
      reason: 'The keyboard must not cover $target',
    );
  }
  await t.tap(target);
  await t.pumpAndSettle();
}

Future<void> _pick(WidgetTester t, Iterable<String> ids) async {
  for (final id in ids) {
    await revealInForwardList(t, forwardCheckbox(id));
    await _tap(t, forwardCheckbox(id));
  }
}

void _review(Set<String> ids) {
  expect(_form, findsOneWidget);
  expect(
    _in(
      _form,
      find.text(
        ids.length == 1 ? 'Forward to 1 person' : 'Forward to 2 people',
      ),
    ),
    findsOneWidget,
  );
  expect(
    _in(_send, find.text(L10nEn().forwardToCount(ids.length))),
    findsOneWidget,
  );
  for (final entry in {_alex: 'Alex', _dina: 'Dina'}.entries) {
    if (ids.contains(entry.key)) {
      expect(_in(_row(entry.key), find.text(entry.value)), findsOneWidget);
    } else {
      expect(_row(entry.key), findsNothing);
    }
  }
  expect(_in(_form, find.text('Boris')), findsNothing);
}

void _disclosure(Finder surface, Locale locale) {
  expect(
    _in(surface, find.text(_history[locale]!, findRichText: true)),
    findsOneWidget,
  );
  for (final link in ['Who can see this', 'Кто это видит']) {
    expect(_in(surface, _text(link)), findsNothing);
  }
  for (final type in [
    ChoiceChip,
    FilterChip,
    ActionChip,
  ]) {
    expect(_in(surface, find.byType(type)), findsNothing);
  }
}

Future<void> _edit(WidgetTester t, String id, String text) async {
  await _tap(t, find.byKey(ForwardSendForm.noteButtonKey(id)));
  await t.enterText(_editor(id), text);
  await t.pumpAndSettle();
}

Future<void> _finish(
  WidgetTester t,
  String id, {
  bool cancel = false,
  Locale locale = _en,
}) async {
  final l10n = lookupL10n(locale);
  final save = _in(_form, find.text(l10n.buttonSave));
  final discard = _in(_form, find.text(l10n.buttonCancel));
  expect(
    save,
    findsOneWidget,
    reason: 'The open personal note must offer Save',
  );
  expect(
    discard,
    findsOneWidget,
    reason: 'The open personal note must offer Cancel',
  );
  await _tap(t, cancel ? discard : save);
  expect(_form, findsOneWidget);
  expect(_editor(id), findsNothing);
}

void _exactSend(
  Iterable<WireSent> requests,
  String requestId,
  String id,
  String note, {
  bool personal = true,
}) {
  final vars = Map.of(requests.single.variables)
    ..removeWhere((_, v) => v == null);
  if (vars['perRecipientNotes'] case final String json) {
    vars['perRecipientNotes'] = jsonDecode(json);
  }
  final addressed = {
    'beaconId': requestId,
    'recipientIds': [id],
  };
  final individual = {
    ...addressed,
    'perRecipientNotes': {id: note},
  };
  // The multi-recipient review has to keep the surviving personal note
  // scoped. The profile flow has exactly one fixed recipient from the start.
  if (personal) {
    expect(vars, individual);
  } else {
    expect(
      vars,
      anyOf(equals(individual), equals({...addressed, 'note': note})),
    );
  }
}

Future<void> _inspect(WidgetTester t, {String id = _alex}) async {
  final avatar = find.byKey(TestIds.key(TestIds.forwardRecipientDetails(id)));
  await revealInForwardList(t, avatar);
  await _tap(t, avatar);
  expect(_card, findsOneWidget);
  expect(_in(_card, find.text(id == _alex ? 'Alex' : 'Dina')), findsWidgets);
}

Future<void> _closeCard(WidgetTester t) async {
  Navigator.of(t.element(_card)).pop();
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
    'Tag-free forwarding sends the personal note and confirms delivery',
    (t) async {
      final documents = <String>[];
      final w = _Recipients()
        ..onOperation = (request, document) {
          if (request.operationName == 'ForwardBeacon') documents.add(document);
        };
      await w.open(t, () async {
        await _pick(t, {_dina});
        await _tap(t, _footer);
        await _edit(t, _dina, _forDina);
        await _finish(t, _dina, locale: _ru);
        await _tap(t, _send);
        final sent = w.sentNamed('ForwardBeacon');
        _exactSend(sent, forwardRequestId, _dina, _forDina);
        expect(
          w.effects.emitted.whereType<ShowMessage>().single.message.toRu,
          contains('Запрос переслан'),
        );
        const retired = {
          'recipientBandProvenance',
          'recipientReasons',
          'reasons',
        };
        expect(sent.single.variables.keys.where(retired.contains), isEmpty);
        // Even if Ferry omits a null variable the field argument still goes
        // over HTTP, and V2 validates the document before reading the value.
        expect(documents.single, contains('beaconForward'));
        expect(
          documents.single,
          isNot(matches(RegExp('\\b(?:${retired.join('|')})\\b'))),
        );
      }, locale: _ru);
    },
  );

  for (final locale in [_en, _ru]) {
    for (final person in [false, true]) {
      testWidgets(
        'Without retired capabilities, ${person ? "person" : "Request"} forwarding names the sender on a compact phone ($locale)',
        (t) async {
          void check() {
            final copy = _in(
              person ? personForwardDialog : _form,
              _text(_history[locale]!),
            );
            expect(copy, findsOneWidget);
            final context = t.element(copy);
            expect(MediaQuery.sizeOf(context), kPhoneSurface);
            expect(t.takeException(), isNull);
            expect(
              Theme.of(context).extensions.keys.map((key) => key.toString()),
              isNot(contains('TenturaCapabilityColors')),
            );
          }

          if (person) {
            t.view
              ..devicePixelRatio = 1
              ..physicalSize = kPhoneSurface;
            addTearDown(t.view.reset);
            await _profile(t, 'cancel', locale, onDisclosure: check);
          } else {
            await _Recipients().open(t, () async {
              await _pick(t, [_alex]);
              await _tap(t, _footer);
              check();
            }, locale: locale);
          }
        },
      );
    }
  }
  testWidgets(
    'Tab reaches the second personal note after opening review with Enter',
    (t) async {
      await usePhoneSurface(t);
      await _Recipients().open(t, () async {
        await _pick(t, [_alex, _dina]);

        Future<void> activate(Finder target) async {
          for (var i = 0; i < 30 && !ownsPrimaryFocus(target); i++) {
            await t.sendKeyEvent(LogicalKeyboardKey.tab);
            await t.pumpAndSettle();
          }
          expect(
            ownsPrimaryFocus(target),
            isTrue,
            reason: 'Tab must reach $target',
          );
          await t.sendKeyEvent(LogicalKeyboardKey.enter);
          await t.pumpAndSettle();
        }

        await activate(_footer);
        final note = find.byKey(ForwardSendForm.noteButtonKey(_dina));
        expect(
          FocusScope.of(t.element(note)).hasFocus,
          isTrue,
          reason: 'The modal must retain keyboard focus before the next Tab',
        );
        await activate(note);
        expect(_editor(_dina), findsOneWidget);
        expect(_editor(_alex), findsNothing);
        expect(t.takeException(), isNull);
      }, locale: _ru);
    },
  );
  setUpAll(loadBundledBodyFont);
  for (final wide in [false, true]) {
    for (final tag in [false, true]) {
      testWidgets(
        '${wide ? "Panel" : "Sheet"}: ${tag ? "a tag" : "name search"} narrows the list, not the people reviewed and sent notes',
        (t) async {
          final w = _Recipients()
            ..evidence = true
            ..tags['Crew'] = [_dina];
          await w.open(t, () async {
            w.unsent(<String>{});
            await _pick(t, [_alex]);
            if (tag) {
              if (!wide) await _tap(t, find.byKey(ForwardTagsButton.buttonKey));
              await _tap(
                t,
                find.byKey(const ValueKey('forward-tag-chip-T-Crew')),
              );
              if (!wide) await _tap(t, find.byKey(ForwardTagsDialogKeys.done));
            } else {
              await t.enterText(find.byType(TenturaSearchField), 'Dina');
              await _settle(t);
            }
            expect(await forwardListed(t), [_dina]);
            w.unsent({_alex});
            if (wide) {
              _review({_alex});
              expect(_remove(_alex).hitTestable(), findsOneWidget);
            } else {
              expect(
                _in(_footer, find.text('Next · 1 recipient')),
                findsOneWidget,
              );
            }
            await _pick(t, [_dina]);
            w.unsent(_both);
            if (!wide) {
              expect(
                _in(_footer, find.text('Next · 2 recipients')),
                findsOneWidget,
              );
            }
            if (tag) {
              await _tap(t, find.byKey(ForwardRecipientPicker.closeFilterKey));
              expect(await forwardListed(t), containsAll(_both));
              w.unsent(_both);
            }
            if (!wide) await _tap(t, _footer);
            _review(_both);
            if (wide) {
              expect(
                _in(find.byKey(ForwardRecipientPicker.sidePaneKey), _form),
                findsOneWidget,
              );
              expect(find.byType(BottomSheet), findsNothing);
            } else {
              expect(_in(find.byType(BottomSheet), _form), findsOneWidget);
            }
            _disclosure(_form, _en);
            if (!wide) await _tap(t, find.byType(TenturaDismissButton));
            if (!tag) {
              await t.enterText(find.byType(TenturaSearchField), '');
              await _settle(t);
            }
            w.unsent(_both);
            await _inspect(t);
            expect(_in(_card, _text(_quote)), findsOneWidget);
            expect(_in(_card, _text(_author.displayName)), findsOneWidget);
            w.unsent(_both);
            await _closeCard(t);
            if (!tag) {
              await t.enterText(find.byType(TenturaSearchField), 'Dina');
              await _settle(t);
            }
            if (!wide) await _tap(t, _footer);
            _review(_both);
            await _edit(t, _alex, _forAlex);
            await _finish(t, _alex);
            expect(_in(_row(_alex), find.text(_forAlex)), findsOneWidget);
            w.unsent(_both);
            await _edit(t, _dina, _forDina);
            await _finish(t, _dina);
            expect(_in(_row(_dina), find.text(_forDina)), findsOneWidget);
            w.unsent(_both);
            await _edit(t, _dina, 'Discard this');
            expect(
              _in(_editor(_dina), find.text('Discard this')),
              findsOneWidget,
            );
            await _finish(t, _dina, cancel: true);
            expect(_in(_row(_dina), find.text(_forDina)), findsOneWidget);
            expect(_in(_row(_alex), find.text(_forAlex)), findsOneWidget);
            w.unsent(_both);
            // Reopen without entering anything: the row preview alone cannot
            // tell us whether the editor retained the discarded draft.
            await _tap(t, find.byKey(ForwardSendForm.noteButtonKey(_dina)));
            final input = _in(_editor(_dina), find.byType(EditableText));
            expect(t.widget<EditableText>(input).controller.text, _forDina);
            await _finish(t, _dina, cancel: true);
            w.unsent(_both);
            if (!wide) await _tap(t, find.byType(TenturaDismissButton));
            w.unsent(_both);
            if (!wide) await _tap(t, _footer);
            _review(_both);
            await _tap(t, find.byTooltip('Remove Alex'));
            _review({_dina});
            expect(_in(_row(_dina), find.text(_forDina)), findsOneWidget);
            w.unsent({_dina});
            if (!wide) await _tap(t, find.byType(TenturaDismissButton));
            if (!tag) {
              await t.enterText(find.byType(TenturaSearchField), '');
              await _settle(t);
            }
            final checkbox = forwardCheckbox(_alex);
            await revealInForwardList(t, checkbox);
            expect(t.widget<ForwardRowCheckbox>(checkbox).value, isFalse);
            w.unsent({_dina});
            if (!wide) await _tap(t, _footer);
            await _tap(t, _send);
            _exactSend(
              w.sentNamed('ForwardBeacon'),
              forwardRequestId,
              _dina,
              _forDina,
            );
          }, size: wide ? kWideForwardSurface : kPhoneSurface);
        },
      );
    }
  }

  testWidgets(
    'Chain captions follow each person into review; cancelling a first note leaves the other person’s saved note',
    (t) async {
      final w = _Recipients()
        ..involvement['forwardedToIds'] = [_alex, _dina]
        ..edges.addAll([
          wireForwardEdge('Umark00000001', 'Mark', _alex),
          wireForwardEdge('Uhidden000001', null, _dina),
        ]);
      await w.open(t, () async {
        const named = 'In the chain · from Mark';
        const plain = 'In the chain';
        void caption(Finder parent, String text) => expect(
          _in(parent, find.text(text, findRichText: true)),
          findsOneWidget,
        );
        caption(forwardRow(_alex), named);
        caption(forwardRow(_dina), plain);
        await _pick(t, _both);
        await _inspect(t);
        caption(_card, named);
        await _closeCard(t);
        w.unsent(_both);
        await _inspect(t, id: _dina);
        caption(_card, plain);
        await _closeCard(t);
        w.unsent(_both);
        await _tap(t, _footer);
        caption(_row(_alex), named);
        caption(_row(_dina), plain);
        await _edit(t, _dina, _forDina);
        await _finish(t, _dina);
        w.unsent(_both);
        await _edit(t, _alex, _forAlex);
        await _finish(t, _alex, cancel: true);
        w.unsent(_both);
        expect(_text(_forAlex), findsNothing);
        expect(_in(_row(_dina), find.text(_forDina)), findsOneWidget);
        await _tap(t, find.byType(TenturaDismissButton));
        w.unsent(_both);
        await _tap(t, _footer);
        expect(_in(_row(_dina), find.text(_forDina)), findsOneWidget);
        await _tap(t, find.byKey(ForwardSendForm.noteButtonKey(_alex)));
        expect(t.widget<TextField>(_editor(_alex)).controller!.text, isEmpty);
        w.unsent(_both);
      });
    },
  );

  for (final locale in [_en, _ru]) {
    testWidgets(
      '$locale: two long names and an onscreen keyboard leave the review actions reachable',
      (t) async {
        final w = _Recipients(
          alex: 'Alex Konstantinopoulos-Johansson',
          dina: 'Дина Константинопольская-Преображенская',
        );
        await w.open(t, () async {
          await _pick(t, _both);
          await _tap(t, _footer);
          _disclosure(_form, locale);
          await _edit(t, _dina, _forDina);
          addTearDown(t.view.resetViewInsets);
          t.view.viewInsets = FakeViewPadding(
            bottom: 260 * t.view.devicePixelRatio,
          );
          await t.pumpAndSettle();
          expect(
            MediaQuery.viewInsetsOf(
              t.element(find.byType(Navigator).first),
            ).bottom,
            260,
          );
          expect(t.takeException(), isNull);
          await _finish(t, _dina, locale: locale);
          expect(_in(_row(_dina), find.text(_forDina)), findsOneWidget);
          w.unsent(_both);
          await _edit(t, _dina, 'mistake');
          await _finish(t, _dina, locale: locale, cancel: true);
          expect(_in(_row(_dina), find.text(_forDina)), findsOneWidget);
          await _edit(t, _alex, 'not sent');
          await _tap(t, _remove(_alex));
          w.unsent({_dina});
          expect(t.takeException(), isNull);
          await _tap(t, _send);
          _exactSend(
            w.sentNamed('ForwardBeacon'),
            forwardRequestId,
            _dina,
            _forDina,
          );
          expect(t.takeException(), isNull);
        }, locale: locale);
      },
    );
  }
  testWidgets(
    'Only the remaining recipient and note are sent after inspecting a match, closing drafts and filtering',
    (t) async {
      final w = _Recipients()..evidence = true;
      await w.open(t, () async {
        await _pick(t, _both);
        await _inspect(t);
        expect(_in(_card, _text(_quote)), findsOneWidget);
        expect(_in(_card, _text(_author.displayName)), findsOneWidget);
        w.unsent(_both);
        await _closeCard(t);
        await t.enterText(find.byType(TenturaSearchField), 'Dina');
        await _settle(t);
        expect(await forwardListed(t), [_dina]);
        await _tap(t, _footer);
        _review(_both);
        await _edit(t, _alex, _forAlex);
        final actions = _actions();
        await _tap(t, find.byType(TenturaDismissButton));
        w.unsent(_both);
        await _tap(t, _footer);
        expect(_in(_row(_alex), find.text(_forAlex)), findsOneWidget);
        await _edit(t, _dina, _forDina);
        await _tap(t, find.byType(TenturaDismissButton));
        await _tap(t, _footer);
        await _tap(t, find.byTooltip('Remove Alex'));
        _review({_dina});
        expect(_in(_row(_dina), find.text(_forDina)), findsOneWidget);
        w.unsent({_dina});
        await _tap(t, _send);
        _exactSend(
          w.sentNamed('ForwardBeacon'),
          forwardRequestId,
          _dina,
          _forDina,
        );
        expect(
          actions,
          ['Save', 'Cancel'],
          reason:
              'The editor must also offer an explicit choice before leaving',
        );
      });
    },
  );
  _eligibility();
  _evidence();
  _fixedRecipient();
  _activity();
  _people();
}

// Capture the editor's actions before dismissing with a live draft. Check
// them after the refresh/result, so a missing button can't mask a stale send.
List<String> _actions() => [
  for (final action in ['Save', 'Cancel'])
    if (_in(_form, find.text(action)).evaluate().isNotEmpty) action,
];

void _eligibility() {
  for (final scenario in [
    'only recipient',
    'one of two',
    'during confirmation',
  ]) {
    testWidgets(
      'A changed audience ($scenario) invalidates the old review without sending its note',
      (t) async {
        final w = _Recipients();
        final only = scenario == 'only recipient';
        final held = scenario == 'during confirmation';
        await w.open(t, () async {
          final ids = only ? {_alex} : _both;
          await _pick(t, ids);
          await _tap(t, _footer);
          _review(ids);
          await _edit(t, _alex, _forAlex);
          final actions = _actions();
          if (!only) {
            await _tap(t, find.byType(TenturaDismissButton));
            await _tap(t, _footer);
            await _edit(t, _dina, _forDina);
          }
          w.unsent(ids);
          final confirmation = Completer<void>();
          if (held) {
            w.confirmationGate = confirmation.future;
            await t.tap(_send);
            await t.pump();
            await t.pump(const Duration(seconds: 1));
            // The refresh must run independently of any pending pre-send work.
            w
              ..confirmationGate = null
              ..unsent(_both);
          }
          w.people.removeWhere((p) => p['id'] == _alex);
          w.refresh();
          for (var i = 0; i < 15; i++) {
            await t.pump(const Duration(milliseconds: 100));
          }
          confirmation.complete();
          await _settle(t);
          expect(
            w.sentNamed('ForwardBeacon'),
            isEmpty,
            reason: 'A changed audience must be confirmed again',
          );
          expect(_row(_alex), findsNothing);
          if (only) {
            expect(_form, findsNothing);
            w.unsent(<String>{});
          } else {
            w.unsent({_dina});
            if (held && _form.evaluate().isEmpty) await _tap(t, _footer);
            _review({_dina});
            expect(_in(_row(_dina), find.text(_forDina)), findsOneWidget);
            await _tap(t, _send);
            _exactSend(
              w.sentNamed('ForwardBeacon'),
              forwardRequestId,
              _dina,
              _forDina,
            );
          }
          expect(
            actions,
            ['Save', 'Cancel'],
            reason:
                'The personal draft must be editable before eligibility changes',
          );
        });
      },
    );
  }
  for (final partial in [true, false]) {
    testWidgets(
      '${partial ? "Partial" : "Zero"} delivery names the blocked recipient after sending a reviewed note',
      (t) async {
        final w = _Recipients();
        w.responses['ForwardBeacon'] = {
          '__typename': 'mutation_root',
          'beaconForward': {
            '__typename': 'v2_ForwardDeliveryResult',
            'batchId': 'Fbatch0000001',
            'deliveredRecipientIds': [if (partial) _dina],
            'blockedSkippedRecipientIds': [_alex],
            'availabilitySkippedRecipientIds': [if (!partial) _dina],
            'alreadyForwardedRecipientIds': <String>[],
          },
        };
        await w.open(t, () async {
          const ids = _both;
          await _pick(t, ids);
          await _tap(t, _footer);
          await _edit(t, _alex, _forAlex);
          final actions = _actions();
          w.unsent(ids);
          await _tap(t, _send);
          final vars = w.sentNamed('ForwardBeacon').single.variables;
          expect(vars['recipientIds'], unorderedEquals(ids));
          final notes = vars['perRecipientNotes'];
          expect(notes is String ? jsonDecode(notes) : notes, {
            _alex: _forAlex,
          });
          final message = w.effects.emitted
              .whereType<ShowMessage>()
              .single
              .message;
          final blocked = switch (message) {
            ForwardNotDeliveredMessage(:final blockedNames) => blockedNames,
            ForwardLocationMessage(:final blockedNames) => blockedNames,
            ForwardLocationMyWorkMessage(:final blockedNames) => blockedNames,
            _ => const <String>[],
          };
          expect(blocked, ['Alex']);
          expect(
            RegExp(r'\bAlex\b').allMatches(message.toEn),
            hasLength(1),
            reason: 'Alex must be named only as a blocked recipient',
          );
          if (partial) {
            expect(message, isNot(isA<ForwardNotDeliveredMessage>()));
          } else {
            expect(message, isA<ForwardNotDeliveredMessage>());
            expect(message.toEn.toLowerCase(), contains('not delivered'));
          }
          expect(
            actions,
            ['Save', 'Cancel'],
            reason:
                'The sender must have both choices before attempting delivery',
          );
        });
      },
    );
  }
}

void _evidence() {
  for (final (inCard, wide) in [(true, false), (true, true), (false, false)]) {
    testWidgets(
      '${wide ? "Wide" : "Compact"}: withdrawal clears evidence in the ${inCard ? "focused card" : "open review"} without losing a personal draft',
      (t) async {
        final w = _Recipients()..evidence = true;
        await w.open(t, () async {
          final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
          await mouse.addPointer(location: Offset.zero);
          addTearDown(mouse.removePointer);
          Future<void> hover() async {
            List<String> visible() => t
                .widgetList<RichText>(find.byType(RichText))
                .map((r) => r.text.toPlainText())
                .toList();
            final before = visible();
            await mouse.moveTo(t.getCenter(forwardRow(_alex)));
            await _settle(t);
            expect(_card, findsNothing);
            expect(visible(), before);
            await mouse.moveTo(Offset.zero);
          }

          await hover();
          await _pick(t, [_alex]);
          if (!wide) await _tap(t, _footer);
          await _edit(t, _alex, _forAlex);
          final actions = _actions();
          if (!wide) await _tap(t, find.byType(TenturaDismissButton));
          await _inspect(t);
          expect(_in(_card, _text(_quote)), findsOneWidget);
          expect(_in(_card, _text(_author.displayName)), findsOneWidget);
          final action = _in(_card, find.text('View full profile'));
          if (inCard) {
            expect(action, findsOneWidget);
            for (
              var stop = 0;
              stop < 12 && !labelHasPrimaryFocus(action);
              stop++
            ) {
              await t.sendKeyEvent(LogicalKeyboardKey.tab);
              await t.pumpAndSettle();
            }
            expect(labelHasPrimaryFocus(action), isTrue);
          } else {
            await _closeCard(t);
            if (!wide) await _tap(t, _footer);
            expect(_in(_row(_alex), find.text(_forAlex)), findsOneWidget);
          }
          w
            ..evidence = false
            ..refresh(RealtimeEntityKind.profile);
          await _settle(t);
          expect(_text(_quote), findsNothing);
          expect(_text(_author.displayName), findsNothing);
          if (inCard) {
            expect(_card, findsOneWidget);
            expect(_in(_card, find.text('Alex')), findsWidgets);
            expect(ownsPrimaryFocus(_card), isTrue);
            await _closeCard(t);
          } else {
            expect(_in(_row(_alex), find.text(_forAlex)), findsOneWidget);
            if (!wide) await _tap(t, find.byType(TenturaDismissButton));
          }
          w.unsent({_alex});
          expect(w.cubit.state.perRecipientNotes, {_alex: _forAlex});
          await hover();
          await _inspect(t);
          expect(_text(_quote), findsNothing);
          expect(_text(_author.displayName), findsNothing);
          expect(actions, [
            'Save',
            'Cancel',
          ], reason: 'The retained personal draft must offer Save and Cancel');
        }, size: wide ? kWideForwardSurface : kPhoneSurface);
      },
    );
  }
}

const _second = 'Bsecond000001';
const _sent = 'Balready00001';
const _titles = {
  forwardRequestId: 'First request',
  _second: 'Second request',
  _sent: 'Previous request',
};

Future<void> _profile(
  WidgetTester t,
  String scenario,
  Locale locale, {
  void Function()? onDisclosure,
}) async {
  await usePhoneSurface(t);
  registerFakeAppNavigator();
  registerForwardTransparencyDependencies();
  final w = _Recipients();
  var reachable = scenario != 'unreachable';
  var paused = scenario == 'paused';
  final sync = buildTestRealtimeSync();
  final auth = StreamingAuthLocal(forwardViewer.id);
  final store = ContactNameStore();
  final contacts = ContactsCase(
    FakeContactsRepository()..fetchMineHandler = () async => {},
    buildTestAuthCase(auth, EmptyAuthRemote()),
    store,
    sync.case_,
    env: const Env(),
    logger: Logger('fixed'),
  );
  auth.emit(forwardViewer.id);
  addTearDown(store.dispose);
  addTearDown(sync.port.dispose);
  addTearDown(contacts.dispose);
  final base =
      forwardTransparencyWireResponses['BeaconFetchById']!['beacon_by_pk']
          as Map<String, dynamic>;
  w.responses.addAll({
    'BeaconsFetchByUserId': {
      '__typename': 'query_root',
      'beacon': [
        for (final entry in _titles.entries.indexed)
          {
            ...base,
            'id': entry.$2.key,
            'title': entry.$2.value,
            'updated_at': '2026-10-${25 - entry.$1}T12:00:00Z',
            'author': {
              ...base['author'] as Map<String, dynamic>,
              'id': forwardViewer.id,
              'display_name': 'Jess',
            },
          },
      ],
    },
    'BeaconsForwardableByViewer': {
      '__typename': 'query_root',
      'beacon': <Object>[],
    },
    'BeaconInvolvementsData': {
      '__typename': 'query_root',
      'beaconInvolvements': [
        for (final id in _titles.keys)
          {
            '__typename': 'v2_BeaconInvolvement',
            'beaconId': id,
            'forwardedToIds': [if (id == _sent) _alex],
            'helpOfferedIds': <String>[],
            'withdrawnIds': <String>[],
            'rejectedIds': <String>[],
            'watchingIds': <String>[],
            'onwardForwarderIds': <String>[],
            'declinedOfferIds': <String>[],
            'myForwardedRecipients': [
              if (id == _sent)
                {
                  '__typename': 'v2_MyForwardedRecipient',
                  'edgeId': 'Eformer000001',
                  'recipientId': _alex,
                  'note': 'Earlier',
                  'readAt': null,
                  'hasOnwardChild': false,
                  'recipientRejected': false,
                },
            ],
          },
      ],
    },
  });
  await withRemoteWire(
    {},
    w.sent,
    (remote) async {
      final beacons = BeaconRepository(remote, sync.port);
      final forwards = ForwardRepository(remote, beacons, sync.port);
      final profiles = ProfileRepository(remote);
      final cubit = PersonForwardCubit(
        personId: _alex,
        effects: w.effects,
        personForwardCase: PersonForwardCase(
          forwards,
          beacons,
          profiles,
          auth,
          contacts,
          env: const Env(),
          logger: Logger('profile'),
        ),
      );
      addTearDown(beacons.dispose);
      addTearDown(forwards.dispose);
      addTearDown(profiles.dispose);
      addTearDown(cubit.close);
      await t.pumpWidget(
        MaterialApp(
          locale: locale,
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: TenturaResponsiveScope(
            child: MultiBlocProvider(
              providers: [
                BlocProvider<PersonForwardCubit>.value(value: cubit),
                BlocProvider(create: (_) => ScreenCubit(w.effects)),
                BlocProvider<ProfileCubit>(
                  create: (_) => LoadedOwnProfile(forwardViewer),
                ),
              ],
              child: const PersonForwardDialogHost(),
            ),
          ),
        ),
      );
      await _settle(t);
      final l10n = lookupL10n(locale);
      expect(_text('Alex'), findsWidgets);
      final send = find.widgetWithText(
        FilledButton,
        l10n.beaconForwardPersonSend,
      );
      bool enabled() =>
          send.evaluate().isNotEmpty &&
          t.widget<FilledButton>(send).onPressed != null;
      expect(cubit.state.selectedBeaconId, isNull);
      expect(enabled(), isFalse);
      final list = _in(personForwardDialog, find.byType(ListView));
      final scroll = _in(list, find.byType(Scrollable)).first;
      Future<void> reveal(String id, double delta) async {
        final title = find.text(_titles[id]!);
        await t.scrollUntilVisible(
          title,
          delta,
          scrollable: scroll,
          maxScrolls: 20,
        );
        await t.pumpAndSettle();
        expect(title, findsOneWidget);
      }

      void refreshPerson() {
        sync.port.emitChange(
          const RealtimeEntityChange(
            kind: RealtimeEntityKind.forward,
            aggregateId: _second,
            actorUserId: _alex,
            operation: RealtimeOperation.update,
            source: RealtimeChangeSource.serverInvalidation,
          ),
        );
      }

      Future<void> expectBlocked() async {
        final warning = _text(
          paused
              ? "isn't taking new requests"
              : l10n.beaconForwardPersonUnreachable('Alex'),
        );
        await t.scrollUntilVisible(
          warning,
          -100,
          scrollable: scroll,
          maxScrolls: 20,
        );
        await t.pumpAndSettle();
        expect(warning, findsWidgets);
        expect(send, findsOneWidget);
        expect(enabled(), isFalse);
        expect(w.sentNamed('ForwardBeacon'), isEmpty);
      }

      expect(send, findsOneWidget);
      await reveal(forwardRequestId, 100);
      await reveal(_second, 100);
      await reveal(_sent, 100);
      expect(_text(l10n.beaconForwardPersonReasonAlreadySent), findsWidgets);
      await reveal(_second, -100);
      await _tap(t, find.text(_titles[_second]!));
      if (paused || !reachable) {
        await expectBlocked();
        // An unreachable person's rows may be disabled. Also exercise the
        // guard with a real selection made *before* eligibility changes.
        reachable = true;
        paused = false;
        refreshPerson();
        await _settle(t);
        await reveal(_second, 100);
        await _tap(t, find.text(_titles[_second]!));
        expect(cubit.state.selectedBeaconId, _second);
        expect(enabled(), isTrue);
        paused = scenario == 'paused';
        reachable = scenario != 'unreachable';
        refreshPerson();
        await _settle(t);
        await expectBlocked();
      }
      expect(w.sentNamed('ForwardBeacon'), isEmpty);
      expect(enabled(), reachable && !paused);
      for (final line in [
        if (locale == _ru)
          'Те, кому виден ваш профиль, увидят ваше имя.'
        else
          'People who can see you will see your name.',
        if (locale == _ru)
          'Запрос виден только тем, у кого есть доступ к его содержанию.'
        else
          'The Request is shown only to people who can read it.',
        if (locale == _ru)
          'Вместо скрытого имени будет «кто-то из вашей сети», а вместо скрытого запроса — «запрос, к которому у вас нет доступа».'
        else
          'Otherwise, people see “someone in your network” instead of your name or “a Request you cannot see” instead of the Request.',
      ]) {
        expect(find.text(line), findsNothing);
      }
      final links = _in(
        personForwardDialog,
        _text(locale == _ru ? 'Кто это видит' : 'Who can see this'),
      ).evaluate().length;
      expect(
        _in(
          personForwardDialog,
          find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == 'ForwardCapabilityChips',
          ),
        ),
        findsNothing,
      );
      if (reachable && !paused) {
        expect(
          _in(personForwardDialog, _text(_history[locale]!)),
          findsOneWidget,
        );
        expect(cubit.state.selectedBeaconId, _second);
        await t.enterText(find.byType(TextField), _forAlex);
        await t.pumpAndSettle();
        expect(w.sentNamed('ForwardBeacon'), isEmpty);
      }
      onDisclosure?.call();
      if (scenario == 'send') {
        await _tap(t, send);
        _exactSend(
          w.sentNamed('ForwardBeacon'),
          _second,
          _alex,
          _forAlex,
          personal: false,
        );
      } else {
        await _tap(t, find.text(l10n.buttonCancel));
        final discard = find.text(l10n.composerDiscardConfirm);
        if (discard.evaluate().isNotEmpty) await _tap(t, discard);
        expect(personForwardDialog, findsNothing);
        expect(w.sentNamed('ForwardBeacon'), isEmpty);
      }
      expect(
        links,
        0,
        reason: 'The current named history does not link to help tags',
      );
    },
    responseFor: (r) async {
      if (r.operationName != 'UsersFetchByIds') return w.respond(r);
      return {
        '__typename': 'query_root',
        'user': [
          {
            ...wireUserRow(_alex),
            'display_name': 'Alex',
            'my_vote': reachable ? 1 : 0,
            'trusts_viewer': reachable,
            'is_mutual_friend': reachable,
            'shares_active_context': false,
            if (paused)
              'user_availability': {
                'is_limited': true,
                'resume_on': '2099-12-31',
              },
          },
        ],
      };
    },
  );
}

void _fixedRecipient() {
  for (final scenario in ['send', 'cancel', 'paused', 'unreachable']) {
    final title = scenario == 'cancel'
        ? 'Post and invite pickers omit Request disclosure; cancelling a profile draft sends nothing'
        : 'Forward to Alex: $scenario with current named history and no help tag link';
    testWidgets(title, (t) async {
      if (scenario == 'cancel') {
        await exercisePostPickers(
          t,
          checkDisclosure: () {
            for (final text in _history.values) {
              expect(_text(text), findsNothing);
            }
            expect(_text('Who can see this'), findsNothing);
            expect(_text('Кто это видит'), findsNothing);
          },
        );
      }
      await _profile(t, scenario, scenario == 'cancel' ? _ru : _en);
    });
  }
}

const _legacy = ['transport', 'tools', 'physical_help', 'emotional_support'];
void _noReasons() {
  expect(
    find.byWidgetPredicate(
      (w) => w.runtimeType.toString() == 'ForwardCapabilityChips',
    ),
    findsNothing,
  );
  for (final label in [
    'Transport',
    'Tools',
    'Physical help',
    'Emotional support',
    ..._legacy,
  ]) {
    expect(find.text(label), findsNothing);
  }
  expect(find.textContaining(RegExp(r'^\+\d+$')), findsNothing);
}

void _activity() {
  testWidgets(
    'Activity preserves notes, Following and dismissed actions without publishing old reasons on any card',
    (t) async {
      await usePhoneSurface(t);
      registerFakeAppNavigator();
      final server = RemovalServer();
      final withNotes = jsonEncode({
        'senders': [
          for (final (id, name, note) in [
            (_dina, 'Dina', _forDina),
            (_alex, 'Alex', _forAlex),
            ('Uboris0000001', 'Boris', ''),
          ])
            {
              'id': id,
              'displayName': name,
              'mr': 10,
              'notePreview': note,
              'reasonSlugs': _legacy,
            },
        ],
        'totalDistinctSenders': 3,
        'strongestNotePreview': _forDina,
        'latestNoteForward': {
          'forwardId': 'Fnew000000001',
          'senderId': _alex,
          'displayName': 'Alex',
          'notePreview': _forAlex,
          'reasonSlugs': _legacy,
          'forwardedAt': '2026-10-25T13:00:00Z',
        },
      });
      await t.runAsync(
        () => server.run((remote) async {
          // Render the lone note-less sender as the pinned forward, not
          // merely as one of the people in the collapsed overflow line.
          for (final (status, noNote) in [
            (1, false),
            (2, false),
            (0, true),
            (0, false),
          ]) {
            server
              ..inboxStatus = status
              ..provenance = noNote
                  ? jsonEncode({
                      'senders': [
                        {
                          'id': 'Uboris0000001',
                          'displayName': 'Boris',
                          'mr': 10,
                          'notePreview': '',
                          'reasonSlugs': _legacy,
                        },
                      ],
                      'totalDistinctSenders': 1,
                      'strongestNotePreview': '',
                    })
                  : withNotes;
            final cubit = InboxCubit(
              userId: removalWireViewer,
              inboxCase: RemovalClient(remote).inbox,
              effects: FakeUiEffectPort(),
            );
            try {
              for (var i = 0; i < 60 && cubit.state.items.isEmpty; i++) {
                await Future<void>.delayed(const Duration(milliseconds: 10));
              }
              final item = cubit.state.items.single;
              expect(item.beaconId, removedRequest);
              final model = requestCardFromInboxItem(item)!;
              final page = switch (status) {
                1 => const InboxWatchingScreen(),
                2 => const InboxRejectedScreen(),
                _ => Scaffold(
                  body: SingleChildScrollView(
                    child: RequestAttentionCard(
                      beacon: model.beacon,
                      facts: model.facts,
                      variant: model.variant,
                      provenance: model.provenance,
                      onOpenBeacon: () {},
                      onOpenTimeline: () {},
                    ),
                  ),
                ),
              };
              await t.pumpWidget(
                wrapWithMockStackRouter(
                  MaterialApp(
                    theme: TenturaTheme.light(),
                    locale: _en,
                    localizationsDelegates: L10n.localizationsDelegates,
                    supportedLocales: L10n.supportedLocales,
                    home: TenturaResponsiveScope(
                      child: MultiBlocProvider(
                        providers: [
                          BlocProvider<InboxCubit>.value(value: cubit),
                          BlocProvider<ProfileCubit>(
                            create: (_) => LoadedOwnProfile(
                              const Profile(
                                id: removalWireViewer,
                                displayName: 'Viewer',
                              ),
                            ),
                          ),
                          BlocProvider(create: (_) => ScreenCubit.local()),
                        ],
                        child: page,
                      ),
                    ),
                  ),
                ),
              );
              await t.pumpAndSettle();
              expect(_text('Borrow a ladder'), findsWidgets);
              if (status != 0) {
                expect(find.byType(InboxWatchlistRow), findsOneWidget);
                _noReasons();
                if (status == 1) {
                  expect(find.text('Offer help'), findsOneWidget);
                  expect(find.text('Forward'), findsOneWidget);
                }
                await _tap(t, find.byIcon(Icons.more_vert));
                if (status == 2) {
                  expect(find.text('Forward').hitTestable(), findsOneWidget);
                }
                final action = find.text(
                  status == 1 ? 'Return to Waiting on you' : 'Move to Activity',
                );
                expect(action.hitTestable(), findsOneWidget);
                if (status == 2) {
                  await _tap(t, action);
                  for (
                    var i = 0;
                    i < 60 &&
                        cubit.state.items.any((e) => e.status == item.status);
                    i++
                  ) {
                    await Future<void>.delayed(
                      const Duration(milliseconds: 10),
                    );
                    await t.pump();
                  }
                  expect(server.inboxStatus, 0);
                  expect(find.byType(InboxWatchlistRow), findsNothing);
                }
              } else {
                final pinned = find.byType(RequestAttentionCard);
                expect(pinned, findsOneWidget);
                final header = _in(
                  pinned,
                  find.byKey(RequestAttentionCard.headerKey),
                );
                if (noNote) {
                  expect(_in(header, _text('Boris')), findsWidgets);
                  expect(
                    _in(pinned, find.byKey(AttentionMiniCard.quoteRuleKey)),
                    findsNothing,
                  );
                  // The Request preview is the only inset: no blank note box.
                  final preview = _in(header, find.byType(TenturaInsetBox));
                  expect(preview, findsOneWidget);
                  expect(_in(preview, _text('Borrow a ladder')), findsWidgets);
                  _noReasons();
                  continue;
                }
                expect(_in(header, _text('Alex')), findsWidgets);
                expect(_in(header, find.text(_forAlex)), findsOneWidget);
                final compact = _in(pinned, find.byType(AttentionMiniCard));
                expect(compact, findsOneWidget);
                expect(_in(compact, _text('Dina')), findsWidgets);
                expect(_in(compact, find.text(_forDina)), findsOneWidget);
                expect(
                  find.byKey(AttentionMiniCard.quoteRuleKey),
                  findsOneWidget,
                );
                expect(
                  find.byKey(RequestAttentionCard.moreForwardedKey),
                  findsOneWidget,
                );
                _noReasons();
              }
            } finally {
              await t.pumpWidget(const SizedBox.shrink());
              await cubit.close();
            }
          }
        }),
      );
    },
  );
}

void _people() {
  testWidgets(
    'People keeps sent, received and note-free forward history without legacy reasons',
    (t) async {
      await usePhoneSurface(t);
      const request = 'B000000000042';
      const me = Profile(id: 'U000000000003', displayName: 'Member');
      // The inbound preapproval belongs to the Request author in the People fixture.
      const alex = Profile(id: 'U000000000002', displayName: 'Alex');
      const dina = Profile(id: _dina, displayName: 'Dina');
      const boris = Profile(id: 'Uboris0000001', displayName: 'Boris');
      const carol = Profile(id: 'Ucarol0000001', displayName: 'Carol');
      const edges = [
        (me, dina, _forDina),
        (alex, me, _forAlex),
        (me, boris, ''),
        (me, carol, ''),
      ];
      Map<String, dynamic> user(Profile p) => {
        ...wireUserRow(p.id),
        'display_name': p.displayName,
      };
      final fields = {
        'beaconPendingForwards': <Object>[],
        'beacon_forward_edge': [
          for (final (from, to, note) in edges)
            {
              '__typename': 'beacon_forward_edge',
              'id': 'E-${from.id}-${to.id}',
              'beacon_id': request,
              'context': '',
              'note': note,
              'parent_edge_id': null,
              'batch_id': null,
              'created_at': '2026-10-25T12:00:00Z',
              'recipient_rejected': false,
              'recipient_rejection_message': '',
              'recipient_read_at': null,
              'cancelled_at': null,
              'sender': user(from),
              'recipient': user(to),
            },
        ],
        'forwardReasonsByBeacon': [
          for (final (from, to, _) in edges)
            if (to != carol)
              {
                '__typename': 'v2_v2_ForwardReasonRow',
                'senderId': from.id,
                'recipientId': to.id,
                'slugs': _legacy,
              },
        ],
        'beaconForwardGraph': {
          '__typename': 'v2_ForwardGraphResult',
          'beaconId': request,
          'viewerId': me.id,
          'authorId': alex.id,
          'helpOffererIds': <String>[],
          'edges': [
            for (final (from, to, _) in edges)
              {
                ...wireForwardEdge(from.id, from.displayName, to.id),
                'beaconId': request,
                if (from == alex) ...{
                  'preapprovedAt': '2026-10-25T12:00:00Z',
                  'recipientPreapproved': true,
                },
              },
          ],
        },
      };
      await t.runAsync(
        () => openForwardHistory(t, me, fields, () async {
          final rowHeights = <String, double>{};
          for (final (name, note, status) in [
            ('Dina', _forDina, 'Not yet seen'),
            ('Alex', _forAlex, 'Pre-approved'),
            ('Boris', '', 'Not yet seen'),
            ('Carol', '', 'Not yet seen'),
          ]) {
            final row = find.ancestor(
              of: _text(name),
              matching: find.byType(UnifiedForwardRow),
            );
            expect(row, findsOneWidget, reason: name);
            await t.ensureVisible(row);
            expect(_in(row, _text(status)), findsWidgets);
            if (note.isNotEmpty) {
              expect(_in(row, _text(note)), findsOneWidget);
            } else {
              rowHeights[name] = t.getSize(row).height;
            }
          }
          expect(
            rowHeights['Boris'],
            rowHeights['Carol'],
            reason: 'Legacy slugs alone must not add an empty note block',
          );
          _noReasons();
        }),
      );
    },
  );
}

/// The same Forward wire peer for cross-surface journeys.
typedef RecipientWire = _Recipients;

extension ForwardJourney on RecipientWire {
  Future<void> prepareNotes(WidgetTester t) async {
    await _pick(t, _both);
    await _tap(t, _footer);
    _review(_both);
    await _edit(t, _alex, _forAlex);
    await _finish(t, _alex);
    await _edit(t, _dina, _forDina);
    await _finish(t, _dina);
  }

  Future<void> sendRemaining(WidgetTester t) async {
    people.removeWhere((p) => p['id'] == _dina);
    refresh();
    await _settle(t);
    unsent({_alex});
    if (_form.evaluate().isEmpty) await _tap(t, _footer);
    _review({_alex});
    expect(_in(_row(_alex), find.text(_forAlex)), findsOneWidget);
    await _tap(t, _send);
  }

  void expectSingleForward({
    required String requestId,
    required String recipientId,
    required String personalNote,
  }) => _exactSend(
    sentNamed('ForwardBeacon'),
    requestId,
    recipientId,
    personalNote,
  );
}
