import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/home/ui/screen/home_screen.dart';
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/features/my_work/ui/screen/my_work_screen.dart';

const smallRequestsPhone = Size(320, 568);
const alphabeticalRequestSort = 'А–Я';
const allRequestsScope = 'Все запросы';
const requestsFilterOptions = [
  'Сначала новые',
  'Сначала старые',
  alphabeticalRequestSort,
  'Без ограничения',
  'Созданы мной',
  allRequestsScope,
];

const _title = 'Фильтры и сортировка';
Finder get requestsFilterSheet => find.byType(BottomSheet);
Finder get networkOffer => find.text(
  'Приведите свою сеть в Тентуру',
  findRichText: true,
);
Finder get _bar => find.byType(HomeBottomNavigationBar);
Finder get _destinations => find.descendant(
  of: _bar,
  matching: find.byType(InkWell),
);

/// Only an empty Requests tab carries the offer, after its main action.
void expectRequestsHome(
  WidgetTester tester,
  Size phone, {
  required bool offered,
}) {
  expect(find.byType(HomeScreen), findsOneWidget);
  final screen = find.byType(MyWorkScreen);
  expect(screen, findsOneWidget);
  final context = tester.element(screen);
  expect(MediaQuery.sizeOf(context), phone);
  expect(Localizations.localeOf(context).languageCode, 'ru');
  expect(networkOffer, offered ? findsOneWidget : findsNothing);
  final bar = tester.widget<HomeBottomNavigationBar>(_bar);
  expect(bar.destinations, isNotEmpty);
  expect(_destinations.hitTestable(), findsNWidgets(bar.destinations.length));
  expect(tester.takeException(), isNull);
}

Future<void> openRequestsFilterSheet(WidgetTester tester) async {
  final filter = find.byTooltip(_title).hitTestable();
  expect(filter, findsOneWidget);
  await tapRequestsFilterControl(tester, filter);
  expect(requestsFilterSheet, findsOneWidget);
  expect(
    find.descendant(of: requestsFilterSheet, matching: find.text(_title)),
    findsOneWidget,
  );
}

Future<void> tapRequestsFilterControl(
  WidgetTester tester,
  Finder finder,
) async {
  expect(finder.hitTestable(), findsOneWidget);
  await tester.tap(finder);
  await _settle(tester);
}

/// Snapshot the open modal so the choice actions can run before asserting its
/// placement. In particular a working selection does not excuse a live bar.
({double bottom, int tappableDestinations}) requestsSheetPlacement(
  WidgetTester tester,
) => (
  bottom: tester.getRect(requestsFilterSheet).bottom,
  tappableDestinations: _destinations.hitTestable().evaluate().length,
);

/// Reveal a complete row with touch drags on the sheet itself when necessary.
/// Geometry alone is not enough: a row could be clipped or behind another
/// surface despite having an on-screen layout rectangle.
Future<Finder> revealRequestsFilterOption(
  WidgetTester tester,
  String label,
  Size phone, {
  double bottomInset = 0,
}) async {
  final row = find.ancestor(
    of: find.descendant(of: requestsFilterSheet, matching: find.text(label)),
    matching: find.byWidgetPredicate(
      (widget) => widget is RadioListTile<Object?>,
    ),
  );
  final usableScreen = Rect.fromLTWH(
    0,
    0,
    phone.width,
    phone.height - bottomInset,
  );
  bool isReachable() {
    if (row.evaluate().isEmpty) return false;
    final bounds = tester.getRect(row);
    if (!usableScreen.inflate(0.01).contains(bounds.topLeft) ||
        !usableScreen.inflate(0.01).contains(bounds.bottomRight)) {
      return false;
    }
    // Check near the top and bottom as well as at the centre, so a partially
    // clipped row with a tappable centre does not count as fully reachable.
    return [
      Alignment.center,
      const Alignment(0, -.99),
      const Alignment(0, .99),
    ].every((point) => row.hitTestable(at: point).evaluate().isNotEmpty);
  }

  final scrollingBody = find.descendant(
    of: requestsFilterSheet,
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is Scrollable &&
          axisDirectionToAxis(widget.axisDirection) == Axis.vertical,
    ),
  );
  for (var attempt = 0; attempt < 8 && !isReachable(); attempt++) {
    if (scrollingBody.evaluate().isEmpty) break;
    final viewport = tester.getRect(scrollingBody);
    final scrollUp =
        row.evaluate().isNotEmpty && tester.getRect(row).top < viewport.top;
    await tester.dragFrom(
      viewport.center,
      Offset(0, viewport.height / (scrollUp ? 3 : -3)),
    );
    await _settle(tester);
  }
  expect(row, findsOneWidget, reason: label);
  expect(
    isReachable(),
    isTrue,
    reason:
        'Whole "$label" row must be reachable inside $usableScreen; '
        'row bounds: ${tester.getRect(row)}',
  );
  expect(tester.takeException(), isNull, reason: label);
  return row;
}

Future<void> _settle(WidgetTester tester) async {
  // Includes the sheet transition and its post-close tap shield. Some shell
  // content may animate continuously, so avoid an unbounded pumpAndSettle.
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(tester.takeException(), isNull);
}
