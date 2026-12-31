import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/forward/ui/widget/forward_bottom_composer.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_picker.dart';
import 'package:tentura/features/forward/ui/widget/forward_tag_picker.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import 'forward_screen_wire_harness.dart';

const recipientLongName = 'Александра Константиновна';
const recipientTag = 'Соседи';
final _ru = lookupL10n(const Locale('ru'));
final _send = find.byKey(TestIds.key(TestIds.forwardSubmit));
final _clear = find.byKey(TestIds.key(TestIds.forwardClearSelection));
final recipientTags = find.byKey(ForwardTagsButton.buttonKey);
final _picker = find.byType(ForwardRecipientPicker);
final _list = find.descendant(
  of: _picker,
  matching: find.byType(CustomScrollView),
);

String phoneRecipientId(int i) => 'Uphone${i.toString().padLeft(7, '0')}';

ForwardScreenWire recipientPhoneWire() => ForwardScreenWire(
  people: [
    for (var i = 0; i < 24; i++)
      wireForwardPerson(
        phoneRecipientId(i),
        i == 0 ? recipientLongName : 'Сосед ${i + 1}',
        score: 100.0 - i,
      ),
  ],
)..tags[recipientTag] = [for (var i = 0; i < 18; i++) phoneRecipientId(i)];

bool _contains(Rect outer, Rect inner) =>
    outer.inflate(0.01).contains(inner.topLeft) &&
    outer.inflate(0.01).contains(inner.bottomRight);

bool recipientRowIsWhole(WidgetTester tester, Finder row, Finder footer) {
  if (row.evaluate().isEmpty) return false;
  final bounds = tester.getRect(row);
  return _contains(tester.getRect(_list), bounds) &&
      (footer.evaluate().isEmpty ||
          bounds.bottom <= tester.getTopLeft(footer).dy + 0.01) &&
      [-1, 1].every(
        (side) => row
            .hitTestable(
              at: Alignment(0, side * (1 - 1 / bounds.height)),
            )
            .evaluate()
            .isNotEmpty,
      );
}

/// Count glyphs in the rendered prefix, not characters present in the widget
/// or its semantic label: neither of those indicates what survived ellipsis.
int _visibleNamePrefix(WidgetTester tester, Finder row) {
  final name = find.descendant(
    of: row,
    matching: find.textContaining(
      recipientLongName.split(' ').first,
      findRichText: true,
    ),
  );
  expect(name, findsOneWidget);
  final paragraph = tester.renderObject<RenderParagraph>(name);
  final text = paragraph.text.toPlainText();
  final bounds = (Offset.zero & paragraph.size).intersect(
    tester
        .getRect(row)
        .intersect(tester.getRect(_list))
        .shift(
          -paragraph.localToGlobal(Offset.zero),
        ),
  );
  for (var i = 0; i < recipientLongName.length; i++) {
    if (i >= text.length || text[i] != recipientLongName[i]) return i;
    if (recipientLongName[i] == ' ') continue; // May wrap at a space.
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: i, extentOffset: i + 1),
    );
    if (boxes.isEmpty || boxes.any((b) => !_contains(bounds, b.toRect()))) {
      return i;
    }
  }
  return recipientLongName.length;
}

/// Check the actual hit-test path, not the painted icon or outer padding.
void expectRecipientTouchTarget(
  WidgetTester tester,
  Finder control, {
  required String label,
}) {
  expect(control, findsOneWidget, reason: label);
  final size = tester.getSize(control);
  expect(
    size.shortestSide,
    greaterThanOrEqualTo(kMinInteractiveDimension),
    reason: label,
  );
  // One dp inside the four sides of a centered 48 dp target. This checks
  // the touch margin without requiring the ink to fill a 48 dp square.
  for (final (x, y) in [(0, -23), (0, 23), (-23, 0), (23, 0)]) {
    expect(
      control.hitTestable(
        at: Alignment(2 * x / size.width, 2 * y / size.height),
      ),
      findsOneWidget,
      reason: '$label must accept pointer hits $x,$y dp from its center',
    );
  }
}

Future<void> tapRecipientTargetEdge(WidgetTester tester, Finder control) =>
    tester.tapAt(tester.getCenter(control) - const Offset(0, 23));

Future<void> revealWholeRecipient(WidgetTester tester, Finder row) async {
  await revealInForwardList(tester, row);
  // A list can have a pinned search bar inside its viewport. Align in the
  // middle so "reveal" doesn't leave the leading edge behind the search.
  await Scrollable.ensureVisible(tester.element(row), alignment: 0.5);
  await tester.pumpAndSettle();
}

Future<void> checkRecipientAtCount(
  WidgetTester tester, {
  required int count,
  required String firstId,
  required String lastId,
  required bool measureName,
  required bool Function(String) isSelected,
  Finder? footer,
}) async {
  final bar = footer ?? find.byType(ForwardBottomComposer);
  await rewindForwardList(tester);
  final first = forwardRow(firstId);
  final last = forwardRow(lastId);
  await revealWholeRecipient(tester, first);
  expect(
    recipientRowIsWhole(tester, first, bar),
    isTrue,
    reason: '$count picked: first row',
  );
  if (measureName) {
    expect(recipientLongName.length, 25);
    expect(
      _visibleNamePrefix(tester, first),
      greaterThanOrEqualTo(20),
      reason: '$count picked: first recipient name',
    );
  }
  final check = forwardCheckbox(firstId);
  expectRecipientTouchTarget(
    tester,
    check,
    label: '$count picked: first checkbox',
  );
  expectRecipientTouchTarget(
    tester,
    find.byKey(TestIds.key(TestIds.forwardRecipientDetails(firstId))),
    label: '$count picked: first avatar',
  );
  final before = isSelected(firstId);
  await tapRecipientTargetEdge(tester, check);
  await tester.pumpAndSettle();
  expect(
    isSelected(firstId),
    !before,
    reason: 'touch margin toggles the first recipient',
  );
  await revealWholeRecipient(tester, first);
  await tapRecipientTargetEdge(tester, check);
  await tester.pumpAndSettle();
  expect(isSelected(firstId), before, reason: 'touch margin toggles it back');

  await revealWholeRecipient(tester, last);
  expect(
    recipientRowIsWhole(tester, last, bar),
    isTrue,
    reason: '$count picked: last row above the footer',
  );
}

