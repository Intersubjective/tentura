import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon/ui/widget/beacon_overflow_menu.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../test/features/my_work/requests_preview_identity_wire_test.dart'
    show withOfferedRequest;
import '../test/support/beacon_card_shell_fixture.dart';
import '../test/support/fake_app_navigator.dart';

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

Future<List<String>> checkRequestActionEdges(WidgetTester tester) async {
  final navigator = registerFakeAppNavigator();
  final misses = <String>[];
  await withOfferedRequest(tester, (card, id) async {
    await tester.tapAt(
      tester.getRect(card).topLeft + const Offset(1, 24),
    );
    await tester.pumpAndSettle();
    final opened = navigator.named('openBeacon');
    if (opened.length != 1 ||
        opened.single.args['id'] != id ||
        opened.single.args['viewTab'] != null ||
        navigator.intents.length != 1) {
      misses.add(
        'Request body edge must open only $id: ${opened.map((i) => i.args)}',
      );
    }
    navigator.intents.clear();
    final l10n = L10n.of(tester.element(card))!;
    final menu = find.descendant(
      of: card,
      matching: find.byType(BeaconOverflowMenu),
    );
    await tester.tapAt(
      tester.getCenter(menu) - const Offset(23, 0),
    );
    await tester.pumpAndSettle();
    final entry = find.text(l10n.forwardsGraphMenuTitle);
    if (entry.evaluate().isEmpty) {
      misses.add('Request overflow edge did not open the menu');
    } else {
      Navigator.of(tester.element(entry)).pop();
      await tester.pumpAndSettle();
    }
    if (navigator.intents.isNotEmpty) {
      misses.add('Request menu also opened the body');
    }
    // The menu and footer must each be correct independently.
    navigator.intents.clear();
    final offer = find.descendant(
      of: card,
      matching: find.text(l10n.myWorkViewOffer),
    );
    final button = find.ancestor(
      of: offer,
      matching: find.byType(TenturaTextAction),
    );
    await tester.tapAt(
      tester.getCenter(button) - const Offset(0, 23),
    );
    await tester.pumpAndSettle();
    final opens = navigator.named('openBeacon');
    if (navigator.intents.length != 1 ||
        opens.length != 1 ||
        opens.single.args['id'] != id ||
        opens.single.args['viewTab'] != kBeaconViewTabPeople ||
        opens.single.args['entry'] != kBeaconEntryMyWork) {
      misses.add(
        'Offer edge must open only the people tab of $id: ${opens.map((i) => i.args)}',
      );
    }
  });
  return misses;
}
