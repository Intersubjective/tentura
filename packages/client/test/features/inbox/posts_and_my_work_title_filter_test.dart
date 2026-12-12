import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'posts_tab_wire_test_support.dart';

Finder _filterControl() => find.byWidgetPredicate(
  (w) => w is TenturaTopBarControl && w.icon == Icons.filter_list,
);

void _expectControlLabel(WidgetTester tester, Finder control, String label) {
  final widget = tester.widget<TenturaTopBarControl>(control);
  expect(widget.label, label);
  expect(
    widget.collapsed
        ? find.descendant(
            of: control,
            matching: find.byTooltip('${widget.tooltip}: $label'),
          )
        : find.descendant(of: control, matching: find.text(label)),
    findsOneWidget,
  );
}

void _expectSharedToolbarFilter(String pageTitle) {
  final bar = find.byType(TenturaTopBar);
  expect(
    find.descendant(of: bar, matching: find.text(pageTitle)),
    findsNothing,
  );
  final shared = find.descendant(
    of: bar,
    matching: find.byType(TenturaTitleFilterControls),
  );
  expect(shared, findsOneWidget);
  expect(
    find.descendant(of: shared, matching: _filterControl()),
    findsOneWidget,
  );
}

void main() {
  final l10n = lookupL10n(const Locale('ru'));
  for (final viewport in postsTabViewports) {
    testWidgets('Posts keeps the shared toolbar filter (${viewport.name})', (
      tester,
    ) async {
      await withPostsTab(
        tester,
        size: viewport.size,
        wire: PostsTabWire([]),
        body: (h) async {
          _expectSharedToolbarFilter(l10n.activityTabConversations);
          expect(_filterControl().hitTestable(), findsOneWidget);
          await pickPostsFilter(tester, current: 'Активные', next: 'Черновики');
          _expectControlLabel(tester, _filterControl(), 'Черновики');
        },
      );
    });
  }
}
