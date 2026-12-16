import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/inbox/ui/widget/posts_tab_view.dart';

/// PostsTabView keys each list item by its post ID, including drafts.
Finder postFeedEntry(String id, {bool skipOffstage = true}) => find.descendant(
  of: find.byType(PostsTabView, skipOffstage: skipOffstage),
  matching: find.byKey(ValueKey(id), skipOffstage: skipOffstage),
  skipOffstage: skipOffstage,
);

Finder postFeedEntries() => find.descendant(
  of: find.byType(PostsTabView),
  matching: find.byElementPredicate((element) {
    if (element.widget.key is! ValueKey<String>) return false;
    // Ignore keys on controls and on nested widgets inside a card.
    var isListEntry = false;
    element.visitAncestorElements((ancestor) {
      if (ancestor.widget.key is ValueKey<String>) return false;
      if (ancestor.widget is SliverList) {
        isListEntry = true;
        return false;
      }
      return ancestor.widget is! PostsTabView;
    });
    return isListEntry;
  }),
);

/// The selected list entry is announced as selected in the desktop pane.
bool postFeedEntryIsSelected(Finder entry) {
  expect(entry, findsOneWidget);
  return find
      .descendant(
        of: entry,
        matching: find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.selected == true,
        ),
      )
      .evaluate()
      .isNotEmpty;
}
