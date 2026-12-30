import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

const pickerLayouts = [
  (Locale('ru'), Size(375, 667), 1.3),
  (Locale('en'), Size(375, 667), 1.0),
  (Locale('en'), Size(1280, 800), 1.0),
  (Locale('ru'), Size(812, 375), 1.0),
];

const pickerNewPerson = 'Sam Taylor';

const _savedOnlyRu =
    'Контакт сохранён, но выбрать его получателем здесь нельзя';
// Accept either apostrophe used in English translations, not different copy.
final _savedOnlyEn = RegExp(
  r"^Contact saved, but it can['’]t be selected as a recipient here$",
);

Finder pickerAddPerson(L10n l10n, {bool skipOffstage = true}) =>
    find.byWidgetPredicate(
      (widget) =>
          (widget is Text && widget.data == l10n.personCreateEntry) ||
          (widget is IconButton && widget.tooltip == l10n.personCreateEntry),
      skipOffstage: skipOffstage,
    );

Finder pickerPublicationInvite(L10n l10n, {bool skipOffstage = true}) =>
    find.byWidgetPredicate(
      (widget) =>
          widget.key == TestIds.key(TestIds.forwardInviteNewPerson) ||
          (widget is IconButton &&
              widget.tooltip == l10n.forwardInviteNewPerson),
      skipOffstage: skipOffstage,
    );

Future<void> tapPickerAction(
  WidgetTester tester,
  Finder action,
  Future<void> Function() settle,
) async {
  expect(action, findsWidgets);
  if (action.hitTestable().evaluate().isEmpty) {
    await Scrollable.ensureVisible(
      tester.element(action.first),
      alignment: 0.5,
    );
    await settle();
  }
  expect(action.hitTestable(), findsWidgets);
  await tester.tap(action.hitTestable().first);
  await settle();
}

Future<void> openPickerAddPerson(
  WidgetTester tester,
  L10n l10n,
  Future<void> Function() settle,
) async {
  // Scrollable slivers can contain this action below the initial viewport.
  final action = pickerAddPerson(l10n, skipOffstage: false);
  expect(action, findsWidgets, reason: 'The recipient step offers Add person');
  await tapPickerAction(tester, action, settle);
  expect(find.text(l10n.personCreateTitle), findsOneWidget);
}

Future<void> savePickerPerson(
  WidgetTester tester,
  L10n l10n,
  Future<void> Function() settle,
) async {
  await tester.enterText(
    find.widgetWithText(TextField, l10n.personCreateName),
    pickerNewPerson,
  );
  await settle();
  await tapPickerAction(tester, find.text(l10n.personCreateAddToMap), settle);
  await tapPickerAction(tester, find.text(l10n.personCreateNotNow), settle);
  expect(find.text(l10n.personCreateTitle), findsNothing);
}

Future<void> closePickerAddPerson(
  WidgetTester tester,
  L10n l10n,
  Future<void> Function() settle,
) async {
  await tapPickerAction(
    tester,
    find.descendant(
      of: find.byWidgetPredicate(
        (w) => w is TenturaSheetHeader && w.title == l10n.personCreateTitle,
      ),
      matching: find.byType(TenturaDismissButton),
    ),
    settle,
  );
  expect(find.text(l10n.personCreateTitle), findsNothing);
}

// Flutter's text finder includes the text rendered by Text and TenturaNotice,
// as well as a standalone RichText. No particular notice container is required.
Finder pickerSavedOnlyNotice(L10n l10n) => l10n.localeName.startsWith('ru')
    ? find.text(_savedOnlyRu, findRichText: true)
    : find.textContaining(_savedOnlyEn, findRichText: true);

void expectPickerSavedOnlyMessage(
  WidgetTester tester,
  L10n l10n, {
  required bool checkOnScreen,
}) {
  final message = pickerSavedOnlyNotice(l10n);
  expect(
    message,
    findsOneWidget,
    reason: 'Shows the localized save-only outcome (${l10n.localeName})',
  );
  final paragraph = tester.renderObject<RenderParagraph>(message);
  expect(
    paragraph.didExceedMaxLines,
    isFalse,
    reason: 'The notice must fit its line limit at every tested size',
  );
  if (!checkOnScreen) return;

  final text = paragraph.text.toPlainText();
  final bounds = tester.getRect(message);
  final screen =
      Offset.zero & (tester.view.physicalSize / tester.view.devicePixelRatio);
  for (final offset in [0, text.length - 1]) {
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: offset, extentOffset: offset + 1),
    );
    expect(boxes, isNotEmpty, reason: 'The notice must not be truncated');
    final glyph = boxes.first.toRect();
    expect(glyph.right, lessThanOrEqualTo(paragraph.size.width + 0.5));
    expect(glyph.bottom, lessThanOrEqualTo(paragraph.size.height + 0.5));
    expect(screen.contains(bounds.topLeft + glyph.center), isTrue);
  }
}
