import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/capability/ui/widget/network_person_card.dart';
import 'package:tentura/ui/widget/presence_avatar.dart';

Finder _peopleSectionHeader(String label) => find.byWidgetPredicate(
  (widget) => widget is TenturaSectionHeader && widget.label == label,
  description: 'People section header "$label"',
);

Finder peopleSectionText(String label) => find.textContaining(
  RegExp('^${RegExp.escape(label)}\$', caseSensitive: false),
);

Finder expectPeopleSectionHeader(
  WidgetTester tester,
  String label,
  int count,
) {
  final header = _peopleSectionHeader(label);
  expect(header, findsOneWidget);
  final widget = tester.widget<TenturaSectionHeader>(header);
  expect(widget.count, count);
  expect(widget.attentionCount, isFalse);
  expect(
    find.descendant(of: header, matching: peopleSectionText(label)),
    findsOneWidget,
  );
  final badge = find.descendant(
    of: header,
    matching: find.byType(TenturaCountBadge),
  );
  expect(badge, findsOneWidget);
  expect(
    find.descendant(of: badge, matching: find.text('$count')),
    findsOneWidget,
  );
  return header;
}

Finder accountRow(String name) => find.ancestor(
  of: find.text(name),
  matching: find.byType(NetworkPersonCard),
);

/// The row's title and context copy, excluding avatar initials and icon glyphs.
List<String> personRowCopy(Finder row) => find
    .descendant(of: row, matching: find.byType(RichText))
    .evaluate()
    .where(
      (element) =>
          element.findAncestorWidgetOfExactType<PresenceAvatar>() == null &&
          element.findAncestorWidgetOfExactType<Icon>() == null,
    )
    .map((element) => (element.widget as RichText).text.toPlainText())
    .toList();

/// Returns the one shared card after checking membership and row dividers.
Finder expectPeopleSectionCard(WidgetTester tester, List<Finder> rows) {
  final cards = find.byType(TenturaTechCard);
  final firstCard = find.ancestor(of: rows.first, matching: cards);
  expect(firstCard, findsOneWidget);
  final card = find.byWidget(tester.widget<TenturaTechCard>(firstCard));
  for (final row in rows) {
    expect(row, findsOneWidget);
    expect(find.ancestor(of: row, matching: cards), findsOneWidget);
    expect(find.descendant(of: card, matching: row), findsOneWidget);
  }
  expect(
    find.descendant(of: card, matching: find.byType(Divider)),
    findsNWidgets(rows.length - 1),
  );
  return card;
}

/// Checks both section order and that each header precedes its own card.
void expectPeopleVerticalOrder(WidgetTester tester, List<Finder> items) {
  for (var i = 1; i < items.length; i++) {
    expect(
      tester.getBottomLeft(items[i - 1]).dy,
      lessThanOrEqualTo(tester.getTopLeft(items[i]).dy),
      reason: '${items[i - 1]} should be above ${items[i]}',
    );
  }
}

/// Compare the full list of row IDs, not a set: a duplicate must fail.
void expectUniqueAccountRows(WidgetTester tester, List<String> expectedIds) {
  final renderedIds = tester
      .widgetList<NetworkPersonCard>(find.byType(NetworkPersonCard))
      .map((row) => row.profile.id);
  expect(renderedIds, unorderedEquals(expectedIds));
}
