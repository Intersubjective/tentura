@TestOn('vm')
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/util/constellation_tap_resolver.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_placement_marker.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/constellation_touch_hover.dart';
import '../../support/phone_surface.dart';
import '../../support/typography_expectations.dart';
import 'fixtures/constellation_reference_fixture.dart';

void main() {
  setUpAll(loadBundledBodyFont);

  testWidgets(
    'a Field node shows a mouse or pen ring, but no touch hover ring',
    (tester) async {
      const nodeId = 'fp:in';
      final cubit = await loadReferenceCubit();
      addTearDown(cubit.close);
      final holder = ConstellationPresentationFrameHolder();
      await pumpConstellationBody(
        tester,
        cubit,
        size: const Size(1200, 900),
        locale: const Locale('en'),
        presentationFrameHolder: holder,
      );
      await tester.pumpAndSettle();
      cubit.graphController.zoomBy(0.5 / cubit.graphController.cameraScale);
      await tester.pumpAndSettle();

      final overlay = find.byKey(const ValueKey('constellation.nodeRings'));
      final ink = Theme.of(
        tester.element(overlay),
      ).colorScheme.onSurfaceVariant;
      Offset nodeCentre() {
        final frame = holder.frame!;
        final body = frame.bodies[nodeId]!;
        expect(body.shortestSide, lessThan(kMinInteractiveDimension));
        expect(resolveConstellationTap(frame, body.center), nodeId);
        final viewport = tester.getRect(overlay);
        final point = viewport.topLeft + body.center;
        expect(viewport.contains(point), isTrue);
        return point;
      }

      PaintPattern nodeRing() {
        final centre = holder.frame!.bodies[nodeId]!.center;
        return paints..something((method, arguments) {
          if (method != #drawCircle) return false;
          final drawnCentre = arguments[0] as Offset;
          final paint = arguments[2] as Paint;
          return (drawnCentre - centre).distance < 0.01 &&
              paint.style == PaintingStyle.stroke &&
              paint.color.toARGB32() == ink.toARGB32();
        });
      }

      // Positive controls: the very same node does paint an outline for hover
      // devices, and moving off the Field clears it again.
      final outside = tester.getRect(overlay).bottomRight + const Offset(5, 5);
      expect(overlay, isNot(nodeRing()));
      for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.stylus]) {
        final pointer = await tester.createGesture(kind: kind);
        await pointer.addPointer(location: outside);
        await pointer.moveTo(nodeCentre());
        await tester.pump();
        expect(overlay, nodeRing(), reason: '$kind hover shows the ring');
        await pointer.moveTo(outside);
        await pointer.removePointer();
        await tester.pump();
        expect(overlay, isNot(nodeRing()), reason: '$kind left the Field');
      }

      final point = nodeCentre();
      final frame = holder.frame!;
      final viewport = tester.getRect(overlay);
      // Start the swipe in map background rather than pressing the node itself.
      final starts = [
        for (final distance in [64.0, 80.0, 96.0]) ...[
          point + Offset(0, -distance),
          point + Offset(0, distance),
          point + Offset(-distance, 0),
          point + Offset(distance, 0),
        ],
      ];
      final start = starts.firstWhere(
        (p) =>
            viewport.deflate(12).contains(p) &&
            resolveConstellationTap(frame, p - viewport.topLeft) == null,
      );
      const fingerId = 42;
      final finger = await tester.startGesture(start, pointer: fingerId);
      try {
        await finger.moveTo(point);
        await tester.pump();
        expect(overlay, isNot(nodeRing()), reason: 'ordinary touch movement');

        // Inject the platform's hover-shaped packet during a touch swipe.
        // MouseTracker skips touch enter/exit synthesis, but GestureBinding
        // still hit-tests PointerHoverEvent and RenderMouseRegion.handleEvent
        // forwards it to the ring layer's onHover.
        await tester.sendEventToBinding(
          PointerHoverEvent(
            viewId: tester.view.viewId,
            // Same device, but no active down pointer in this hover packet.
            device: fingerId,
            kind: PointerDeviceKind.touch,
            position: nodeCentre(),
            synthesized: true,
          ),
        );
        await tester.pump();
        expect(
          overlay,
          isNot(nodeRing()),
          reason: 'touch hover during a swipe',
        );
      } finally {
        await finger.cancel();
      }
    },
  );

  testWidgets(
    "the viewer's own node has a ring only while a mouse is over it",
    (tester) async {
      final self = 'fp:${kRefEgo.id}';
      final cubit = await loadReferenceCubit();
      addTearDown(cubit.close);
      final holder = ConstellationPresentationFrameHolder();
      await pumpConstellationBody(
        tester,
        cubit,
        size: const Size(1200, 900),
        presentationFrameHolder: holder,
      );
      await tester.pumpAndSettle();
      cubit.graphController.zoomBy(0.5 / cubit.graphController.cameraScale);
      await tester.pumpAndSettle();
      expect(cubit.state.selectedPersonId, isNull);
      expect(RendererBinding.instance.mouseTracker.mouseIsConnected, isFalse);

      final overlay = find.byKey(const ValueKey('constellation.nodeRings'));
      final viewport = tester.getRect(overlay);
      final body = holder.frame!.bodies[self]!;
      expect(body.shortestSide, lessThan(kMinInteractiveDimension));
      expect(resolveConstellationTap(holder.frame!, body.center), self);
      final onNode = viewport.topLeft + body.center;
      expect(viewport.contains(onNode), isTrue);

      final ring = paintsNodeRing(body);
      expect(overlay, isNot(ring), reason: 'no mouse, nothing selected');

      final outside = viewport.bottomRight + const Offset(5, 5);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: outside);
      await tester.pump();
      expect(overlay, isNot(ring), reason: 'the mouse rests off the Field');
      await mouse.moveTo(onNode);
      await tester.pump();
      expect(overlay, ring, reason: 'the mouse is over the node');
      await mouse.moveTo(outside);
      await tester.pump();
      expect(overlay, isNot(ring), reason: 'the mouse left the node');
      await mouse.removePointer();
      await tester.pump();
      expect(overlay, isNot(ring), reason: 'the mouse is disconnected');
    },
  );

  testWidgets('touch hover does not show placement actions; a tap still does', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    const locale = Locale('ru');
    final l10n = lookupL10n(locale);
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: Center(
            child: ConstellationPlacementMarker(
              status: ConstellationPlacementMarkerStatus.notSaved,
              onRetry: () {},
              onDiscard: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final badge = find.text(l10n.constellationPlacementNotSaved);
    final retry = find.text(l10n.constellationPlacementRetry);
    final discard = find.text(l10n.constellationPlacementDiscard);
    expect(badge, findsOneWidget);
    expect(retry, findsNothing);
    expect(discard, findsNothing);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(5, 5));
    await mouse.moveTo(tester.getCenter(badge));
    await tester.pumpAndSettle();
    expect(retry, findsOneWidget);
    expect(discard, findsOneWidget);
    await mouse.moveTo(const Offset(5, 5));
    await mouse.removePointer();
    await tester.pumpAndSettle();
    expect(retry, findsNothing);
    expect(discard, findsNothing);

    await tester.tap(badge);
    await tester.pumpAndSettle();
    expect(retry.hitTestable(), findsOneWidget);
    expect(discard.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(badge);
    await tester.pumpAndSettle();
    expect(retry, findsNothing);
    expect(discard, findsNothing);

    await dispatchConstellationTouchHover(tester, tester.getCenter(badge));
    await tester.pumpAndSettle();
    expect(retry, findsNothing, reason: 'touch enter is not a tap');
    expect(discard, findsNothing);
  });
}
