import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/snack_bar_clearance.dart';
import 'package:tentura/ui/widget/basic_chat_body.dart';

import '../../../support/phone_surface.dart';
import 'room_send_harness.dart';

final roomInput = find.byKey(TestIds.key(TestIds.roomMessageInput));
final roomSend = find.byKey(TestIds.key(TestIds.roomMessageSend));
final roomEmoji = find.byKey(TestIds.key(TestIds.roomEmojiButton));
final roomBar = find
    .ancestor(
      of: find.byType(BeaconRoomComposer),
      matching: find.byType(SnackBarClearance),
    )
    .first;
final roomViewport = find
    .descendant(
      of: find.descendant(
        of: find.byType(BasicChatBody),
        matching: find.byType(ListView),
      ),
      matching: find.byType(Scrollable),
    )
    .first;

// Resize the view too: overlay routes (including the emoji picker) use the
// window MediaQuery rather than just the Request harness's surface size.
Future<void> useComposerPhone(WidgetTester tester) async {
  await usePhoneSurface(tester);
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = kPhoneSurface;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

TextField inputField(WidgetTester tester) =>
    tester.widget<TextField>(roomInput);

/// A locked room says why in one line; there is no field nobody can type in.
void expectReadOnlyComposer(String reason, {Finder? within}) {
  Finder scoped(Finder match) =>
      within == null ? match : find.descendant(of: within, matching: match);
  expect(scoped(roomInput), findsNothing);
  expect(scoped(roomSend), findsNothing);
  expect(
    scoped(find.widgetWithText(TenturaNotice, reason)),
    findsOneWidget,
  );
}

void expectCompactBar(WidgetTester tester) {
  expect(inputField(tester).controller!.text, isEmpty);
  expect(tester.getBottomLeft(roomBar).dy, kPhoneSurface.height);
  expect(tester.getSize(roomInput).height, kMinInteractiveDimension);
  expect(
    kPhoneSurface.height - tester.getTopLeft(roomBar).dy,
    lessThanOrEqualTo(64),
    reason: 'Include the gutters around the empty input, not just its row',
  );
}

void expectRequestHint(WidgetTester tester, Locale locale, {double scale = 1}) {
  final context = tester.element(roomInput);
  final copy = locale.languageCode == 'ru' ? 'Сообщение…' : 'Message…';
  expect(Localizations.localeOf(context), locale);
  final localized = L10n.of(context)!.beaconRoomMessageHint;
  expect(inputField(tester).enabled, isTrue);
  final hint = find.descendant(of: roomInput, matching: find.text(localized));
  expect(hint, findsOneWidget);
  final paragraph = tester.renderObject<RenderParagraph>(hint);
  final editor = tester.state<EditableTextState>(
    find.descendant(of: roomInput, matching: find.byType(EditableText)),
  );
  // The unstyled Material 3 field and its hint both resolved to 18 logical
  // pixels before compaction. A change to the theme must not shrink both.
  const size = 18.0;
  expect(Theme.of(context).textTheme.bodyLarge!.fontSize, size);
  expect(editor.widget.style.fontSize, size);
  expect(paragraph.text.style!.fontSize, size);
  expect(editor.renderEditable.textScaler.scale(size), size * scale);
  expect(paragraph.textScaler.scale(size), size * scale);
  expect(paragraph.didExceedMaxLines, isFalse);
  final painter = TextPainter(
    text: paragraph.text,
    textDirection: paragraph.textDirection,
    textScaler: paragraph.textScaler,
    locale: paragraph.locale,
  )..layout(maxWidth: paragraph.size.width);
  try {
    if (scale == 1) expect(painter.computeLineMetrics(), hasLength(1));
    expect(paragraph.size.height, greaterThanOrEqualTo(painter.height - 0.5));
    final field = tester.getRect(roomInput);
    expect(field.expandToInclude(tester.getRect(hint)), field);
  } finally {
    painter.dispose();
  }
  expect(localized, copy);
}

void expectPhoneMessageSpace(WidgetTester tester) {
  final viewport = tester.getRect(roomViewport);
  expect(tester.getSize(find.byType(Scaffold).first), kPhoneSurface);
  expect(viewport.bottom, lessThanOrEqualTo(tester.getTopLeft(roomBar).dy));
  expect(
    viewport.height / kPhoneSurface.height,
    greaterThanOrEqualTo(0.70),
    reason: 'Measure only the visible message list against the entire phone',
  );
}

Future<void> openAttachmentMenu(WidgetTester tester) async {
  final copy = L10n.of(tester.element(roomInput))!;
  await tester.tap(find.byTooltip(copy.beaconRoomAttachMenuTooltip));
  await pumpSendFrames(tester);
  final images = find.text(copy.beaconRoomAttachPickImages);
  expect(images.hitTestable(), findsOneWidget);
  await tester.tapAt(const Offset(10, 10));
  await pumpUntilSendState(tester, () => images.evaluate().isEmpty);
  expect(images, findsNothing);
}

Future<void> pickSmileAndSend(WidgetTester tester, String draft) async {
  SharedPreferences.setMockInitialValues({});
  expect(inputField(tester).controller!.text, draft);
  await tester.tap(roomEmoji);
  await pumpSendFrames(tester);
  expect(find.byType(BottomSheet), findsOneWidget);
  await tester.tap(find.byIcon(Icons.tag_faces).last);
  await pumpSendFrames(tester);
  await tester.tap(find.text('😀', findRichText: true).first);
  await pumpSendFrames(tester);
  expect(inputField(tester).controller!.text, '$draft😀');
  final handle =
      tester.getRect(find.byType(BottomSheet)).topCenter + const Offset(0, 15);
  await tester.dragFrom(handle, const Offset(0, 360));
  await pumpUntilSendState(
    tester,
    () => find.byType(BottomSheet).evaluate().isEmpty,
  );
  expect(find.byType(BottomSheet), findsNothing);
  expect(inputField(tester).controller!.text, '$draft😀');
  await tester.tap(roomSend);
  await pumpSendFrames(tester);
  expect(inputField(tester).controller!.text, isEmpty);
}
