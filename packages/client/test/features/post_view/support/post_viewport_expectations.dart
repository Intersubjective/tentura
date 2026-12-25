import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/beacon_threads/ui/widget/beacon_room_body.dart';
import 'package:tentura/ui/l10n/l10n.dart';

const shortPostViewport = Size(375, 360);
const phonePostViewport = Size(375, 667);
const _lastLine = 'Meet at the blue gate.';
final postWithPhotoBody = [
  for (var i = 1; i <= 10; i++) 'Stop $i: check the route.',
  _lastLine,
].join('\n');

// This header and its photo fit before the keyboard opens, but not at 360 px.
const postForKeyboardResizeBody = '''
Meet at the trail.
Bring a patch kit.
Check your lights.
We leave at noon.
Meet at the gate.''';

Finder get _room => find.byType(BeaconRoomBody);
Finder get _reply =>
    find.descendant(of: _room, matching: find.byType(TextField));
Finder get _editable => find.descendant(
  of: _reply,
  matching: find.byType(EditableText),
);

bool rectContains(Rect outer, Rect inner) =>
    !inner.isEmpty &&
    outer.left <= inner.left &&
    outer.top <= inner.top &&
    outer.right >= inner.right &&
    outer.bottom >= inner.bottom;

bool fullyVisible(WidgetTester tester, Finder finder, Size viewport) {
  if (finder.evaluate().length != 1) return false;
  final renderObject = tester.renderObject(finder);
  if (renderObject is RenderParagraph && renderObject.didExceedMaxLines) {
    return false;
  }
  final rect = tester.getRect(finder);
  if (!rectContains(Offset.zero & viewport, rect)) return false;
  // Check near all edges as well as the center. A widget can have a box on
  // screen but still be cropped by a scroll viewport or sit behind a footer.
  return [
    Alignment.center,
    const Alignment(-.98, 0),
    const Alignment(.98, 0),
    const Alignment(0, -.98),
    const Alignment(0, .98),
  ].every((point) => finder.hitTestable(at: point).evaluate().length == 1);
}

void resizePostViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size * tester.view.devicePixelRatio;
}

void expectPostReplyVisible(WidgetTester tester, Size size) {
  expect(tester.takeException(), isNull, reason: 'Post layout at $size');
  expect(MediaQuery.sizeOf(tester.element(_room)), size);
  expect(_reply, findsOneWidget);
  final bounds = tester.getRect(_reply);
  expect(
    rectContains(Offset.zero & size, bounds),
    isTrue,
    reason: 'Reply field $bounds must fit inside $size',
  );
  expect(_reply.hitTestable(), findsOneWidget);
}

Future<void> focusPostReply(WidgetTester tester, Size size) async {
  expectPostReplyVisible(tester, size);
  await tester.tap(_reply);
  await tester.pumpAndSettle();
  expectPostReplyVisible(tester, size);
  expect(tester.widget<EditableText>(_editable).focusNode.hasFocus, isTrue);
}

Finder get _collapsedHeader =>
    find.byKey(const Key('PostRootPinCard.collapsed')).hitTestable();

Future<void> expectFocusedPostHeaderCollapsesOrScrolls(
  WidgetTester tester,
) async {
  if (_collapsedHeader.evaluate().length == 1) return;

  final expanded = find.byKey(const Key('PostRootPinCard.expanded'));
  expect(
    expanded,
    findsOneWidget,
    reason: 'The focused Post still has a header',
  );
  final body = _postBodyIn(expanded);
  expect(body, findsOneWidget);
  final initialTop = tester.getTopLeft(body).dy;
  await scrollPostUntilVisible(
    tester,
    shortPostViewport,
    () =>
        _collapsedHeader.evaluate().length == 1 ||
        (body.evaluate().length == 1 &&
            (tester.getTopLeft(body).dy - initialTop).abs() > 1),
    description: 'a collapsed header or movement of the Post body',
    checkFrame: () => expectPostReplyVisible(tester, shortPostViewport),
  );
}

