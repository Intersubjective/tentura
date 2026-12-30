import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

import '../../support/min_interactive_hit.dart';

const _title = 'Edit note';
const _subtitle = 'Visible to participants';
const _leadingKey = Key('sheet-leading');
const _discardCopy = TenturaSheetDiscardCopy(
  title: 'Discard changes?',
  body: 'Your edits will be lost.',
  cancelLabel: 'Keep editing',
  confirmLabel: 'Discard changes',
);

final _header = find.byType(TenturaSheetHeader);
final _close = find.descendant(
  of: _header,
  matching: find.widgetWithIcon(IconButton, Icons.close),
);

MaterialApp _app(Widget body) => MaterialApp(
  theme: TenturaTheme.light(),
  home: Scaffold(body: body),
);

Future<Completer<String?>> _openSheet(
  WidgetTester tester,
  Widget content,
) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(390, 800);
  addTearDown(tester.view.reset);
  final result = Completer<String?>();
  await tester.pumpWidget(
    _app(
      Builder(
        builder: (context) => TextButton(
          onPressed: () => unawaited(
            showTenturaAdaptiveSheet<String>(
              context: context,
              builder: (_) => content,
            ).then(result.complete),
          ),
          child: const Text('Open editor'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open editor'));
  await tester.pumpAndSettle();
  return result;
}

void main() {
  testWidgets('places the optional subtitle below the title', (tester) async {
    await tester.pumpWidget(
      _app(const TenturaSheetHeader(title: _title, subtitle: _subtitle)),
    );
    expect(
      tester.getRect(find.text(_subtitle)).top,
      greaterThanOrEqualTo(tester.getRect(find.text(_title)).bottom),
    );

    await tester.pumpWidget(_app(const TenturaSheetHeader(title: _title)));
    expect(find.text(_title), findsOneWidget);
    expect(find.text(_subtitle), findsNothing);
    expect(
      find.descendant(of: _header, matching: find.byType(Text)),
      findsOneWidget,
    );
  });

  testWidgets('places leading content before the title without reserving it', (
    tester,
  ) async {
    final title = find.text(_title);
    await tester.pumpWidget(
      _app(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: TenturaSheetHeader(
            title: _title,
            leading: Icon(Icons.info, key: _leadingKey),
          ),
        ),
      ),
    );
    final leading = tester.getRect(find.byKey(_leadingKey));
    final titleWithLeading = tester.getRect(title);
    expect(leading.right, lessThanOrEqualTo(titleWithLeading.left));

    await tester.pumpWidget(
      _app(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: TenturaSheetHeader(title: _title),
        ),
      ),
    );
    expect(find.byKey(_leadingKey), findsNothing);
    expect(tester.getRect(title).left, closeTo(leading.left, 0.01));
  });

  testWidgets('announces the heading and provides a 48 px close target', (
    tester,
  ) async {
    await tester.pumpWidget(_app(const TenturaSheetHeader(title: _title)));
    expect(
      tester
          .getSemantics(find.text(_title))
          .getSemanticsData()
          .flagsCollection
          .isHeader,
      isTrue,
    );
    final size = tester.getSize(_close.hitTestable());
    expect(size.width, greaterThanOrEqualTo(48));
    expect(size.height, greaterThanOrEqualTo(48));
  });

  testWidgets('the sheet close control dispatches from every edge in a real sheet', (
    tester,
  ) async {
    var closed = 0;
    await _openSheet(
      tester,
      TenturaSheetHeader(title: _title, onClose: () => closed++),
    );
    final close = _close.hitTestable();
    expectMinInteractiveHitDispatch(tester, close);
    await tapNearBottomEdge(tester, close);
    await tester.pumpAndSettle();
    expect(closed, 1);
  });

  testWidgets('a custom close callback runs once and leaves the sheet open', (
    tester,
  ) async {
    var closeCalls = 0;
    final result = await _openSheet(
      tester,
      TenturaSheetHeader(title: _title, onClose: () => closeCalls++),
    );
    await tester.tap(_close);
    await tester.pumpAndSettle();
    expect(closeCalls, 1);
    expect(_header, findsOneWidget);
    expect(result.isCompleted, isFalse);
  });

  testWidgets('default close dismisses a clean guarded sheet', (tester) async {
    final result = await _openSheet(
      tester,
      const TenturaSheetDismissGuard(
        isDirty: false,
        child: TenturaSheetHeader(title: _title),
      ),
    );
    await tester.tap(_close);
    await tester.pumpAndSettle();
    expect(_header, findsNothing);
    expect(result.isCompleted, isTrue);
    expect(await result.future, isNull);
  });

  testWidgets(
    'default close confirms discard before dismissing a dirty sheet',
    (
      tester,
    ) async {
      final result = await _openSheet(
        tester,
        const TenturaSheetDismissGuard(
          isDirty: true,
          discardCopy: _discardCopy,
          child: TenturaSheetHeader(title: _title),
        ),
      );
      final dialog = find.byType(TenturaConfirmDialog);

      Future<void> tapClose() async {
        await tester.tap(_close);
        await tester.pumpAndSettle();
        expect(dialog, findsOneWidget);
        expect(
          find.descendant(of: dialog, matching: find.text(_discardCopy.title)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: dialog, matching: find.text(_discardCopy.body)),
          findsOneWidget,
        );
        expect(_header, findsOneWidget);
        expect(result.isCompleted, isFalse);
      }

      await tapClose();
      await tester.tap(find.text(_discardCopy.cancelLabel));
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(_header, findsOneWidget);
      expect(_close.hitTestable(), findsOneWidget);
      expect(result.isCompleted, isFalse);

      await tapClose();
      await tester.tap(find.text(_discardCopy.confirmLabel));
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(_header, findsNothing);
      expect(result.isCompleted, isTrue);
      expect(await result.future, isNull);
    },
  );
}
