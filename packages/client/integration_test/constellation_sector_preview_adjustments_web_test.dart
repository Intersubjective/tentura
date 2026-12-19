import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_selection_cubit.dart';
import 'package:tentura/features/constellation/ui/util/constellation_graph_scene.dart';
import 'package:tentura/features/constellation/ui/util/layout_geometry_adapters.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/graph/domain/entity/edge_details.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import 'constellation_interactive_flows_test.dart'
    show reloadFieldWithTwoContacts;
import 'support/e2e_test_helpers.dart';

// The sector shape preview in the real browser, after a cold reload at each
// viewport: every adjustment (Size, rotation, arc span, moving the centre)
// is reached by touch taps on the bar and by the keyboard alone, there are no
// on-map grips, nothing is written while adjusting, and one Escape closes
// only the preview. One finger inside the shape drags its centre, and a
// second finger hands the gesture to the camera. The no-write proof here is
// the server's anchor revision on a fresh read plus the drawn positions; the
// widget and wire tests count the apply calls themselves.

const _sizeUp = Key('constellation.selection.size_up');
const _sizeDown = Key('constellation.selection.size_down');
const _rotateLeft = Key('constellation.selection.rotate_left');
const _rotateRight = Key('constellation.selection.rotate_right');
const _width = Key('constellation.selection.width');
const _moves = <(Key, double, double)>[
  (Key('constellation.selection.move_left'), -1.0, 0.0),
  (Key('constellation.selection.move_right'), 1.0, 0.0),
  (Key('constellation.selection.move_up'), 0.0, -1.0),
  (Key('constellation.selection.move_down'), 0.0, 1.0),
];
// The on-map grips the preview no longer has.
const _oldGrips = [
  Key('constellation.sector.radius'),
  Key('constellation.sector.outerRadius'),
  Key('constellation.sector.startEdge'),
  Key('constellation.sector.endEdge'),
  Key('constellation.sector.direction'),
];

/// The centre moved by at least a scene pixel along (dx, dy) and not at all
/// across it.
void _expectMovedAlong(
  ConstellationSectorDraft before,
  ConstellationSectorDraft after,
  double dx,
  double dy,
  String reason,
) {
  final moved = after.centre.offset - before.centre.offset;
  expect(moved.dx * dx + moved.dy * dy, greaterThan(1), reason: reason);
  expect(moved.dx * dy - moved.dy * dx, closeTo(0, 1e-9), reason: reason);
}

Offset _sceneOf(ConstellationCubit cubit, ConstellationAnchorTarget contact) {
  final point = cubit.graphController.renderSnapshot.resolvePosition(
    constellationGraphNodeIdForTarget(contact),
  );
  expect(point, isNotNull, reason: '${contact.id} is on the Field');
  return Offset(point!.x, point.y);
}

