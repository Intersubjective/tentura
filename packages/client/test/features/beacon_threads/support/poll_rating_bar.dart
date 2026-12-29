// Handles on the 1-5 rating bar of a range poll, shared by widget and browser
// tests.
//
// Contract with the card:
// - every variant has one rating bar widget, keyed
//   `ValueKey('poll-rating-bar-<variantId>')`, in the voting and in the
//   result state; the five equal segments span its whole width;
// - while the viewer can rate, each segment is a semantics button named
//   «<variant>, <value> из 5» / "<variant>, <value> of 5";

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

Finder ratingBar(String variantId) =>
    find.byKey(ValueKey('poll-rating-bar-$variantId'));

/// The segment button by its spoken name (needs semantics enabled).
Finder ratingSegment(String variant, int value, {String of = 'из'}) =>
    find.bySemanticsLabel('$variant, $value $of 5');

/// Each option explains its own two endpoints, not just the poll as a whole.
void expectRatingCaptions(
  WidgetTester tester, {
  required List<(String id, String label)> options,
  required String against,
  required String stronglyFor,
}) {
  final low = find.text(against, findRichText: true);
  final high = find.text(stronglyFor, findRichText: true);
  expect(low, findsNWidgets(options.length));
  expect(high, findsNWidgets(options.length));

  for (var i = 0; i < options.length; i++) {
    final (id, label) = options[i];
    final firstDigit = tester.getRect(
      find.descendant(of: ratingBar(id), matching: find.text('1')),
    );
    final lastDigit = tester.getRect(
      find.descendant(of: ratingBar(id), matching: find.text('5')),
    );
    final lowRect = tester.getRect(low.at(i));
    final highRect = tester.getRect(high.at(i));
    expect(lowRect.overlaps(highRect), isFalse, reason: label);
    expect(lowRect.center.dx, lessThan(highRect.center.dx), reason: label);
    for (final (caption, digit) in [
      (lowRect, firstDigit),
      (highRect, lastDigit),
    ]) {
      expect(caption.top, greaterThanOrEqualTo(digit.bottom), reason: label);
      if (i + 1 < options.length) {
        final nextLabel = tester.getRect(find.text(options[i + 1].$2));
        expect(caption.bottom, lessThanOrEqualTo(nextLabel.top), reason: label);
      }
      expect(caption.left, greaterThanOrEqualTo(0), reason: label);
      expect(
        caption.right,
        lessThanOrEqualTo(tester.getSize(find.byType(Scaffold)).width),
        reason: label,
      );
    }
  }
  expect(tester.takeException(), isNull);
}

/// The values of [variant]'s segments that are announced as selected.
List<int> selectedRatings(
  WidgetTester tester,
  String variant, {
  String of = 'из',
}) => [
  for (var value = 1; value <= 5; value++)
    if (tester
            .getSemantics(ratingSegment(variant, value, of: of))
            .getSemanticsData()
            .flagsCollection
            .isSelected ==
        ui.Tristate.isTrue)
      value,
];

/// The text at the end of the row that names [variant].
String variantRowEnd(WidgetTester tester, String variant) {
  final name = tester.getRect(find.text(variant));
  final trailing = <(double, String)>[];
  for (final element in find.byType(Text).evaluate()) {
    final box = element.renderObject! as RenderBox;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    if (rect.center.dy > name.top - 4 &&
        rect.center.dy < name.bottom + 4 &&
        rect.left >= name.right - 1) {
      trailing.add((rect.right, (element.widget as Text).data ?? ''));
    }
  }
  if (trailing.isEmpty) return '';
  trailing.sort((a, b) => a.$1.compareTo(b.$1));
  return trailing.last.$2;
}

const ratingShotKey = ValueKey('rating-shot');

/// What is painted inside the [ratingShotKey] repaint boundary.
class RatingShot {
  RatingShot(this._bytes, this._width, this._origin);

  final ByteData _bytes;
  final int _width;
  final Offset _origin;

  static Future<RatingShot> take(WidgetTester tester) async {
    await tester.pumpAndSettle();
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(ratingShotKey),
    );
    final shot = await tester.runAsync(() async {
      final image = await boundary.toImage();
      final bytes = (await image.toByteData())!;
      final width = image.width;
      image.dispose();
      return RatingShot(bytes, width, boundary.localToGlobal(Offset.zero));
    });
    return shot!;
  }

  /// Pixels of the horizontal slice [from]..[to] (fractions) of the given
  /// segment rectangle.
  List<int> pixels(Rect rect, {double from = 0.04, double to = 0.96}) {
    final left = (rect.left - _origin.dx + rect.width * from).round();
    final count = (rect.width * (to - from)).floor();
    final top = (rect.top - _origin.dy).round();
    return [
      for (var y = top; y < top + rect.height.floor(); y++)
        for (var x = left; x < left + count; x++)
          _bytes.getUint32((y * _width + x) * 4),
    ];
  }
}

/// The fifth of a bar rect that belongs to [value].
Rect barColumn(Rect bar, int value) => Rect.fromLTWH(
  bar.left + bar.width / 5 * (value - 1),
  bar.top,
  bar.width / 5,
  bar.height,
);

/// Share of pixels that differ between two crops.
double pixelDifference(List<int> a, List<int> b) {
  final length = a.length < b.length ? a.length : b.length;
  var differing = 0;
  for (var i = 0; i < length; i++) {
    if (a[i] != b[i]) differing++;
  }
  return differing / length;
}

/// Above this share two crops visibly differ.
const kVisiblyDifferent = 0.008;

/// Below this share two crops look the same.
const kSameLook = 0.003;
