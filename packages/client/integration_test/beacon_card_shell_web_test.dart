import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

import '../test/support/beacon_card_shell_fixture.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('footer taps never activate the card body', (tester) async {
    var opened = 0;
    var forwarded = 0;
    await mountCardShell(
      tester,
      onTap: () => opened++,
      onForward: () => forwarded++,
    );

    await tester.tap(requestFooterButton);
    await tester.pumpAndSettle();
    expect((forwarded, opened), (1, 0));

    await tester.tapAt(
      tester.getCenter(blankRequestFooter),
    );
    await tester.pumpAndSettle();
    expect((forwarded, opened), (1, 0));

    await tester.tap(requestBody);
    await tester.pumpAndSettle();
    expect((forwarded, opened), (1, 1));
  });

  testWidgets('a held body press tints the whole card until cancelled', (
    tester,
  ) async {
    var opened = 0;
    await mountCardShell(tester, onTap: () => opened++);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await tester.pumpAndSettle();
    final resting = cardFills(tester);

    final press = await tester.startGesture(
      tester.getCenter(requestBody),
    );
    try {
      await tester.pumpAndSettle();
      expect(opened, 0, reason: 'Pressing is not activation');
      expectWholeCardLayer(
        stateLayerRects(tester, resting),
        surface: tester.getRect(requestSurface),
        footer: tester.getRect(requestFooter),
      );
    } finally {
      await press.cancel();
      await tester.pumpAndSettle();
      expect(stateLayerRects(tester, resting), isEmpty);
      expect(opened, 0, reason: 'A cancelled press does not open the request');
    }
  });

  testWidgets(
    'Tab highlights the whole card then focuses the footer independently',
    (tester) async {
      final footerFocus = FocusNode(debugLabel: 'Forward request');
      addTearDown(footerFocus.dispose);
      await mountCardShell(
        tester,
        onTap: () {},
        footerFocus: footerFocus,
        appFocusRing: true,
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await tester.pumpAndSettle();
      final resting = cardFills(tester);
      final ring = find.byKey(TenturaFocusRing.ringKey);
      expect(ring, findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(footerFocus.hasFocus, isFalse, reason: 'The card body is first');
      final surface = tester.getRect(requestSurface);
      final layers = stateLayerRects(tester, resting);
      final ringTarget = _focusRingTarget(tester, ring);
      // A correctly sized app focus outline is also a visible indicator.
      // When both are present the outline is separate from the tint layer.
      expectWholeCardLayer(
        layers.any((bounds) => matchesCardBounds(bounds, surface)) ||
                ringTarget == null ||
                !matchesCardBounds(ringTarget, surface)
            ? layers
            : [ringTarget],
        surface: surface,
        footer: tester.getRect(requestFooter),
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(footerFocus.hasPrimaryFocus, isTrue);
      expect(stateLayerRects(tester, resting), isEmpty);
      final footerRingTarget = _focusRingTarget(tester, ring);
      expect(
        footerRingTarget == null ||
            !matchesCardBounds(footerRingTarget, surface),
        isTrue,
        reason: 'No app focus outline remains around the card',
      );
    },
  );
}

Rect? _focusRingTarget(WidgetTester tester, Finder ring) =>
    ring.evaluate().isEmpty
    ? null
    : tester
          .getRect(ring)
          .deflate(
            TenturaFocusRing.gap + TenturaSpacing.focusRing,
          );
