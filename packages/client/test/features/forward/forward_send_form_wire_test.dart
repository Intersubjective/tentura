import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_picker.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_row.dart';
import 'package:tentura/features/forward/ui/widget/forward_send_form.dart';
import 'package:tentura/features/forward/ui/widget/forward_tag_picker.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/typography_expectations.dart';
import 'support/forward_screen_wire_harness.dart';

const _anna = 'Uanna00000001';
const _boris = 'Uboris0000001';
const _vera = 'Uvera00000001';
const _long = 'Константин Константинопольский-Преображенский';

ForwardScreenWire _wire() => ForwardScreenWire(
  people: [
    wireForwardPerson(_anna, 'Анна Белова', score: 90),
    wireForwardPerson(_boris, _long, score: 80),
    wireForwardPerson(_vera, 'Вера Ким', score: 70),
  ],
);

final _footer = find.byKey(TestIds.key(TestIds.forwardSubmit));
final _send = find.byKey(TestIds.key(TestIds.forwardSendFormSubmit));
final _form = find.byType(ForwardSendForm);

Finder _noteField(String id) => find.descendant(
  of: find.byKey(ForwardSendForm.recipientKey(id)),
  matching: find.byType(TextField),
);

Future<void> _pick(WidgetTester tester, List<String> ids) async {
  for (final id in ids) {
    await revealInForwardList(tester, forwardCheckbox(id));
    await tester.tap(forwardCheckbox(id));
    await tester.pumpAndSettle();
  }
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Map<String, dynamic> _sentVariables(ForwardScreenWire wire) =>
    wire.sentNamed('ForwardBeacon').single.variables;

Object? _personalNotes(Map<String, dynamic> variables) =>
    switch (variables['perRecipientNotes']) {
      final String json => jsonDecode(json),
      _ => null,
    };

void main() {
  setUpAll(loadBundledBodyFont);

  testWidgets(
    '375x667 RU: closing keeps the draft, and sending sends what is listed',
    (tester) async {
      final wire = _wire();
      await wire.run(tester, () async {
        await _pick(tester, [_anna, _boris, _vera]);
        expect(find.byType(TextField), findsOneWidget, reason: 'only search');

        await tester.tap(_footer);
        await tester.pumpAndSettle();
        expect(find.text('Переслать 3 людям'), findsOneWidget);
        expect(
          find.descendant(
            of: _send,
            matching: find.text('Переслать · 3 получателя'),
          ),
          findsOneWidget,
        );
        expect(find.textContaining('увидят, что его'), findsOneWidget);

        await _tap(tester, find.byKey(ForwardSendForm.noteButtonKey(_anna)));
        await tester.enterText(_noteField(_anna), 'Поможешь со сценой?');
        await _tap(tester, find.byKey(ForwardSendForm.noteButtonKey(_vera)));
        await tester.enterText(_noteField(_vera), 'Это не уйдёт');
        await tester.enterText(
          find.byKey(ForwardSendForm.sharedNoteKey),
          'Всем привет',
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Closing asks nothing, sends nothing and loses nothing.
        await tester.tap(find.byType(TenturaDismissButton));
        await tester.pumpAndSettle();
        expect(_form, findsNothing);
        expect(wire.sentNamed('ForwardBeacon'), isEmpty);
        expect(wire.cubit.state.selectedIds, {_anna, _boris, _vera});

        await tester.tap(_footer);
        await tester.pumpAndSettle();
        expect(find.text('Поможешь со сценой?'), findsOneWidget);
        expect(find.text('Всем привет'), findsOneWidget);

        await _tap(tester, find.byKey(ForwardSendForm.removeKey(_vera)));
        expect(find.text('Переслать 2 людям'), findsOneWidget);
        expect(find.byKey(ForwardSendForm.recipientKey(_vera)), findsNothing);

        await tester.tap(_send);
        await tester.pumpAndSettle();
        final variables = _sentVariables(wire);
        expect(variables['recipientIds'], [_anna, _boris]);
        expect(_personalNotes(variables), {_anna: 'Поможешь со сценой?'});
        expect(variables['note'], 'Всем привет');
        expect(variables['preapprove'], isNot(true));
        expect(variables.keys, isNot(contains('recipientReasons')));
        expect(_form, findsNothing);
        expect(wire.cubit.state.selectedIds, isEmpty);
      });
    },
  );

  testWidgets('375x667 RU: two people go without any note', (tester) async {
    final wire = _wire();
    await wire.run(tester, () async {
      await _pick(tester, [_anna, _vera]);
      await tester.tap(_footer);
      await tester.pumpAndSettle();
      await tester.tap(_send);
      await tester.pumpAndSettle();
      final variables = _sentVariables(wire);
      expect(variables['recipientIds'], [_anna, _vera]);
      expect(variables['note'], isNull);
      expect(_personalNotes(variables), isNull);
    });
  });

  testWidgets('375x667 RU: one person gets one note field', (tester) async {
    final wire = _wire();
    await wire.run(tester, () async {
      await _pick(tester, [_anna]);
      await tester.tap(_footer);
      await tester.pumpAndSettle();
      expect(find.text('Переслать 1 человеку'), findsOneWidget);
      expect(find.byKey(ForwardSendForm.sharedNoteKey), findsNothing);

      // Letting the last person go leaves nothing to send.
      await _tap(tester, find.byKey(ForwardSendForm.removeKey(_anna)));
      expect(_form, findsNothing);
      expect(forwardRow(_anna), findsOneWidget);
      expect(wire.sentNamed('ForwardBeacon'), isEmpty);
    });
  });

  testWidgets('375x667 RU: nobody is added after Send', (tester) async {
    final wire = _wire();
    final sources = Completer<void>();
    wire.holds['ForwardInboundSources'] = sources.future;
    await wire.run(tester, () async {
      await _pick(tester, [_anna]);
      await revealInForwardList(tester, forwardCheckbox(_boris));
      await tester.tap(_footer);
      await tester.pumpAndSettle();
      await tester.tap(_send);
      // The held response keeps the spinner turning: nothing settles.
      await tester.pump();
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(_form, findsNothing);
      expect(wire.sentNamed('ForwardInboundSources'), hasLength(1));
      expect(wire.sentNamed('ForwardBeacon'), isEmpty);

      await tester.tap(forwardCheckbox(_boris), warnIfMissed: false);
      await tester.pump();
      expect(wire.cubit.state.selectedIds, {_anna}, reason: 'tap');
      // Nor from the keyboard.
      Focus.of(
        tester.element(
          find
              .descendant(
                of: forwardCheckbox(_boris),
                matching: find.byType(Semantics),
              )
              .last,
        ),
      ).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(wire.cubit.state.selectedIds, {_anna}, reason: 'keyboard');

      sources.complete();
      await tester.pumpAndSettle();
      expect(_sentVariables(wire)['recipientIds'], [_anna]);
    });
  });

  testWidgets('375x667 RU: only the author is offered to let people in', (
    tester,
  ) async {
    final other = _wire();
    await other.run(tester, () async {
      await _pick(tester, [_anna]);
      await tester.tap(_footer);
      await tester.pumpAndSettle();
      expect(_form, findsOneWidget);
      expect(find.byKey(ForwardSendForm.preapproveKey), findsNothing);
    });
  });

  testWidgets('375x667 RU: the author lets people in when they offer help', (
    tester,
  ) async {
    final wire = _wire()..authoredByViewer = true;
    await wire.run(tester, () async {
      expect(find.byType(CheckboxListTile), findsNothing);
      await _pick(tester, [_anna]);
      await tester.tap(_footer);
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(ForwardSendForm.preapproveKey));
      await tester.tap(_send);
      await tester.pumpAndSettle();
      expect(_sentVariables(wire)['preapprove'], isTrue);
    });
  });

  testWidgets('375x667 RU, text scale 2: the form scrolls, nothing is cut', (
    tester,
  ) async {
    final wire = _wire()..authoredByViewer = true;
    await wire.run(tester, textScale: 2, () async {
      await _pick(tester, [_anna, _boris]);
      await tester.tap(_footer);
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(ForwardSendForm.noteButtonKey(_boris)));
      await tester.enterText(_noteField(_boris), 'Привет');
      await tester.pumpAndSettle();
      expect(_send.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('1440x900: the form is a panel beside the list', (tester) async {
    final wire = _wire();
    await wire.run(tester, size: kWideForwardSurface, () async {
      final pane = find.byKey(ForwardRecipientPicker.sidePaneKey);
      expect(pane, findsOneWidget, reason: 'its place is kept from the start');
      expect(_form, findsNothing);
      final before = tester.getRect(forwardRow(_anna));

      await _pick(tester, [_anna, _boris]);
      expect(tester.getRect(forwardRow(_anna)), before);
      expect(find.descendant(of: pane, matching: _form), findsOneWidget);
      expect(_footer, findsNothing);
      expect(find.byType(BottomSheet), findsNothing);

      await tester.enterText(
        find.byKey(ForwardSendForm.sharedNoteKey),
        'Всем привет',
      );
      await tester.pumpAndSettle();
      await tester.tap(_send);
      await tester.pumpAndSettle();
      final variables = _sentVariables(wire);
      expect(variables['recipientIds'], [_anna, _boris]);
      expect(variables['note'], 'Всем привет');
      expect(tester.takeException(), isNull);
    });
  });

  for (final size in [
    kWideForwardSurface,
    const Size(1280, 720),
    const Size(1100, 500),
  ]) {
    testWidgets('${size.width.round()}x${size.height.round()}: the tools and '
        'the form are left of the people, send stays in reach', (tester) async {
      final wire = ForwardScreenWire(
        people: [
          for (var i = 0; i < 12; i++)
            wireForwardPerson('Uperson00000$i', 'Человек $i', score: 90.0 - i),
          wireForwardPerson(_boris, 'Борис', score: 10),
        ],
      );
      wire.involvement['forwardedToIds'] = [_boris];
      wire.tags['Соседи'] = ['Uperson000000'];
      await wire.run(tester, size: size, () async {
        final pane = find.byKey(ForwardRecipientPicker.sidePaneKey);
        expect(
          tester.getTopRight(pane).dx,
          lessThan(tester.getTopLeft(forwardList).dx),
        );
        for (final tool in [
          find.byType(TenturaSearchField),
          find.byKey(TestIds.key(TestIds.forwardInviteNewPerson)),
          find.byKey(ForwardRecipientPicker.chainRowKey),
          size.height < 840
              ? find.byKey(ForwardTagsButton.buttonKey)
              : find.byType(ForwardTagCloud),
        ]) {
          expect(tool, findsOneWidget);
          expect(find.descendant(of: pane, matching: tool), findsOneWidget);
        }
        expect(find.byKey(ForwardRecipientPicker.inviteIconKey), findsNothing);

        for (var i = 0; i < 12; i++) {
          wire.cubit.toggleSelection('Uperson00000$i');
        }
        await tester.pumpAndSettle();
        expect(_send.hitTestable(), findsOneWidget);
        expect(find.descendant(of: pane, matching: _send), findsOneWidget);
        if (size.height > 600) {
          expect(
            find.byKey(ForwardSendForm.sharedNoteKey).hitTestable(),
            findsOneWidget,
            reason: 'only the picked people scroll',
          );
        }
        await tester.ensureVisible(find.byKey(ForwardSendForm.sharedNoteKey));
        await tester.pumpAndSettle();
        expect(
          find.byKey(ForwardSendForm.sharedNoteKey).hitTestable(),
          findsOneWidget,
        );
        expect(_send.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    });
  }

  testWidgets('1440x900: checkboxes come first, the section has its own', (
    tester,
  ) async {
    final wire = _wire();
    await wire.run(tester, size: kWideForwardSurface, () async {
      Rect box(String id) => tester.getRect(
        find.byKey(TestIds.key(TestIds.forwardRecipientCheckbox(id))),
      );
      final photo = tester.getRect(
        find.byKey(TestIds.key(TestIds.forwardRecipientDetails(_anna))),
      );
      expect(box(_anna).size, const Size.square(48));
      expect(photo.left, greaterThanOrEqualTo(box(_anna).right));
      final list = tester.getRect(find.byKey(ForwardRecipientPicker.listKey));
      final tools = tester.getRect(
        find.byKey(ForwardRecipientPicker.sidePaneKey),
      );
      expect(tools.width, 360);
      expect(list.left - tools.right, 32);
      expect(list.width, 560);
      expect(tools.left, kWideForwardSurface.width - list.right);
      expect(find.byTooltip('Открыть профиль'), findsWidgets);

      final all = find.descendant(
        of: find.byKey(ForwardRecipientPicker.directSectionKey),
        matching: find.byType(ForwardRowCheckbox),
      );
      expect(tester.getRect(all).left, box(_anna).left);
      bool? value() => tester.widget<ForwardRowCheckbox>(all).value;
      expect(value(), isFalse);

      await tester.tap(forwardRow(_anna));
      await tester.pumpAndSettle();
      expect(value(), isNull, reason: 'one of several');
      await tester.tap(all);
      await tester.pumpAndSettle();
      expect(value(), isTrue);
      expect(wire.cubit.state.selectedIds, containsAll([_anna, _boris]));
      await tester.tap(all);
      await tester.pumpAndSettle();
      expect(wire.cubit.state.selectedIds, isEmpty);
    });
  });

  testWidgets('1440x900: a section box skips who already got the Request from '
      'someone else, who can still be ticked alone', (tester) async {
    final wire = _wire()..involvement['forwardedToIds'] = [_boris];
    await wire.run(tester, size: kWideForwardSurface, () async {
      final all = find.descendant(
        of: find.byKey(ForwardRecipientPicker.directSectionKey),
        matching: find.byType(ForwardRowCheckbox),
      );
      bool? value() => tester.widget<ForwardRowCheckbox>(all).value;
      Future<Set<String>> tick(Finder box) async {
        await tester.tap(box);
        await tester.pumpAndSettle();
        return wire.cubit.state.selectedIds;
      }

      expect(await tick(all), {_anna, _vera});
      expect(value(), isTrue, reason: 'everyone it picks is ticked');

      expect(await tick(forwardCheckbox(_boris)), {_anna, _vera, _boris});
      expect(value(), isTrue);
      expect(await tick(all), isEmpty);
      expect(value(), isFalse);

      expect(await tick(forwardCheckbox(_boris)), {_boris});
      expect(value(), isNull);
      expect(await tick(all), {_anna, _vera, _boris});
    });
  });

  testWidgets('1440x900: the search keeps its focus while people are picked', (
    tester,
  ) async {
    final wire = _wire();
    await wire.run(tester, size: kWideForwardSurface, () async {
      final field = find.descendant(
        of: find.byType(TenturaSearchField),
        matching: find.byType(EditableText),
      );
      await tester.enterText(field, 'а');
      await tester.pumpAndSettle();
      wire.cubit.toggleSelection(_anna);
      await tester.pumpAndSettle();
      expect(_form, findsOneWidget);
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
      expect(tester.widget<EditableText>(field).controller.text, 'а');
    });
  });

  testWidgets('1440x900 RU: a name of two words takes one line in the panel', (
    tester,
  ) async {
    const name = 'Нина Аверьянова';
    final wire = ForwardScreenWire(
      people: [wireForwardPerson(_anna, name, score: 90)],
    );
    await wire.run(tester, size: kWideForwardSurface, () async {
      await _pick(tester, [_anna]);
      final inPanel = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byKey(ForwardSendForm.recipientKey(_anna)),
          matching: find.text(name),
        ),
      );
      expect(
        inPanel.size.width,
        greaterThanOrEqualTo(inPanel.getMaxIntrinsicWidth(double.infinity)),
      );
      expect(tester.takeException(), isNull);
    });
  });
}
