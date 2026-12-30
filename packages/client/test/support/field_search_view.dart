// Reads the results of the Field search the way a person sees them.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/constellation/ui/widget/constellation_field_search_results.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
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

/// The Field search and its person form, located by the copy and controls a
/// user interacts with. A sheet and its underlying search have separate inputs.
class AddPersonSearchView {
  AddPersonSearchView(this.tester, this.settle);

  final WidgetTester tester;
  final Future<void> Function() settle;

  static final pane = find.byKey(TestIds.key(TestIds.constellationFieldSearch));
  static final results = find.descendant(
    of: pane,
    matching: find.byType(ConstellationFieldSearchResults),
  );
  static final input = find.descendant(
    of: pane,
    matching: find.byType(EditableText),
  );

  L10n get copy => L10n.of(tester.element(pane))!;
  String get query => tester.widget<EditableText>(input).controller.text;
  Finder inResults(String text) =>
      find.descendant(of: results, matching: find.text(text));
  Finder get add => inResults(copy.personCreateEntry);
  Finder get invite => inResults(copy.constellationFieldSearchInvite);
  Finder get name {
    final label = copy.personCreateName;
    return onTopRoute(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == label,
        description: 'the new person Name field',
      ),
    );
  }

  String get nameText => tester.widget<TextField>(name).controller!.text;
  Finder get save => find.ancestor(
    of: onTopRoute(find.text(copy.personCreateAddToMap)),
    matching: find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
  );

  Future<void> openPerson(String prefill, {double? keyboardTop}) async {
    await reveal(add, keyboardTop: keyboardTop, lazyResults: true);
    await tester.tap(add.hitTestable());
    await settle();
    expect(pane, findsOneWidget, reason: 'Search stays behind the sheet');
    expect(onTopRoute(find.text(copy.personCreateTitle)), findsOneWidget);
    expect(nameText, prefill);
  }

  Future<void> discard() async {
    await press(onTopRoute(find.byTooltip(copy.buttonClose)));
    expect(find.text(copy.composerDiscardTitle), findsOneWidget);
    await press(onTopRoute(find.text(copy.composerDiscardConfirm)));
    expect(name, findsNothing);
  }

  Future<void> press(Finder target) async {
    await reveal(target);
    await tester.tap(target.hitTestable());
    await settle();
  }

  Future<void> reveal(
    Finder target, {
    double? keyboardTop,
    bool lazyResults = false,
  }) async {
    if (lazyResults && target.evaluate().isEmpty) {
      final scroll = find.descendant(
        of: results,
        matching: find.byType(Scrollable),
      );
      // A label at the end of a long results list can be built lazily.
      // Leave the final expectation to name the missing user-facing action.
      if (scroll.evaluate().length == 1) {
        final position = tester.state<ScrollableState>(scroll).position;
        for (
          var i = 0;
          i < 20 &&
              target.evaluate().isEmpty &&
              position.pixels < position.maxScrollExtent;
          i++
        ) {
          position.jumpTo(
            (position.pixels + 150).clamp(0, position.maxScrollExtent),
          );
          await tester.pump();
        }
      }
    }
    expect(target, findsOneWidget);
    await tester.ensureVisible(target);
    await settle();
    expect(target.hitTestable(), findsOneWidget);
    if (keyboardTop != null) {
      final control = find.ancestor(
        of: target,
        matching: find.byWidgetPredicate(
          (widget) => widget is ButtonStyleButton || widget is ListTile,
        ),
      );
      final bounds = tester.getRect(
        control.evaluate().length == 1 ? control : target,
      );
      expect(bounds.top, greaterThanOrEqualTo(0));
      expect(bounds.bottom, lessThanOrEqualTo(keyboardTop));
    }
  }
}

Finder phantomSearchRow(String id) =>
    find.byKey(Key('${fieldSearchRowPrefix}phantom.$id'));

final phantomSearchRows = find.byWidgetPredicate(
  (widget) => switch (widget.key) {
    ValueKey<String>(:final value) => value.startsWith(
      '${fieldSearchRowPrefix}phantom.',
    ),
    _ => false,
  },
  description: 'a placeholder search result',
);
