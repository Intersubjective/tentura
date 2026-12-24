import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

import '../features/beacon_view/interactive_descendants.dart';
import '../support/notice_expectations.dart';
import '../support/phone_surface.dart';

const _title = 'Delivery update';
const _message = 'Your delivery time has changed.';
const _actionLabel = 'View details';
const _childCopy = 'Updated just now';
const _icon = Icons.info_outline;

Future<void> _pump(WidgetTester tester, Widget notice) => tester.pumpWidget(
  MaterialApp(
    theme: TenturaTheme.light(),
    home: TenturaResponsiveScope(
      child: Scaffold(
        body: Align(alignment: Alignment.topLeft, child: notice),
      ),
    ),
  ),
);

void main() {
  final notice = find.byType(TenturaNotice);
  final message = find.text(_message);
  final action = find.text(_actionLabel);

  testWidgets('a plain notice leads with the icon and stacks its copy', (
    tester,
  ) async {
    await _pump(
      tester,
      TenturaNotice(
        icon: _icon,
        title: _title,
        message: _message,
        actionLabel: _actionLabel,
        onAction: () {},
        child: const Text(_childCopy),
      ),
    );

    final icon = tester.getRect(find.byIcon(_icon));
    final title = tester.getRect(find.text(_title));
    final body = tester.getRect(message);
    final child = tester.getRect(find.text(_childCopy));
    expect(icon.right, lessThanOrEqualTo(body.left));
    expect(icon.top, lessThan(title.bottom));
    expect(icon.bottom, greaterThan(title.top));
    expect(title.bottom, lessThanOrEqualTo(body.top));
    expect(body.bottom, lessThanOrEqualTo(child.top));
    expect(action, findsOneWidget);
    expectNoticeWrapper(notice, message: message, wrapper: null);
  });

  testWidgets('a message-only notice renders one text and no controls', (
    tester,
  ) async {
    await _pump(tester, TenturaNotice(message: _message));

    expect(message, findsOneWidget);
    expect(
      find.descendant(of: notice, matching: find.byType(Text)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: notice, matching: find.byType(Icon)),
      findsNothing,
    );
    expect(findInteractiveDescendants(notice), findsNothing);
  });

  testWidgets('an action label invokes its callback once per tap', (
    tester,
  ) async {
    var taps = 0;
    await _pump(
      tester,
      TenturaNotice(
        message: _message,
        actionLabel: _actionLabel,
        onAction: () => taps++,
      ),
    );
    expect(taps, 0);
    expect(action.hitTestable(), findsOneWidget);
    await tester.tap(action);
    await tester.pump();
    expect(taps, 1);
  });

  testWidgets('an action requires both a label and a callback', (tester) async {
    for (final (label, callback) in <(String?, VoidCallback?)>[
      (_actionLabel, null),
      (null, () => fail('A callback without a label must be unreachable.')),
    ]) {
      await _pump(
        tester,
        TenturaNotice(
          message: _message,
          actionLabel: label,
          onAction: callback,
        ),
      );
      expect(message, findsOneWidget);
      expect(action, findsNothing);
      expect(findInteractiveDescendants(notice), findsNothing);
    }
  });

  testWidgets('card and inset notices each use only their own surface', (
    tester,
  ) async {
    for (final (widget, wrapper) in [
      (TenturaNotice.card(message: _message), TenturaTechCard),
      (TenturaNotice.inset(message: _message), TenturaInsetBox),
    ]) {
      await _pump(tester, widget);
      expect(message, findsOneWidget);
      expectNoticeWrapper(notice, message: message, wrapper: wrapper);
    }
  });

  testWidgets('a bar notice fills the 375-pixel body edge to edge', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    await _pump(tester, TenturaNotice.bar(message: _message));

    expect(message, findsOneWidget);
    expectNoticeWrapper(notice, message: message, wrapper: null);
    expect(tester.getSize(notice).width, 375);
    expect(tester.getTopLeft(notice).dx, 0);
  });

  for (final tone in [
    TenturaTone.neutral,
    TenturaTone.info,
    TenturaTone.warn,
    TenturaTone.danger,
    TenturaTone.good,
  ]) {
    testWidgets('a ${tone.name} notice uses its token color for the icon', (
      tester,
    ) async {
      await _pump(
        tester,
        TenturaNotice(message: _message, icon: _icon, tone: tone),
      );

      final icon = find.byIcon(_icon);
      expect(icon, findsOneWidget);
      expect(
        tester.widget<Icon>(icon).color,
        tenturaToneColor(tester.element(icon).tt, tone),
      );
    });
  }
}
