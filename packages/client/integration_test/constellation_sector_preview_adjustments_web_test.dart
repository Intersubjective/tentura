import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderCustomPaint;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_selection_cubit.dart';
import 'package:tentura/features/constellation/ui/util/constellation_graph_scene.dart';
import 'package:tentura/features/constellation/ui/util/layout_geometry_adapters.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_selection_layers.dart';
import 'package:tentura/features/graph/domain/entity/edge_details.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/constellation/constellation_geometry.dart';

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

  // Row, Grid and Circle in the real browser after a cold reload at each
  // viewport: each formation is picked by touch and by keyboard (focus moves
  // into the editor, Tab reaches the choice, Enter picks it, Escape closes),
  // rotates and moves from the bar, warns when a place falls off the Field,
  // and Cancel writes nothing; reopening starts on Sector with the first
  // draft. Every run prints its sibling-matrix row with the actual outcome.
  for (final (window, locale) in const [
    (Size(320, 568), kLocalePreferenceRu),
    (Size(375, 667), kLocalePreferenceRu),
    (Size(1280, 800), kLocalePreferenceEn),
  ]) {
    testWidgets(
      'Row, Grid and Circle are picked by touch and keyboard, rotate, move, '
      'warn off the Field, cancel without writing and reopen on Sector at '
      '$window $locale',
      (tester) async {
        final semantics = tester.ensureSemantics();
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
        // Called only after the assertions of its row have passed, so a
        // row is never recorded for an outcome that was not verified.
        void record(String formation, String input, String outcome) {
          final row =
              'SIBLING_MATRIX ${window.width.toInt()}x'
              '${window.height.toInt()} $locale $formation $input: $outcome';
          // The run log keeps the sibling matrix with its actual outcomes.
          // ignore: avoid_print
          print(row);
        }

        Finder node(ConstellationAnchorTarget contact) =>
            find.byKey(TestIds.key(TestIds.graphNode(contact.graphNodeId)));

        Future<void> tapControl(Key key) async {
          final control = find.byKey(key);
          await pumpUntilVisible(tester, control.hitTestable());
          await tester.tap(control);
          await pumpSettleBounded(tester);
        }

        bool focusedIn(Finder control) {
          final context = FocusManager.instance.primaryFocus?.context;
          if (context == null || control.evaluate().isEmpty) return false;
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

        Future<void> tabTo(Key key) async {
          final control = find.byKey(key);
          expect(control, findsOneWidget, reason: '$key is in the editor');
          for (var i = 0; i < 80 && !focusedIn(control); i++) {
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pump();
          }
          expect(focusedIn(control), isTrue, reason: '$key is reachable');
          await pumpSettleBounded(tester);
        }

        // Every control of the open editor's bar.
        final editorControls = <Key>[
          for (final name in ['sector', 'row', 'grid', 'circle'])
            Key('constellation.selection.formation.$name'),
          _sizeUp,
          _sizeDown,
          _rotateLeft,
          _rotateRight,
          for (final (key, _, _) in _moves) key,
          const Key('constellation.selection.sector_cancel'),
          const Key('constellation.selection.sector_apply'),
        ];

        /// Opens the editor from the keyboard alone: Tab to Arrange, Enter.
        /// Focus must then sit on an editor control without another Tab.
        Future<String> openByKeyboard() async {
          expect(selection.state.sector, isNull, reason: 'editor closed');
          await tabTo(const Key('constellation.selection.arrange'));
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await pumpSettleBounded(tester);
          expect(
            selection.state.sector,
            isNotNull,
            reason: 'Enter on Arrange opens the editor',
          );
          final holder = editorControls.where(
            (key) => focusedIn(find.byKey(key)),
          );
          expect(
            holder,
            hasLength(1),
            reason:
                'focus moved into the editor on open; it is on '
                '${FocusManager.instance.primaryFocus}',
          );
          return holder.single.toString();
        }

        ConstellationSectorDraft draft() {
          final sector = selection.state.sector;
          expect(sector, isNotNull, reason: 'the preview is open');
          return sector!;
        }

        late final ConstellationSectorDraft opened;
        late final Map<String, Offset> sectorTargets;

        Key formationKey(String name) =>
            Key('constellation.selection.formation.$name');

        // On the web a chosen chip is announced as checked (aria-checked),
        // not selected: Flutter's chip maps one to the other there.
        void expectChosen(String name) => expect(
          tester.getSemantics(find.byKey(formationKey(name))),
          isSemantics(hasCheckedState: true, isChecked: true),
          reason: '$name is chosen',
        );

        // The ghost place the preview paints for each selected contact, in
        // scene coordinates: each ghost is a line from its node. Read from
        // the painting so the check does not depend on which function
        // computes a formation.
        Map<String, Offset> previewTargets() {
          final cubit = readConstellationCubit(tester);
          final shape = tester.renderObject<RenderCustomPaint>(
            find.byKey(const Key('constellation.sector.shape')),
          );
          final canvas = TestRecordingCanvas();
          shape.paint(TestRecordingPaintingContext(canvas), Offset.zero);
          final lines = [
            for (final call in canvas.invocations)
              if (call.invocation.memberName == #drawLine)
                (
                  call.invocation.positionalArguments[0] as Offset,
                  call.invocation.positionalArguments[1] as Offset,
                ),
          ];
          final controller = cubit.graphController;
          return {
            for (final contact in [first, second])
              contact.id: () {
                final from = controller.sceneToViewportLocal(
                  _sceneOf(cubit, contact),
                );
                final joined = lines.where(
                  (line) => (line.$1 - from).distance < 1,
                );
                expect(
                  joined,
                  hasLength(1),
                  reason: '${contact.id} has one ghost; painted $lines',
                );
                return controller.viewportLocalToScene(joined.single.$2);
              }(),
          };
        }

        void expectSameTargets(
          Map<String, Offset> actual,
          Map<String, Offset> expected,
          String reason,
        ) {
          expect(actual.keys.toSet(), expected.keys.toSet(), reason: reason);
          for (final MapEntry(key: id, value: point) in expected.entries) {
            expect(
              (actual[id]! - point).distance,
              lessThan(1e-6),
              reason: '$reason: $id',
            );
          }
        }

        void expectFirstDraft(String reason) {
          final again = draft();
          expectChosen('sector');
          expect(again.centre, opened.centre, reason: '$reason: centre');
          expect(again.direction, opened.direction, reason: '$reason: turn');
          expect(again.radius, opened.radius, reason: '$reason: radius');
          expect(
            again.outerRadius,
            opened.outerRadius,
            reason: '$reason: outer radius',
          );
          expect(again.span, opened.span, reason: '$reason: span');
          expectSameTargets(previewTargets(), sectorTargets, reason);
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
        opened = draft();
        expectChosen('sector');
        sectorTargets = previewTargets();

        for (final formation in ['row', 'grid', 'circle']) {
          // Touch.
          await tapControl(formationKey(formation));
          expectChosen(formation);
          expect(
            find.byKey(const Key('constellation.sector.shape')),
            findsOneWidget,
          );
          final before = draft();
          final targets = previewTargets();
          await tapControl(_rotateRight);
          await tapControl(_moves[1].$1);
          final shift = draft().centre.offset - before.centre.offset;
          expect(shift.dx, greaterThan(0), reason: 'moved right by touch');
          for (final MapEntry(key: id, value: point)
              in previewTargets().entries) {
            final from = targets[id]! - before.centre.offset;
            const step = ConstellationSelectionBar.rotateStep;
            final want =
                before.centre.offset +
                Offset(
                  from.dx * math.cos(step) - from.dy * math.sin(step),
                  from.dx * math.sin(step) + from.dy * math.cos(step),
                ) +
                shift;
            expect((point - want).distance, lessThan(1e-6), reason: id);
          }
          record(
            formation,
            'touch pick+rotate+move',
            'targets turned by the rotate step about the old centre and '
                'shifted by ${shift.dx.toStringAsFixed(1)} px',
          );

          // Off the Field and back.
          const envelopeLeft =
              kConstellationCanvasCentre +
              kConstellationCoordinateMinUnits * kConstellationRingUnitPixels;
          final inside = draft();
          selection.editSector(
            inside.copyWith(
              centre: (x: envelopeLeft + 1, y: kConstellationCanvasCentre),
            ),
          );
          await pumpSettleBounded(tester);
          expect(
            find.byKey(const Key('constellation.selection.sector_off_field')),
            findsOneWidget,
            reason: '$formation warns off the Field',
          );
          selection.editSector(draft().copyWith(centre: inside.centre));
          await pumpSettleBounded(tester);
          expect(
            find.byKey(const Key('constellation.selection.sector_off_field')),
            findsNothing,
          );
          record(formation, 'off-field warning', 'shown then cleared');

          // Cancel by touch; reopen from the keyboard on Sector with the
          // first draft.
          await tapControl(const Key('constellation.selection.sector_cancel'));
          expect(selection.state.sector, isNull, reason: 'Cancel closes');
          final focusOnOpen = await openByKeyboard();
          expectFirstDraft('$formation keyboard open after Cancel');
          record(
            formation,
            'touch cancel, keyboard Tab+Enter on Arrange',
            'editor open with focus on $focusOnOpen; Sector, first draft',
          );

          // Keyboard: Tab within the editor, Enter picks, Escape closes.
          await tabTo(formationKey(formation));
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await pumpSettleBounded(tester);
          expectChosen(formation);
          final keyed = draft();
          final keyedTargets = previewTargets();
          expect(
            keyedTargets.keys.every(
              (id) => (keyedTargets[id]! - sectorTargets[id]!).distance > 1,
            ),
            isTrue,
            reason: 'Enter on $formation repaints the ghosts',
          );
          await tabTo(_rotateRight);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await pumpSettleBounded(tester);
          expect(
            _turn(keyed.direction, draft().direction),
            closeTo(ConstellationSelectionBar.rotateStep, 1e-9),
          );
          await tabTo(_moves[1].$1);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await pumpSettleBounded(tester);
          _expectMovedAlong(keyed, draft(), 1, 0, 'move right by keyboard');
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await pumpSettleBounded(tester);
          expect(selection.state.sector, isNull, reason: 'Escape closes');
          expect(selection.state.arranging, isTrue);
          final focusOnReopen = await openByKeyboard();
          expectFirstDraft('$formation keyboard reopen');
          record(
            formation,
            'keyboard pick+rotate+move+Escape+reopen',
            'Escape closed only the editor; Tab+Enter reopened it with focus '
                'on $focusOnReopen, Sector, first draft',
          );
        }
        await tapControl(const Key('constellation.selection.sector_cancel'));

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
        semantics.dispose();
      },
    );
  }
}
