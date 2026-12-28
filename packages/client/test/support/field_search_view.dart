// Reads the results of the Field search the way a person sees them.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';

import 'statement_copy.dart';

const fieldSearchRowPrefix = 'constellation.field_search.';

final _rowKey = RegExp(
  '^${RegExp.escape(fieldSearchRowPrefix)}(?:person|request|post)\\.(.+)\$',
);

/// Every result row in the tree, also one that is not drawn.
final anySearchRow = find.byWidgetPredicate(
  (widget) => switch (widget.key) {
    ValueKey<String>(:final value) => _rowKey.hasMatch(value),
    _ => false,
  },
  description: 'a search result',
);

/// Group headers and row IDs of the search view, from top to bottom. Home's
/// own navigation has destinations of the same names.
List<String> searchOutline() {
  const headers = {'People', 'Closest statements', 'Requests', 'Posts'};
  String? entryOf(Widget widget) => switch (widget) {
    Widget(key: ValueKey<String>(:final value)) =>
      _rowKey.firstMatch(value)?.group(1),
    RichText(:final text) when headers.contains(text.toPlainText()) =>
      text.toPlainText(),
    _ => null,
  };

  // Asking an element for its route makes it depend on that route, so only
  // the entries are asked.
  final entries = find.byWidgetPredicate((widget) => entryOf(widget) != null);
  // On a wide window the map stays beside the results, with layer switches of
  // the same names.
  ScrollableState? listOf(Element element) =>
      element.findAncestorStateOfType<ScrollableState>();
  final rows = anySearchRow.evaluate();
  final found = [
    for (final element in onTopRoute(entries).evaluate())
      if (element.findAncestorWidgetOfExactType<HomeBottomNavigationBar>() ==
              null &&
          element.findAncestorWidgetOfExactType<NavigationRail>() == null &&
          (rows.isEmpty || listOf(element) == listOf(rows.first)))
        (
          (element.renderObject! as RenderBox).localToGlobal(Offset.zero).dy,
          entryOf(element.widget)!,
        ),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final (_, entry) in found) entry];
}

/// The texts inside [row], in tree order, without icons.
List<String> textsWithin(Finder row) => [
  for (final element
      in find.descendant(of: row, matching: find.byType(RichText)).evaluate())
    if ((element.widget as RichText).text.toPlainText(
          includePlaceholders: false,
        )
        case final text when RegExp(r'\p{L}', unicode: true).hasMatch(text))
      text,
];

/// The parts of [quote] in [row] that are drawn unlike its first letter.
List<String> emphasizedParts(WidgetTester tester, Finder row, String quote) {
  final paragraph = find.descendant(
    of: row,
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is RichText && widget.text.toPlainText().contains(quote),
      description: 'the original words "$quote"',
    ),
  );
  expect(paragraph, findsOneWidget);
  final styles = <TextStyle>[];
  void collect(InlineSpan span, TextStyle inherited) {
    final style = inherited.merge(span.style);
    if (span is TextSpan) {
      styles.addAll(List.filled(span.text?.length ?? 0, style));
      for (final child in span.children ?? const <InlineSpan>[]) {
        collect(child, style);
      }
    } else {
      styles.add(style);
    }
  }

  final text = tester.widget<RichText>(paragraph).text;
  collect(text, const TextStyle());
  final start = text.toPlainText().indexOf(quote);
  final parts = <String>[];
  var from = -1;
  for (var i = 0; i <= quote.length; i++) {
    final marked = i < quote.length && styles[start + i] != styles[start];
    if (marked && from < 0) from = i;
    if (!marked && from >= 0) {
      parts.add(quote.substring(from, i));
      from = -1;
    }
  }
  return parts;
}
