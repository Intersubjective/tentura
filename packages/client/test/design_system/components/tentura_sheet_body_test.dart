import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

const _rowCount = 40;
const _height = 800.0;
const _keyboardHeight = 300.0;
const _footerKey = Key('decision');

final _body = find.byType(TenturaSheetBody);
final _scrollable = find.descendant(
  of: _body,
  matching: find.byType(Scrollable),
);
final _footer = find.byKey(_footerKey);
final _lastRow = find.byKey(const ValueKey(_rowCount - 1));

final _footerScrollAncestor = find.ancestor(
  of: find.byKey(_footerKey, skipOffstage: false),
  matching: find.byType(Scrollable),
);

Widget _row(int index) => SizedBox(
  key: ValueKey(index),
  height: 60,
  child: Center(child: Text('Row ${index + 1}')),
);

TenturaSheetBody _withFooter([TenturaSheetFooterMode? mode]) {
  final child = Column(children: List.generate(_rowCount, _row));
  final footer = SizedBox(
    height: 60,
    child: FilledButton(
      key: _footerKey,
      onPressed: () {},
      child: const Text('Save'),
    ),
  );
  return mode == null
      ? TenturaSheetBody(child: child, footer: footer)
      : TenturaSheetBody(child: child, footer: footer, footerMode: mode);
}

Future<void> _openSheet(
  WidgetTester tester,
  TenturaSheetBody body, {
  double width = 390,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = Size(width, _height);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => unawaited(
              showTenturaAdaptiveSheet<void>(
                context: context,
                limitCompactHeight: true,
                builder: (_) => body,
              ),
            ),
            child: const Text('Open sheet'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open sheet'));
  await tester.pumpAndSettle();
  expect(_body, findsOneWidget);
}

void main() {
  for (final (kind, body) in [
    (
      'box content',
      TenturaSheetBody(child: Column(children: List.generate(_rowCount, _row))),
    ),
    (
      'sliver content',
      TenturaSheetBody.sliver(
        sliver: SliverList.builder(
          itemCount: _rowCount,
          itemBuilder: (_, index) => _row(index),
        ),
        scrollViewBuilder: (sliver) =>
            CustomScrollView(shrinkWrap: true, slivers: [sliver]),
      ),
    ),
  ]) {
    testWidgets('scrolls $kind to its last row in one viewport', (
      tester,
    ) async {
      await _openSheet(tester, body);
      expect(_scrollable, findsOneWidget);
      expect(_lastRow.hitTestable(), findsNothing);
      await tester.scrollUntilVisible(_lastRow, 250, scrollable: _scrollable);
      await tester.pumpAndSettle();
      expect(_lastRow.hitTestable(), findsOneWidget);
    });
  }

  testWidgets(
    'the default pinned footer is fully visible outside the viewport',
    (
      tester,
    ) async {
      await _openSheet(tester, _withFooter());
      final sheet = tester.getRect(find.byType(BottomSheet));
      final footer = tester.getRect(_footer);
      expect(_footer.hitTestable(), findsOneWidget);
      expect(_lastRow.hitTestable(), findsNothing);
      expect(footer.left, greaterThanOrEqualTo(sheet.left));
      expect(footer.top, greaterThanOrEqualTo(sheet.top));
      expect(footer.right, lessThanOrEqualTo(sheet.right));
      expect(footer.bottom, lessThanOrEqualTo(sheet.bottom));
      expect(footer.bottom, lessThanOrEqualTo(_height));
      expect(_footerScrollAncestor, findsNothing);
    },
  );

  testWidgets('a scrolling footer is reached below the last content row', (
    tester,
  ) async {
    await _openSheet(tester, _withFooter(TenturaSheetFooterMode.scrolling));
    expect(_footer.hitTestable(), findsNothing);
    expect(_footerScrollAncestor, findsOneWidget);
    await tester.scrollUntilVisible(_footer, 250, scrollable: _scrollable);
    await tester.pumpAndSettle();
    expect(_footer.hitTestable(), findsOneWidget);
    expect(
      tester.getRect(_footer).top,
      greaterThanOrEqualTo(tester.getRect(_lastRow).bottom),
    );
  });

  testWidgets('the keyboard moves a pinned footer above its 300 px inset', (
    tester,
  ) async {
    await _openSheet(tester, _withFooter());
    const keyboardTop = _height - _keyboardHeight;
    expect(tester.getRect(_footer).bottom, greaterThan(keyboardTop));
    tester.view.viewInsets = const FakeViewPadding(bottom: _keyboardHeight);
    await tester.pumpAndSettle();
    expect(_footer.hitTestable(), findsOneWidget);
    expect(tester.getRect(_footer).bottom, lessThanOrEqualTo(keyboardTop));
  });

  for (final width in [390.0, 1440.0]) {
    testWidgets('the body adds no safe area at width $width', (tester) async {
      await _openSheet(
        tester,
        const TenturaSheetBody(child: Text('Sheet content')),
        width: width,
      );
      expect(find.text('Sheet content'), findsOneWidget);
      expect(
        find.descendant(of: _body, matching: find.byType(SafeArea)),
        findsNothing,
      );
    });
  }
}