double _turn(double from, double to) {
  var delta = (to - from) % (2 * math.pi);
  if (delta > math.pi) delta -= 2 * math.pi;
  return delta;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  for (final (window, locale) in const [
    (Size(320, 568), kLocalePreferenceRu),
    (Size(375, 667), kLocalePreferenceRu),
    (Size(1280, 800), kLocalePreferenceEn),
  ]) {
    testWidgets(
      'every sector preview adjustment is reachable by touch and keyboard '
      'without grips, writes nothing and Escape closes only the preview at '
      '$window $locale',
      (tester) async {
        final (first, second) = await reloadFieldWithTwoContacts(
          tester,
          window,
          locale,
        );
        final body = find.byType(ConstellationBody);
        final selection = tester
            .element(body)
            .read<ConstellationSelectionCubit>();
        readConstellationCubit(tester).dismissFieldHoldHint();
        await pumpSettleBounded(tester);

        Finder node(ConstellationAnchorTarget contact) =>
            find.byKey(TestIds.key(TestIds.graphNode(contact.graphNodeId)));

        Future<void> tapControl(Key key) async {
          final control = find.byKey(key);
          await pumpUntilVisible(tester, control.hitTestable());
          await tester.tap(control);
          await pumpSettleBounded(tester);
        }

        // Keyboard users need not see a control before Tab reaches it: the
        // traversal scrolls the focused control into view.
        Future<void> tabTo(Key key) async {
          final control = find.byKey(key);
          expect(control, findsOneWidget, reason: '$key is on the bar');
          bool focused() {
            final context = FocusManager.instance.primaryFocus?.context;
            if (context == null) return false;
            final element = control.evaluate().single;
            if (context == element) return true;
            var inside = false;
            context.visitAncestorElements((ancestor) {
              if (ancestor == element) {
                inside = true;
                return false;
              }
              return true;
            });
            return inside;
          }

          for (var i = 0; i < 80 && !focused(); i++) {
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pump();
          }
          expect(focused(), isTrue, reason: '$key is reachable with Tab');
          await pumpSettleBounded(tester);
          expect(
            control.hitTestable(),
            findsOneWidget,
            reason: 'focused $key is scrolled into view',
          );
        }

        ConstellationSectorDraft draft() {
          final sector = selection.state.sector;
          expect(sector, isNotNull, reason: 'the preview is open');
          return sector!;
        }

        await tapControl(const Key('constellation.camera.arrange'));
        await tapControl(const Key('constellation.arranging.select'));
        for (final contact in [second, first]) {
          await pumpUntilVisible(tester, node(contact).hitTestable());
          await tester.tap(node(contact));
          await pumpSettleBounded(tester);
        }
        final cubit = readConstellationCubit(tester);
        final revisionBefore = cubit.state.field?.anchorProjection?.revision;
        expect(revisionBefore, isNotNull, reason: 'the Field has loaded');
        final nodesBefore = {
          for (final contact in [first, second])
            contact: _sceneOf(cubit, contact),
        };
        await tapControl(const Key('constellation.selection.arrange'));
        expect(
          find.byKey(const Key('constellation.sector.shape')),
          findsOneWidget,
        );
        for (final grip in _oldGrips) {
          expect(find.byKey(grip), findsNothing, reason: 'no $grip grip');
        }

        // Touch: single taps on the bar.
        var before = draft();
        await tapControl(_sizeUp);
        expect(draft().radius, greaterThan(before.radius), reason: 'Size up');
        expect(
          draft().outerRadius / before.outerRadius,
          closeTo(draft().radius / before.radius, 1e-9),
        );
        before = draft();
        await tapControl(_sizeDown);
        expect(draft().radius, lessThan(before.radius), reason: 'Size down');
        before = draft();
        await tapControl(_rotateRight);
        expect(
          _turn(before.direction, draft().direction),
          closeTo(math.pi / 12, 1e-9),
        );
        expect(draft().span, before.span);
        before = draft();
        await tapControl(_rotateLeft);
        expect(
          _turn(before.direction, draft().direction),
          closeTo(-math.pi / 12, 1e-9),
        );
        before = draft();
        final slider = find.byKey(_width);
        await pumpUntilVisible(tester, slider.hitTestable());
        // A fixed drag from the slider's middle: the value lands well inside
        // the span limits, whatever it was before.
        await tester.drag(slider, const Offset(-40, 0));
        await pumpSettleBounded(tester);
        expect(draft().span, isNot(before.span), reason: 'span by touch');
        expect(draft().direction, before.direction);
        for (final (key, dx, dy) in _moves) {
          before = draft();
          await tapControl(key);
          _expectMovedAlong(before, draft(), dx, dy, '$key by touch');
        }

        if (window.width < 600) {
          // Panning the shared strip to the visibility filters can leave
          // keyboard focus in the actions, even though they are now clipped.
          await tabTo(_sizeDown);
          final strip = Scrollable.of(
            tester.element(find.byKey(_sizeDown)),
            axis: Axis.horizontal,
          ).position;
          strip.jumpTo(strip.maxScrollExtent);
          await pumpSettleBounded(tester);
          expect(find.byKey(_sizeUp).hitTestable(), findsNothing);
        }

        // Keyboard alone.
        before = draft();
        await tabTo(_sizeUp);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await pumpSettleBounded(tester);
        expect(draft().radius, greaterThan(before.radius), reason: 'Size up');
        before = draft();
        await tabTo(_sizeDown);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await pumpSettleBounded(tester);
        expect(draft().radius, lessThan(before.radius), reason: 'Size down');
        before = draft();
        await tabTo(_rotateRight);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await pumpSettleBounded(tester);
        expect(
          _turn(before.direction, draft().direction),
          closeTo(math.pi / 12, 1e-9),
        );
        before = draft();
        await tabTo(_rotateLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await pumpSettleBounded(tester);
        expect(
          _turn(before.direction, draft().direction),
          closeTo(-math.pi / 12, 1e-9),
        );
        before = draft();
        await tabTo(_width);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await pumpSettleBounded(tester);
        expect(draft().span, greaterThan(before.span), reason: 'span by key');
        expect(draft().direction, before.direction);
        for (final (key, dx, dy) in _moves) {
          before = draft();
          await tabTo(key);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await pumpSettleBounded(tester);
          _expectMovedAlong(before, draft(), dx, dy, '$key by keyboard');
        }

        // Touch: one finger inside the shape drags only its centre.
        Offset global(Offset scene) =>
            tester.getTopLeft(
              find.byType(GraphView<NodeDetails, EdgeDetails>),
            ) +
            cubit.graphController.sceneToViewportLocal(scene);
        // The sector's hub: part of the shape and, unlike its far band,
        // always on the visible map after the camera framed the preview.
        Offset insideShape() => global(draft().centre.offset);

        Matrix4 camera() => tester
            .widget<InteractiveViewer>(find.byType(InteractiveViewer))
            .transformationController!
            .value
            .clone();

        before = draft();
        final scale = cubit.graphController.cameraScale;
        final from = insideShape();
        const by = Offset(-30, 20);
        final finger = await tester.startGesture(from);
        await tester.pump();
        for (var i = 1; i <= 8; i++) {
          await finger.moveTo(from + by * (i / 8));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await finger.up();
        await pumpSettleBounded(tester);
        expect(
          draft().centre.x - before.centre.x,
          closeTo(by.dx / scale, 2),
        );
        expect(draft().centre.y - before.centre.y, closeTo(by.dy / scale, 2));
        expect(draft().radius, before.radius);
        expect(draft().direction, before.direction);
        expect(draft().span, before.span);

        // Touch: a second finger during a centre drag goes to the camera.
        final cameraBefore = camera();
        final start = insideShape();
        final one = await tester.startGesture(
          start,
          pointer: 21,
        );
        await tester.pump();
        for (var i = 1; i <= 3; i++) {
          await one.moveTo(start + Offset(6.0 * i, 0));
          await tester.pump(const Duration(milliseconds: 16));
        }
        final twoAt = start + const Offset(30, 60);
        final two = await tester.startGesture(
          twoAt,
          pointer: 22,
        );
        await tester.pump();
        final atSecondFinger = draft();
        for (var i = 1; i <= 8; i++) {
          await one.moveTo(start + Offset(18 - 8.0 * i, 5.0 * i));
          await two.moveTo(twoAt + Offset(-8.0 * i, 5.0 * i));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await one.up();
        await two.up();
        await pumpSettleBounded(tester);
        expect(draft(), atSecondFinger, reason: 'the draft stays');
        expect(
          camera().storage,
          isNot(cameraBefore.storage),
          reason: 'the map moved',
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await pumpSettleBounded(tester);
        expect(selection.state.sector, isNull, reason: 'preview closed');
        expect(selection.state.arranging, isTrue, reason: 'Arranging stays');
        expect(selection.state.targets, {first, second});

        // Nothing was written: a fresh read from the server has the same
        // anchor revision, and the contacts stay where they were on the map.
        await cubit.load();
        await pumpSettleBounded(tester);
        expect(
          cubit.state.field?.anchorProjection?.revision,
          revisionBefore,
          reason: 'no anchor write reached the server',
        );
        for (final MapEntry(key: contact, value: centre)
            in nodesBefore.entries) {
          expect(
            (_sceneOf(cubit, contact) - centre).distance,
            lessThan(2),
            reason: '${contact.id} is drawn where it was',
          );
        }
      },
    );
  }
}
