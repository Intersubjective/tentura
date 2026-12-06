import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';

const _author = Profile(id: 'author', displayName: 'Alex');

void main() {
  testWidgets('the offline author star mirrors at the top-end corner', (
    tester,
  ) async {
    final stars = <TextDirection, Rect>{};
    for (final direction in TextDirection.values) {
      await _pumpAvatar(tester, direction, online: false);
      expect(find.byType(TenturaPresenceDot), findsNothing);
      final face = tester.getRect(find.byType(TenturaAvatar));
      final star = tester.getRect(find.byType(ProfileAuthorStarBadge));
      stars[direction] = star.shift(-face.center);
    }

    final ltr = stars[TextDirection.ltr]!;
    final rtl = stars[TextDirection.rtl]!;
    expect(
      [ltr.center.dy, rtl.center.dy, -ltr.center.dx, rtl.center.dx],
      everyElement(lessThan(0)),
      reason: 'The offline author star belongs above the centre at the end.',
    );
    _expectHorizontalMirror(ltr, rtl);
  });

  testWidgets('the online author shows separate mirrored corner markers', (
    tester,
  ) async {
    final dots = <TextDirection, Rect>{};
    final stars = <TextDirection, Rect>{};
    final overlaps = <TextDirection, bool>{};
    for (final direction in TextDirection.values) {
      await _pumpAvatar(tester, direction, online: true);
      final face = tester.getRect(find.byType(TenturaAvatar));
      final star = tester.getRect(find.byType(ProfileAuthorStarBadge));
      final dot = tester.getRect(find.byType(TenturaPresenceDot));
      dots[direction] = dot.shift(-face.center);
      stars[direction] = star.shift(-face.center);
      overlaps[direction] = star.overlaps(dot);
    }

    final ltrDot = dots[TextDirection.ltr]!;
    final rtlDot = dots[TextDirection.rtl]!;
    expect(
      [ltrDot.center.dy, rtlDot.center.dy, ltrDot.center.dx, -rtlDot.center.dx],
      everyElement(greaterThan(0)),
      reason: 'The presence dot belongs below the centre at the end.',
    );
    _expectHorizontalMirror(ltrDot, rtlDot);
    expect(
      overlaps.values,
      everyElement(isFalse),
      reason: 'Star and dot overlap.',
    );

    final ltrStar = stars[TextDirection.ltr]!;
    final rtlStar = stars[TextDirection.rtl]!;
    expect(
      [
        ltrStar.center.dy,
        rtlStar.center.dy,
        -ltrStar.center.dx,
        rtlStar.center.dx,
      ],
      everyElement(lessThan(0)),
      reason: 'The author star belongs above the centre at the end.',
    );
    _expectHorizontalMirror(ltrStar, rtlStar);
  });
}

Future<void> _pumpAvatar(
  WidgetTester tester,
  TextDirection direction, {
  required bool online,
}) => tester.pumpWidget(
  MaterialApp(
    theme: TenturaTheme.light(),
    home: Directionality(
      textDirection: direction,
      child: Center(
        child: TenturaAvatar.medium(
          profile: _author,
          showAuthorStar: true,
          isOnline: online,
        ),
      ),
    ),
  ),
);

void _expectHorizontalMirror(Rect ltr, Rect rtl) {
  expect(rtl.left, closeTo(-ltr.right, 0.01));
  expect(rtl.right, closeTo(-ltr.left, 0.01));
  expect(rtl.top, closeTo(ltr.top, 0.01));
  expect(rtl.bottom, closeTo(ltr.bottom, 0.01));
}