Future<void> expectDraftSurvivesViewportResize(WidgetTester tester) async {
  const draft = 'Bring a spare patch kit';
  await focusPostReply(tester, phonePostViewport);
  await tester.enterText(_reply, draft);
  await tester.pumpAndSettle();
  expect(tester.widget<EditableText>(_editable).controller.text, draft);

  resizePostViewport(tester, shortPostViewport);
  await tester.pumpAndSettle();
  expectPostReplyVisible(tester, shortPostViewport);
  final shortInput = tester.widget<EditableText>(_editable);
  expect(shortInput.focusNode.hasFocus, isTrue);
  expect(shortInput.controller.text, draft);

  resizePostViewport(tester, phonePostViewport);
  await tester.pumpAndSettle();
  expectPostReplyVisible(tester, phonePostViewport);
  expect(tester.widget<EditableText>(_editable).controller.text, draft);
}

/// Scroll via visible surface gestures rather than jumping a controller or
/// calling ensureVisible (which could move a viewport the user cannot reach).
Future<void> scrollPostUntilVisible(
  WidgetTester tester,
  Size viewport,
  bool Function() visible, {
  required String description,
  void Function()? checkFrame,
}) async {
  for (final forward in [true, false]) {
    for (var step = 0; step < 32 && !visible(); step++) {
      var moved = false;
      final scrollables = find.descendant(
        of: _room,
        matching: find.byWidgetPredicate((w) => w is Scrollable),
      );
      for (final element in scrollables.evaluate().toList().reversed) {
        final state = (element as StatefulElement).state as ScrollableState;
        if (!state.mounted) continue;
        final position = state.position;
        if (!position.hasContentDimensions ||
            position.axis == Axis.horizontal) {
          continue;
        }
        if (forward
            ? position.pixels >= position.maxScrollExtent
            : position.pixels <= position.minScrollExtent) {
          continue;
        }
        final region = tester
            .getRect(find.byElementPredicate((e) => e == element))
            .intersect(Offset.zero & viewport);
        if (region.height < 50 || region.width < 1) continue;
        final towardTop =
            forward == (position.axisDirection == AxisDirection.down);
        final before = position.pixels;
        final gesture = await tester.startGesture(region.center);
        try {
          for (var move = 0; move < 2; move++) {
            await gesture.moveBy(
              Offset(0, region.height * (towardTop ? -.35 : .35)),
            );
            await tester.pump();
            checkFrame?.call();
          }
        } finally {
          await gesture.up();
        }
        await tester.pumpAndSettle();
        checkFrame?.call();
        if (visible()) return;
        if (!state.mounted || (before - state.position.pixels).abs() > 1) {
          moved = true;
          break;
        }
      }
      if (!moved) break;
    }
  }
  expect(visible(), isTrue, reason: '$description is reachable by scrolling');
}

Finder _postBodyIn(Finder surface) => find.descendant(
  of: surface,
  matching: find.byWidgetPredicate(
    (w) => w is RichText && w.text.toPlainText().endsWith(_lastLine),
  ),
);

bool _lastLineVisible(WidgetTester tester) {
  for (final element in _postBodyIn(_room).evaluate()) {
    final paragraph = element.renderObject! as RenderParagraph;
    final length = paragraph.text.toPlainText().length;
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(
        baseOffset: length - _lastLine.length,
        extentOffset: length,
      ),
    );
    if (boxes.isEmpty) continue;
    final visible = boxes.every((box) {
      final rect = box.toRect().shift(paragraph.localToGlobal(Offset.zero));
      return rectContains(Offset.zero & shortPostViewport, rect) &&
          [
            rect.centerLeft + const Offset(1, 0),
            rect.centerRight - const Offset(1, 0),
          ].every(
            (point) => tester
                .hitTestOnBinding(point)
                .path
                .any(
                  (entry) => entry.target == paragraph,
                ),
          );
    });
    if (visible) return true;
  }
  return false;
}

Future<void> expectPostReadableWithReplyVisible(WidgetTester tester) async {
  void checkReply() => expectPostReplyVisible(tester, shortPostViewport);
  checkReply();
  final collapsed = _collapsedHeader;
  if (collapsed.evaluate().isNotEmpty) {
    await tester.tap(collapsed);
    await tester.pumpAndSettle();
    checkReply();
  }
  await scrollPostUntilVisible(
    tester,
    shortPostViewport,
    () => _lastLineVisible(tester),
    description: 'the last line of the Post',
    checkFrame: checkReply,
  );
  final l10n = L10n.of(tester.element(_room))!;
  final people = find.text(l10n.postRootPeopleCanForward(1));
  await scrollPostUntilVisible(
    tester,
    shortPostViewport,
    () => fullyVisible(tester, people, shortPostViewport),
    description: 'the people row',
    checkFrame: checkReply,
  );
  checkReply();
}