/// Pick six through the visible UI, then filter out only the tail of the list.
/// Because the current row still matches, the user should keep their place.
Future<void> checkTaggedPhoneRecipientJourney(
  WidgetTester tester, {
  required bool measureName,
  required Set<String> Function() selected,
}) async {
  final footer = find.byType(ForwardBottomComposer);
  for (final count in [0, 6]) {
    expect(selected(), {for (var i = 0; i < count; i++) phoneRecipientId(i)});
    if (count > 0) {
      expectRecipientTouchTarget(
        tester,
        _send,
        label: 'continue with six',
      );
      expectRecipientTouchTarget(
        tester,
        _clear,
        label: 'clear selection',
      );
    }
    await checkRecipientAtCount(
      tester,
      count: count,
      firstId: phoneRecipientId(0),
      lastId: phoneRecipientId(23),
      measureName: measureName,
      isSelected: (id) => selected().contains(id),
    );
    if (count == 0) {
      await rewindForwardList(tester);
      for (var i = 0; i < 6; i++) {
        final row = forwardRow(phoneRecipientId(i));
        await revealWholeRecipient(tester, row);
        await tester.tap(forwardCheckbox(phoneRecipientId(i)));
        await tester.pumpAndSettle();
      }
    }
  }
  await rewindForwardList(tester);
  final targetId = phoneRecipientId(8);
  final target = forwardRow(targetId);
  await revealWholeRecipient(tester, target);
  expect(recipientRowIsWhole(tester, target, footer), isTrue);
  var y = tester.getTopLeft(target).dy;
  final jumps = <String>[];
  void sample(String action) {
    if (!recipientRowIsWhole(tester, target, footer)) {
      jumps.add('$action: the row is no longer fully visible');
    } else {
      final delta = tester.getTopLeft(target).dy - y;
      if (delta.abs() > 1) jumps.add('$action: the row moved by $delta dp');
    }
  }

  // Toggle without changing which people match, allowing neither a reflow
  // during the transition nor a jump once it has settled.
  await tester.tap(forwardCheckbox(targetId));
  for (final ms in [0, 70, 200]) {
    await tester.pump(Duration(milliseconds: ms));
    sample('picking at +$ms ms');
  }
  await tester.pumpAndSettle();
  expect(selected(), contains(targetId));
  sample('after picking');
  await tester.tap(forwardCheckbox(targetId));
  await tester.pumpAndSettle();
  expect(selected(), isNot(contains(targetId)));
  sample('after unpicking');

  expectRecipientTouchTarget(
    tester,
    find.descendant(of: _picker, matching: find.byType(TextField)),
    label: 'search recipients',
  );
  expectRecipientTouchTarget(tester, recipientTags, label: 'open tags');
  await tapRecipientTargetEdge(tester, recipientTags);
  await tester.pumpAndSettle();
  final done = find.byKey(ForwardTagsDialogKeys.done);
  expectRecipientTouchTarget(tester, done, label: 'apply tags');
  await tester.tap(
    find.byKey(const ValueKey('forward-tag-chip-T-$recipientTag')),
  );
  await tester.pumpAndSettle();
  await tapRecipientTargetEdge(tester, done);
  await tester.pumpAndSettle();
  expect(done, findsNothing);
  expect(
    find.text(_ru.peopleTagsFilterButtonActive(1)),
    findsOneWidget,
  );
  sample('after filtering');
  expect(
    await forwardListed(tester),
    unorderedEquals([for (var i = 0; i < 18; i++) phoneRecipientId(i)]),
  );
  // Recover the same row for the reverse transition even on a broken build.
  await rewindForwardList(tester);
  await revealWholeRecipient(tester, target);
  expect(recipientRowIsWhole(tester, target, footer), isTrue);
  y = tester.getTopLeft(target).dy;
  expectRecipientTouchTarget(
    tester,
    recipientTags,
    label: 'reopen active tags',
  );
  await tapRecipientTargetEdge(tester, recipientTags);
  await tester.pumpAndSettle();
  await tester.tap(
    find.byKey(const ValueKey('forward-tag-chip-T-$recipientTag')),
  );
  await tester.pumpAndSettle();
  await tapRecipientTargetEdge(tester, done);
  await tester.pumpAndSettle();
  expect(done, findsNothing);
  expect(find.text(_ru.peopleTagsFilterButton), findsOneWidget);
  sample('after clearing filter');
  expect(
    await forwardListed(tester),
    unorderedEquals([for (var i = 0; i < 24; i++) phoneRecipientId(i)]),
  );
  expect(selected(), {for (var i = 0; i < 6; i++) phoneRecipientId(i)});
  expect(tester.takeException(), isNull);
  expect(jumps, isEmpty);
}
