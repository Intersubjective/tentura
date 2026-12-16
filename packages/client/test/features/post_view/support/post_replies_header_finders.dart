import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/post_view/ui/screen/post_view_screen.dart';

Finder get postRepliesHeader => find.descendant(
  of: find.byType(PostViewScreen),
  matching: find.byKey(const Key('PostRoom.RepliesHeader')),
);

Finder get postRepliesBadge => find.descendant(
  of: postRepliesHeader,
  matching: find.byType(TenturaCountBadge),
);

void expectPostRepliesHeader(
  WidgetTester tester, {
  required String title,
  required int replyCount,
}) {
  expect(postRepliesHeader, findsOneWidget);
  final heading = find.descendant(
    of: postRepliesHeader,
    matching: find.byType(TenturaSectionHeader),
    matchRoot: true,
  );
  expect(heading, findsOneWidget);
  expect(tester.widget<TenturaSectionHeader>(heading).label, title);
  expect(
    find
        .descendant(
          of: heading,
          matching: find.textContaining(
            RegExp('^$title\$', caseSensitive: false),
          ),
        )
        .hitTestable(),
    findsOneWidget,
  );
  if (replyCount == 0) {
    expect(postRepliesBadge, findsNothing);
    return;
  }
  expect(postRepliesBadge, findsOneWidget);
  expect(tester.widget<TenturaCountBadge>(postRepliesBadge).count, replyCount);
  expect(
    find
        .descendant(of: postRepliesBadge, matching: find.text('$replyCount'))
        .hitTestable(),
    findsOneWidget,
  );
  final paint = tester.widget<DecoratedBox>(
    find.descendant(of: postRepliesBadge, matching: find.byType(DecoratedBox)),
  );
  final fill = (paint.decoration as BoxDecoration).color;
  final tt = tester.element(postRepliesBadge).tt;
  expect(fill, tt.neutralCounter);
  expect(fill, isNot(tt.attentionContainer));
}

void expectBorderlessPostDatePill(WidgetTester tester, Finder day) {
  final pill = tester.widget<DecoratedBox>(
    find.descendant(of: day, matching: find.byType(DecoratedBox)),
  );
  switch (pill.decoration) {
    case BoxDecoration(:final border):
      expect(border, isNull, reason: 'The date pill must not have a border');
    case ShapeDecoration(shape: OutlinedBorder(:final side)):
      expect(
        side,
        BorderSide.none,
        reason: 'The date pill must not have an outline',
      );
    default:
      fail('Cannot verify the date pill border: ${pill.decoration}');
  }
}
