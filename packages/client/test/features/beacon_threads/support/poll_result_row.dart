// Handles on one option row of a poll's results. The bar is read from the
// painted pixels, so these do not depend on which widget draws it.

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_poll_card.dart';
import 'package:tentura/ui/widget/self_aware_profile_avatar.dart';

/// Icons of the old state markers, which results must not use.
const kStateIcons = <IconData>[
  Icons.radio_button_checked,
  Icons.radio_button_checked_rounded,
  Icons.radio_button_checked_outlined,
  Icons.radio_button_unchecked,
  Icons.radio_button_unchecked_rounded,
  Icons.radio_button_off,
  Icons.radio_button_on,
  Icons.check_box,
  Icons.check_box_rounded,
  Icons.check_box_outlined,
  Icons.check_box_outline_blank,
  Icons.check_box_outline_blank_rounded,
  Icons.bar_chart,
  Icons.bar_chart_rounded,
  Icons.bar_chart_outlined,
];

/// The icons marking [option]'s row: whatever stands between it and the next
/// of [options] (or the total under the list), apart from the old state
/// markers and voter avatars. In results only the own-choice check is left,
/// whichever check glyph it is.
List<Icon> iconsInRow(
  WidgetTester tester,
  List<String> options,
  String option,
) {
  final top = tester.getRect(find.text(option)).top - 6;
  final index = options.indexOf(option);
  final double bottom;
  if (index + 1 < options.length) {
    bottom = tester.getRect(find.text(options[index + 1])).top - 6;
  } else {
    final total = find.textContaining(RegExp('[Vv]otes?|голос'));
    bottom = total.evaluate().isEmpty
        ? tester.getRect(find.byType(RoomPollCard)).bottom
        : tester.getRect(total.first).top;
  }
  final icons = find.descendant(
    of: find.byType(RoomPollCard),
    matching: find.byWidgetPredicate(
      (widget) => widget is Icon && !kStateIcons.contains(widget.icon),
    ),
  );
  final found = <Icon>[];
  for (var i = 0; i < icons.evaluate().length; i++) {
    final icon = icons.at(i);
    final y = tester.getCenter(icon).dy;
    final inAvatar =
        tester.element(icon).findAncestorWidgetOfExactType<SelfAwareAvatar>() !=
        null;
    if (y >= top && y < bottom && !inAvatar) {
      found.add(tester.widget<Icon>(icon));
    }
  }
  return found;
}

/// Number of check marks in [option]'s row.
int checksInRow(WidgetTester tester, List<String> options, String option) =>
    iconsInRow(tester, options, option).length;

/// The bar painted under an option's text.
class ResultBar {
  ResultBar({
    required this.left,
    required this.right,
    required this.top,
    required this.thickness,
    required this.runs,
    required this.holes,
    required this.strays,
    required this.roundedLeft,
    required this.roundedRight,
  });

  final double left;
  final double right;
  final double top;
  final int thickness;

  /// Colour runs along the middle of the bar, left to right.
  final List<({int color, int start})> runs;

  /// Unpainted pixels between the two ends.
  final int holes;

  /// Pixels along the middle that are neither fill nor track (dividers,
  /// markers).
  final int strays;
  final bool roundedLeft;
  final bool roundedRight;

  double get width => right - left + 1;

  /// Filled share of the track, given the colour of the unfilled track.
  double fraction(int trackColor) {
    if (runs.length == 1) return runs.single.color == trackColor ? 0 : 1;
    return (runs[1].start - left) / width;
  }
}

int _distance(int a, int b) {
  var sum = 0;
  for (var shift = 0; shift < 32; shift += 8) {
    sum += (((a >> shift) & 0xff) - ((b >> shift) & 0xff)).abs();
  }
  return sum;
}

