import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

Finder rootToolbar(Finder screen) =>
    find.descendant(of: screen, matching: find.byType(TenturaTopBar));

Finder verticalRootScroll(Finder screen) => find.descendant(
  of: screen,
  matching: find.byWidgetPredicate(
    (widget) =>
        widget is Scrollable && widget.axisDirection == AxisDirection.down,
  ),
);

Finder titleIn(Finder parent, String title) =>
    find.descendant(of: parent, matching: find.text(title));

void useTitleTestViewport(WidgetTester tester, Size size, double scale) {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

bool titleFits(WidgetTester tester, Finder title, Rect bounds) {
  final paragraph = tester.renderObject<RenderParagraph>(title);
  final painter = TextPainter(
    text: paragraph.text,
    textDirection: paragraph.textDirection,
    textScaler: paragraph.textScaler,
    locale: paragraph.locale,
    strutStyle: paragraph.strutStyle,
    textHeightBehavior: paragraph.textHeightBehavior,
    maxLines: paragraph.maxLines,
    ellipsis: paragraph.overflow == TextOverflow.ellipsis ? '…' : null,
  )..layout(maxWidth: paragraph.size.width);
  final height = painter.height;
  painter.dispose();

  final rect = tester.getRect(title);
  return rect.width > 0 &&
      rect.left >= bounds.left - 0.5 &&
      rect.right <= bounds.right + 0.5 &&
      rect.top >= bounds.top - 0.5 &&
      rect.bottom <= bounds.bottom + 0.5 &&
      paragraph.size.height >= height - 0.5;
}

Future<void> expectRootTitleHandoff(
  WidgetTester tester, {
  required Finder screen,
  required Finder scroll,
  required String title,
  required bool returnToTop,
  double scrollDistance = 300,
}) async {
  expect(screen, findsOneWidget);
  expect(scroll, findsOneWidget);
  final bar = rootToolbar(screen);
  expect(bar, findsOneWidget);
  final pageTitle = titleIn(scroll, title);
  final barTitle = titleIn(bar, title);
  final position = tester.state<ScrollableState>(scroll).position;
  expect(position.pixels, 0);
  expect(scrollDistance, greaterThan(0));
  expect(position.maxScrollExtent, greaterThanOrEqualTo(scrollDistance));

  Object? observePageTitle() {
    final count = pageTitle.hitTestable().evaluate().length;
    if (count != 1) return 'visible page titles: $count';
    final visible = pageTitle.hitTestable();
    final context = tester.element(visible);
    final text = tester.widget<Text>(visible);
    if (text.style != TenturaText.pageTitle(context)) return text.style;
    return titleFits(tester, visible, tester.getRect(scroll));
  }

  final atTop = (
    page: observePageTitle(),
    barCount: barTitle.evaluate().length,
    exception: tester.takeException(),
  );

  // Drive the real ScrollPosition by an exact amount. The browser test
  // separately exercises the same transition with drag gestures.
  position.jumpTo(scrollDistance);
  await tester.pumpAndSettle();
  expect(position.pixels, scrollDistance);
  final hasBarTitle = barTitle.evaluate().length == 1;
  final afterScroll = (
    pageCount: pageTitle.hitTestable().evaluate().length,
    barStyle: hasBarTitle ? tester.widget<Text>(barTitle).style : null,
    barFits: hasBarTitle && titleFits(tester, barTitle, tester.getRect(bar)),
    exception: tester.takeException(),
  );
  final barStyle = TenturaText.titleLarge(
    Theme.of(tester.element(bar)).colorScheme.onSurface,
  );

  Object? backAtTop;
  if (returnToTop) {
    position.jumpTo(0);
    await tester.pumpAndSettle();
    expect(position.pixels, 0);
    backAtTop = (
      page: observePageTitle(),
      barCount: barTitle.evaluate().length,
      exception: tester.takeException(),
    );
  }
  expect(
    [atTop, afterScroll, if (returnToTop) backAtTop],
    [
      (page: true, barCount: 0, exception: null),
      (pageCount: 0, barStyle: barStyle, barFits: true, exception: null),
      if (returnToTop) (page: true, barCount: 0, exception: null),
    ],
    reason:
        'page title at rest, titleLarge in the toolbar at $scrollDistance px, '
        'and the page title restored when returning to the top',
  );
}
