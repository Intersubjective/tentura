import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

import '../support/unread_title_expectations.dart';

const _long = 'Move the piano and the library to the new house on Saturday';
const _menu = 48.0;
final _dot = find.byType(TenturaUnreadDot);

Future<void> _pump(
  WidgetTester tester, {
  required bool? unread,
  String title = _long,
  double menuReserve = 0,
  double scale = 1,
}) => tester.pumpWidget(
  MaterialApp(
    theme: TenturaTheme.light(),
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 280,
            child: TenturaUnreadTitle(
              title: Text(
                title,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16, height: 1.5),
              ),
              unread: unread,
              menuReserve: menuReserve,
            ),
          ),
        ),
      ),
    ),
  ),
);

/// Where each line of the title starts and ends.
List<TextBox> _lines(WidgetTester tester, String title) => tester
    .renderObject<RenderParagraph>(find.text(title))
    .getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: title.length),
    );

void main() {
  for (final scale in [1.0, 2.0]) {
    for (final (title, reserve) in [
      ('Garden', 0.0),
      ('Garden', _menu),
      (_long, 0.0),
      (_long, _menu),
    ]) {
      testWidgets(
        'the dot follows the first line of "$title" '
        '(${reserve > 0 ? 'beside a menu' : 'alone'}, ${scale}x text)',
        (tester) async {
          await _pump(
            tester,
            unread: true,
            title: title,
            menuReserve: reserve,
            scale: scale,
          );
          expectDotAfterTitle(tester, _dot);
          final box = tester.getRect(find.byType(TenturaUnreadTitle));
          // The ink of ⋮ is the middle 4 px of its target.
          expect(
            tester.getRect(_dot).right,
            lessThan(box.right - (reserve == 0 ? 0 : reserve / 2 + 2) + 0.01),
            reason: 'the dot keeps clear of the menu icon',
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('reading takes the dot away and moves no word', (tester) async {
    for (final reserve in [0.0, _menu]) {
      await _pump(tester, unread: true, menuReserve: reserve);
      final unread = _lines(tester, _long);
      expect(unread.length, greaterThan(1));
      await _pump(tester, unread: false, menuReserve: reserve);
      expect(_dot, findsNothing);
      expect(_lines(tester, _long), unread);
    }
  });

  testWidgets('a title that never has the dot keeps its full width', (
    tester,
  ) async {
    await _pump(tester, unread: null);
    expect(tester.getSize(find.text(_long)).width, 280);
    await _pump(tester, unread: false);
    expect(tester.getSize(find.text(_long)).width, lessThan(280));
  });
}