/// Reads the bar below [option] from the current frame, without pumping.
/// Returns null when no bar is painted there.
Future<ResultBar?> readResultBar(WidgetTester tester, String option) async {
  final textFinder = find.text(option);
  final text = tester.getRect(textFinder);
  final card = tester.getRect(find.byType(RoomPollCard));
  var node = tester.renderObject(textFinder);
  while (node is! RenderRepaintBoundary) {
    node = node.parent!;
  }
  final boundary = node;
  final origin = boundary.localToGlobal(Offset.zero);
  late ByteData bytes;
  late int width;
  late int height;
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    bytes = (await image.toByteData())!;
    width = image.width;
    height = image.height;
    image.dispose();
  });
  int pixel(int x, int y) => bytes.getUint32((y * width + x) * 4);

  final x0 = (card.left - origin.dx).ceil() + 3;
  final x1 = (card.right - origin.dx).floor() - 3;
  final reference = (text.top - origin.dy).floor() - 1;
  final first = (text.bottom - origin.dy).ceil();

  List<int> painted(int y) => [
    for (var x = x0; x <= x1; x++)
      if (pixel(x, y) != pixel(x, reference)) x,
  ];

  final block = <int>[];
  for (var y = first; y < first + 32 && y < height; y++) {
    if (painted(y).length >= (x1 - x0) * 0.5) {
      block.add(y);
    } else if (block.isNotEmpty) {
      break;
    }
  }
  if (block.isEmpty) return null;

  final mid = block[block.length ~/ 2];
  // The bar is the longest painted stretch with what lies a few pixels from
  // it (a gap would be a hole). Anything farther off, such as an icon beside
  // the bar or the corners of a row highlight, is not part of it.
  final all = painted(mid);
  final parts = <List<int>>[];
  var from = 0;
  for (var i = 1; i <= all.length; i++) {
    if (i == all.length || all[i] != all[i - 1] + 1) {
      if (i - from >= 4) parts.add(all.sublist(from, i));
      from = i;
    }
  }
  var lo = 0;
  for (var i = 1; i < parts.length; i++) {
    if (parts[i].length > parts[lo].length) lo = i;
  }
  var hi = lo;
  while (lo > 0 && parts[lo].first - parts[lo - 1].last <= 6) {
    lo--;
  }
  while (hi + 1 < parts.length && parts[hi + 1].first - parts[hi].last <= 6) {
    hi++;
  }
  final xs = [for (var i = lo; i <= hi; i++) ...parts[i]];
  // The rounded corner of the viewer's own (tinted) row can touch the end of
  // the bar; those few pixels belong to the row.
  for (var i = 0; i < 4; i++) {
    if (_distance(pixel(xs.last, mid), pixel(xs.last - 4, mid)) <= 8) break;
    xs.removeLast();
  }
  final left = xs.first;
  final right = xs.last;

  final runs = <({int color, int start})>[];
  var start = left;
  for (var x = left + 1; x <= right + 1; x++) {
    if (x > right || pixel(x, mid) != pixel(start, mid)) {
      // Shorter runs are anti-aliasing between two colours.
      if (x - start >= 3 &&
          (runs.isEmpty || runs.last.color != pixel(start, mid))) {
        runs.add((color: pixel(start, mid), start: start));
      }
      start = x;
    }
  }

  var strays = 0;
  for (var x = left + 4; x <= right - 4; x++) {
    if (runs.length > 1 && (x - runs[1].start).abs() <= 2) continue;
    final run = runs.lastWhere((r) => r.start <= x, orElse: () => runs.first);
    if (pixel(x, mid) != run.color) strays++;
  }

  bool rounded(int end, int inner) =>
      _distance(pixel(end, block.first), pixel(inner, block.first)) >
      _distance(pixel(end, mid), pixel(inner, mid)) + 8;

  return ResultBar(
    left: left + origin.dx,
    right: right + origin.dx,
    top: block.first + origin.dy,
    thickness: block.length,
    runs: [
      for (final run in runs)
        (color: run.color, start: run.start + origin.dx.round()),
    ],
    holes: right - left + 1 - xs.length,
    strays: strays,
    roundedLeft: rounded(left, left + 10),
    roundedRight: rounded(right, right - 10),
  );
}

/// Finds the result row's background starting at its visible option label.
Finder resultBackground(WidgetTester tester, Finder option) {
  expect(option, findsOneWidget);
  DecoratedBox? background;
  tester.element(option).visitAncestorElements((element) {
    final widget = element.widget;
    if (widget is RoomPollCard) return false;
    if (widget is DecoratedBox &&
        widget.position == DecorationPosition.background &&
        widget.decoration is BoxDecoration) {
      background = widget;
      return false;
    }
    return true;
  });
  expect(
    background,
    isNotNull,
    reason: 'The option has a result row background',
  );
  return find.byWidget(background!);
}

BoxDecoration resultDecoration(WidgetTester tester, Finder background) =>
    tester.widget<DecoratedBox>(background).decoration as BoxDecoration;
