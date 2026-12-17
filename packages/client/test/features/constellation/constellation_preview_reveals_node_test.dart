// Issue #458: opening a preview / context panel must not leave the tapped
// node under it. The camera pans (no zoom change) so the node sits beside the
// side sheet on wide windows and above the bottom sheet on compact ones; the
// pan animates instead of jumping; a node already clear of the panel stays put.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/graph/ui/util/graph_scene_ids.dart';
import 'package:tentura/features/graph/ui/widget/graph_person_context_panel.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/phone_surface.dart';
import 'fixtures/constellation_reference_fixture.dart';
import 'fixtures/field_inspection.dart';

const _wide = Size(1280, 800);
const _compact = Size(390, 844);
const _requestId = 'req-in-2';
const _requestGraphId = '${TenturaGraphNodeKind.fieldRequest}:$_requestId';
const _personId = 'am';
const _personGraphId = '${TenturaGraphNodeKind.fieldPerson}:$_personId';
// A small window's label budget keeps one beacon per author (req-in-2 is
// dropped at 390x844), so the compact case uses am's only beacon.
const _compactRequestId = 'req-am-1';
const _compactRequestGraphId =
    '${TenturaGraphNodeKind.fieldRequest}:$_compactRequestId';
const _previewKey = Key('constellation.request_preview');

Finder _nodeFinder(String domainId) =>
    find.byKey(TestIds.key(TestIds.graphNode(domainId)));

Finder get _node => _nodeFinder(_requestId);
Finder get _person => _nodeFinder(_personId);
Finder get _preview => find.byKey(_previewKey);
Finder get _personPanel => find.byType(GraphPersonContextPanel);

Offset _sceneOf(ConstellationCubit cubit, String graphId) {
  final point = cubit.graphController.renderSnapshot.resolvePosition(graphId);
  expect(point, isNotNull, reason: '$graphId must be laid out');
  return Offset(point!.x, point.y);
}

/// Where the camera currently draws [graphId]'s scene centre, in viewport
/// coordinates. Only the camera moves it (the scene point is fixed).
Offset _viewportOf(ConstellationCubit cubit, String graphId) =>
    cubit.graphController.sceneToViewportLocal(_sceneOf(cubit, graphId));

/// Pans (never zooms) so the node widget [finder] (scene id [graphId]) is
/// centred at the global point [target].
Future<void> _parkAtGlobal(
  WidgetTester tester,
  ConstellationCubit cubit, {
  required Finder finder,
  required String graphId,
  required Offset target,
}) async {
  final controller = cubit.graphController;
  // Constant gap between the widget's global centre and the camera's
  // viewport-local projection of its scene point (header rows, widget box).
  final gap = tester.getCenter(finder) - _viewportOf(cubit, graphId);
  final wantedLocal = target - gap;
  final viewportCentre = controller.viewportSize!.center(Offset.zero);
  final scale = controller.cameraScale;
  controller.jumpToPosition(
    _sceneOf(cubit, graphId) - (wantedLocal - viewportCentre) / scale,
  );
  await tester.pumpAndSettle();
  expect(
    (tester.getCenter(finder) - target).distance,
    lessThan(1.5),
    reason: 'test setup must park $graphId at $target',
  );
}

Future<ConstellationCubit> _pump(
  WidgetTester tester, {
  Size size = _wide,
}) async {
  final cubit = await loadReferenceCubit();
  addTearDown(cubit.close);
  await pumpConstellationBody(
    tester,
    cubit,
    size: size,
    locale: const Locale('en'),
  );
  await tester.pumpAndSettle();
  if (size == _wide) {
    expect(_node, findsOneWidget);
    expect(_person, findsOneWidget);
  }
  return cubit;
}

Future<void> _tapNode(WidgetTester tester, ConstellationCubit cubit) async {
  await tester.tap(_node);
  await tester.pump();
  await tester.pumpAndSettle();
  expect(cubit.state.selectedRequestId, _requestId);
  expect(_preview, findsOneWidget);
}

/// x where the right rail opens on a wide window (middle of the rail).
double _railCentreX(WidgetTester tester, Size size) {
  final tt = tester.element(find.byType(ConstellationBody)).tt;
  return size.width - tt.screenHPadding - tt.graphPersonContextWidth / 2;
}

void _expectUnder(Rect panel, Offset before) {
  expect(
    panel.contains(before),
    isTrue,
    reason:
        'test setup must park the node under the panel '
        '(node centre $before, panel $panel)',
  );
}

typedef _Camera = ({Offset translation, double scale});

_Camera _camera(ConstellationCubit cubit) => (
  translation: cubit.graphController.sceneToViewportLocal(Offset.zero),
  scale: cubit.graphController.cameraScale,
);

Finder get _handle => find.byKey(const Key('field.context_sheet.handle'));
Finder get _map => find.byType(InteractiveViewer);

Offset _stripCenter(WidgetTester tester) {
  final map = tester.getRect(_map);
  return Offset(map.center.dx, (map.top + tester.getTopLeft(_handle).dy) / 2);
}

void _expectCentered(WidgetTester tester, String id) {
  final marker = tester.getRect(_nodeFinder(id));
  final center = _stripCenter(tester);
  expect(marker.center.dx, closeTo(center.dx, 1), reason: 'map centre for $id');
  expect(
    marker.center.dy,
    closeTo(center.dy, 1),
    reason: 'visible strip for $id',
  );
  expect(marker.bottom, lessThanOrEqualTo(tester.getTopLeft(_handle).dy));
  expect(marker.top, greaterThanOrEqualTo(tester.getTopLeft(_map).dy));
}

Future<void> _parkLow(WidgetTester tester, ConstellationCubit cubit) =>
    _parkAtGlobal(
      tester,
      cubit,
      finder: _person,
      graphId: _personGraphId,
      target: const Offset(90, 490),
    );

Future<void> _tapPerson(
  WidgetTester tester,
  ConstellationCubit cubit,
  String id,
) async {
  await tester.tap(_nodeFinder(id));
  await tester.pumpAndSettle();
  expect(cubit.state.selectedPersonId, id);
  expect(_personPanel, findsOneWidget);
}

/// Capture progress now but check it after the interruption so that even
/// a missing second pan exercises the dismiss/drag path.
Future<double> _halfReveal(
  WidgetTester tester,
  ConstellationCubit cubit,
  String id, {
  required bool tap,
}) async {
  final before = _camera(cubit);
  final dx =
      tester.getRect(_map).center.dx - tester.getCenter(_nodeFinder(id)).dx;
  if (tap) {
    final marker = _nodeFinder(id);
    expect(marker.hitTestable(), findsOneWidget);
    await tester.tap(marker);
  } else {
    cubit.selectPerson(id);
  }
  // Lay out the panel and start the ticker without advancing the clock.
  await tester.pump();
  await tester.pump();
  for (var i = 0; i < 7; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(cubit.state.selectedPersonId, id);
  expect(_camera(cubit).scale, before.scale);
  expect(
    (tester.getCenter(_nodeFinder(id)) - _stripCenter(tester)).distance,
    greaterThan(1),
    reason: 'interrupt the pan before it arrives',
  );
  return (_camera(cubit).translation.dx - before.translation.dx) * dx.sign;
}

Future<void> _dismissPerson(WidgetTester tester, {required bool escape}) async {
  if (escape) {
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  } else {
    await tester.tap(find.byKey(TestIds.key(TestIds.graphPersonContextClose)));
  }
}

Future<_Camera> _fitAll(WidgetTester tester, ConstellationCubit cubit) async {
  await tester.tap(find.byKey(TestIds.key(TestIds.constellationFitAll)));
  await tester.pumpAndSettle();
  final fit = _camera(cubit);
  cubit.graphController.zoomBy(0.68 / fit.scale);
  await tester.pumpAndSettle();
  return fit;
}

void main() {
  group('Field inspection: reveal without zoom', () {
    testWidgets('phone centres each tapped person above the open sheet', (
      tester,
    ) async {
      await withInspectionMap(tester, (cubit) async {
        await _parkLow(tester, cubit);
        final scale = _camera(cubit).scale;
        for (final id in ['am', 'in']) {
          await _tapPerson(tester, cubit, id);
          _expectCentered(tester, id);
          expect(_camera(cubit).scale, scale);
        }
      });
    });

    testWidgets('phone re-centres above the measured expanded sheet', (
      tester,
    ) async {
      await withInspectionMap(tester, (cubit) async {
        await _parkLow(tester, cubit);
        final scale = _camera(cubit).scale;
        await _tapPerson(tester, cubit, _personId);
        final peek = tester.getTopLeft(_handle).dy;
        final before = tester.getCenter(_person);
        await tester.tap(_handle);
        await tester.pumpAndSettle();
        final top = tester.getTopLeft(_handle).dy;
        expect(top, lessThan(peek - 50));
        expect(tester.getCenter(_person).dy, lessThan(before.dy));
        _expectCentered(tester, _personId);
        expect(_camera(cubit).scale, scale);
      });
    });

    testWidgets('phone reveals a person picked elsewhere just like a tap', (
      tester,
    ) async {
      await withInspectionMap(tester, (cubit) async {
        await _parkLow(tester, cubit);
        final scale = _camera(cubit).scale;
        await _tapPerson(tester, cubit, _personId);
        final tapped = _camera(cubit);
        cubit.selectPerson(null);
        await tester.pumpAndSettle();
        await _parkLow(tester, cubit);
        cubit.selectPerson(_personId);
        await tester.pumpAndSettle();
        expect(_personPanel, findsOneWidget);
        _expectCentered(tester, _personId);
        expect(_camera(cubit).scale, scale);
        expect(
          (_camera(cubit).translation - tapped.translation).distance,
          lessThanOrEqualTo(1),
        );
      });
    });

    testWidgets(
      'reduced motion reaches the phone target in one frame and stays there',
      (tester) async {
        await withInspectionMap(tester, (cubit) async {
          await _parkLow(tester, cubit);
          final graph = cubit.graphController;
          final scale = graph.cameraScale;
          final start = _camera(cubit);
          final samples = <_Camera>[];
          void record() {
            final camera = _camera(cubit);
            if (samples.isNotEmpty || camera != start) samples.add(camera);
          }

          graph.cameraRevision.addListener(record);
          cubit.selectPerson(_personId);
          await tester.pump();
          final first = _camera(cubit);
          // A post-layout camera write can precede the next paint. Project
          // the marker with that first frame's camera, not a stale RenderBox.
          final projected =
              tester.getTopLeft(_map) + _viewportOf(cubit, _personGraphId);
          expect(
            (projected - _stripCenter(tester)).distance,
            lessThanOrEqualTo(1),
          );
          expect(first.scale, scale);
          for (var i = 0; i < 14; i++) {
            await tester.pump(const Duration(milliseconds: 20));
            expect(_camera(cubit), first);
          }
          graph.cameraRevision.removeListener(record);
          expect(samples, isNotEmpty);
          expect(samples, everyElement(first));
          _expectCentered(tester, _personId);
        }, reduceMotion: true);
      },
    );

    for (final escape in [false, true]) {
      testWidgets(
        '${escape ? 'Escape' : 'Close'} during a second marker reveal freezes the interrupted camera',
        (tester) async {
          await withInspectionMap(tester, (cubit) async {
            await _parkLow(tester, cubit);
            final first = await _halfReveal(
              tester,
              cubit,
              _personId,
              tap: true,
            );
            final second = await _halfReveal(tester, cubit, 'in', tap: true);
            final interrupted = _camera(cubit);
            await _dismissPerson(tester, escape: escape);
            await tester.pump();
            expect(cubit.state.hasContextPanel, isFalse);
            final dismissed = _camera(cubit);
            expect(dismissed, interrupted);
            await tester.pump(const Duration(milliseconds: 600));
            expect(_camera(cubit), dismissed);
            expect(_personPanel, findsNothing);
            expect(
              first,
              greaterThan(0),
              reason: 'first marker started a reveal',
            );
            expect(
              second,
              greaterThan(0),
              reason: 'camera turned towards the second marker',
            );
          });
        },
      );
    }

    testWidgets('a manual pan takes over a running second reveal', (
      tester,
    ) async {
      await withInspectionMap(tester, (cubit) async {
        await _parkLow(tester, cubit);
        await _tapPerson(tester, cubit, _personId);
        final progress = await _halfReveal(tester, cubit, 'in', tap: false);
        final before = _camera(cubit);
        await tester.dragFrom(const Offset(55, 80), const Offset(60, 0));
        await tester.pump();
        final dragged = _camera(cubit);
        expect(dragged.translation.dx, greaterThan(before.translation.dx));
        expect(dragged.scale, before.scale);
        await tester.pump(const Duration(milliseconds: 600));
        expect(_camera(cubit), dragged);
        expect(cubit.state.selectedPersonId, 'in');
        expect(
          progress,
          greaterThan(0),
          reason: 'drag interrupts a moving camera',
        );
      });
    });

    for (final escape in [false, true]) {
      testWidgets(
        '${escape ? 'Escape' : 'Close'} preserves the completed phone reveal instead of fitting',
        (tester) async {
          await withInspectionMap(tester, (cubit) async {
            final fit = await _fitAll(tester, cubit);
            await _parkLow(tester, cubit);
            final scale = _camera(cubit).scale;
            await _tapPerson(tester, cubit, _personId);
            final revealed = _camera(cubit);
            final center = tester.getCenter(_person);
            final target = _stripCenter(tester);
            var fits = 0;
            cubit.fieldFitChanges.addListener(() => fits++);
            await _dismissPerson(tester, escape: escape);
            await tester.pumpAndSettle();
            await tester.pump(const Duration(milliseconds: 600));
            expect(_personPanel, findsNothing);
            expect(cubit.state.hasContextPanel, isFalse);
            expect(fits, 0);
            expect(_camera(cubit), revealed);
            expect(revealed.translation, isNot(fit.translation));
            expect(revealed.scale, scale);
            expect(
              (center - target).distance,
              lessThanOrEqualTo(1),
              reason: 'preserve the centred reveal, not the pre-selection view',
            );
          });
        },
      );
    }

    testWidgets(
      'opening and closing the keyboard never fits or zooms the inspected Field',
      (tester) async {
        await withInspectionMap(tester, (cubit) async {
          addTearDown(tester.view.resetViewInsets);
          final fit = await _fitAll(tester, cubit);
          await _parkLow(tester, cubit);
          final scale = _camera(cubit).scale;
          await _tapPerson(tester, cubit, _personId);
          final height = tester.getSize(_map).height;
          final samples = <_Camera>[];
          var fits = 0;
          cubit.fieldFitChanges.addListener(() => fits++);
          cubit.graphController.cameraRevision.addListener(
            () => samples.add(_camera(cubit)),
          );
          for (final bottom in [300.0, 0.0]) {
            tester.view.viewInsets = FakeViewPadding(bottom: bottom);
            await tester.pumpAndSettle();
            expect(tester.getSize(_map).height, closeTo(height - bottom, 1));
            expect(cubit.state.selectedPersonId, _personId);
            samples.add(_camera(cubit));
          }
          expect(fits, 0);
          for (final sample in samples) {
            expect(sample.scale, scale);
            expect(sample.translation, isNot(fit.translation));
          }
          _expectCentered(tester, _personId);
        });
      },
    );

    testWidgets(
      'a search pick supersedes a person reveal and keeps its own framing',
      (tester) async {
        final cubit = await _pump(tester);
        await _parkAtGlobal(
          tester,
          cubit,
          finder: _person,
          graphId: _personGraphId,
          target: Offset(_railCentreX(tester, _wide), _wide.height / 2),
        );
        final before = _camera(cubit);
        cubit.selectPerson(_personId);
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 140));
        final moving = _camera(cubit);
        final insets = cubit.fieldCameraViewportInsets(
          tester.element(_map),
          contextPanelVisible: true,
        );
        cubit.focusFieldSearchBeacon(
          beaconId: _requestId,
          authorId: 'in',
          hidden: false,
          insets: insets,
        );
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 600));
        expect(cubit.state.selectedRequestId, _requestId);
        expect(_preview, findsOneWidget);
        final usable = insets.deflateRect(Offset.zero & tester.getSize(_map));
        expect(
          (_viewportOf(cubit, _requestGraphId) - usable.center).distance,
          lessThanOrEqualTo(1),
        );
        expect(
          moving.translation.dx,
          lessThan(before.translation.dx),
          reason: 'search must take over a running pan',
        );
      },
    );

    for (final size in [_wide, const Size(900, 1100)]) {
      testWidgets(
        '$size leaves a clear person still and pans only to the rail for a covered person',
        (tester) async {
          await withInspectionMap(tester, (cubit) async {
            await _parkAtGlobal(
              tester,
              cubit,
              finder: _person,
              graphId: _personGraphId,
              target: Offset(size.width * 0.25, size.height / 2),
            );
            final clear = _camera(cubit);
            cubit.selectPerson(_personId);
            await tester.pumpAndSettle();
            final panel = tester.getRect(_personPanel);
            expect(tester.getRect(_person).right, lessThan(panel.left));
            expect(_camera(cubit), clear);
            cubit.selectPerson(null);
            await tester.pumpAndSettle();

            await _tapPerson(tester, cubit, _personId);
            expect(_camera(cubit), clear);
            cubit.selectPerson(null);
            await tester.pumpAndSettle();

            final second = _nodeFinder('in');
            final target = Offset(panel.center.dx, size.height / 2);
            _expectUnder(panel, target);
            _Camera? picked;
            for (final tap in [false, true]) {
              await _parkAtGlobal(
                tester,
                cubit,
                finder: second,
                graphId: '${TenturaGraphNodeKind.fieldPerson}:in',
                target: target,
              );
              final before = _camera(cubit);
              if (tap) {
                await _tapPerson(tester, cubit, 'in');
              } else {
                cubit.selectPerson('in');
                await tester.pumpAndSettle();
              }
              final after = _camera(cubit);
              expect(after.scale, before.scale);
              expect(after.translation.dy, before.translation.dy);
              final marker = tester.getRect(second);
              final map = tester.getRect(_map);
              final rail = tester.getRect(_personPanel);
              final tt = tester.element(_map).tt;
              // Leave room for the column of camera buttons and its edge gap,
              // not a second column or a gratuitous pan to the map centre.
              final edge =
                  rail.left - tt.screenHPadding - tt.buttonHeight - tt.rowGap;
              expect(
                marker.right,
                inInclusiveRange(edge - tt.rowGap * 2, edge + 1),
              );
              expect(marker.left, greaterThanOrEqualTo(map.left));
              expect(marker.top, greaterThanOrEqualTo(map.top));
              expect(marker.bottom, lessThanOrEqualTo(map.bottom));
              if (picked != null) expect(after, picked);
              picked = after;
              cubit.selectPerson(null);
              await tester.pumpAndSettle();
            }
          }, size: size);
        },
      );
    }
  });

  group('request preview keeps the selected node visible (#458)', () {
    testWidgets('a node under the side sheet is panned beside it', (
      tester,
    ) async {
      final cubit = await _pump(tester);
      await _parkAtGlobal(
        tester,
        cubit,
        finder: _node,
        graphId: _requestGraphId,
        target: Offset(_railCentreX(tester, _wide), _wide.height / 2),
      );
      final scaleBefore = cubit.graphController.cameraScale;
      final centreBefore = tester.getCenter(_node);

      await _tapNode(tester, cubit);

      final panel = tester.getRect(_preview);
      _expectUnder(panel, centreBefore);

      final node = tester.getRect(_node);
      expect(
        node.right,
        lessThanOrEqualTo(panel.left),
        reason:
            'the selected node must sit beside the preview sheet, not under '
            'it (node $node, sheet $panel)',
      );
      expect(node.left, greaterThanOrEqualTo(0));
      expect(node.top, greaterThanOrEqualTo(0));
      expect(node.bottom, lessThanOrEqualTo(_wide.height));
      expect(
        cubit.graphController.cameraScale,
        closeTo(scaleBefore, 0.001),
        reason: 'revealing the node pans the camera; it must not zoom',
      );
    });

    testWidgets('a node already clear of the sheet does not move the camera', (
      tester,
    ) async {
      final cubit = await _pump(tester);
      await _parkAtGlobal(
        tester,
        cubit,
        finder: _node,
        graphId: _requestGraphId,
        target: Offset(_wide.width * 0.3, _wide.height / 2),
      );
      final scaleBefore = cubit.graphController.cameraScale;
      final centreBefore = tester.getCenter(_node);

      await _tapNode(tester, cubit);

      final panel = tester.getRect(_preview);
      expect(tester.getRect(_node).right, lessThanOrEqualTo(panel.left));
      final centreAfter = tester.getCenter(_node);
      expect(
        (centreAfter - centreBefore).distance,
        lessThan(1),
        reason: 'no recentring when the node is already visible',
      );
      expect(cubit.graphController.cameraScale, closeTo(scaleBefore, 0.001));
    });

    testWidgets('a person under the context panel is panned beside it', (
      tester,
    ) async {
      final cubit = await _pump(tester);
      await _parkAtGlobal(
        tester,
        cubit,
        finder: _person,
        graphId: _personGraphId,
        target: Offset(_railCentreX(tester, _wide), _wide.height / 2),
      );
      final scaleBefore = cubit.graphController.cameraScale;
      final centreBefore = tester.getCenter(_person);

      await tester.tap(_person);
      await tester.pump();
      await tester.pumpAndSettle();
      expect(cubit.state.selectedPersonId, _personId);
      expect(_personPanel, findsOneWidget);

      final panel = tester.getRect(_personPanel);
      _expectUnder(panel, centreBefore);

      final node = tester.getRect(_person);
      expect(
        node.right,
        lessThanOrEqualTo(panel.left),
        reason:
            'the selected person must sit beside the context panel, not '
            'under it (node $node, panel $panel)',
      );
      expect(node.left, greaterThanOrEqualTo(0));
      expect(node.top, greaterThanOrEqualTo(0));
      expect(node.bottom, lessThanOrEqualTo(_wide.height));
      expect(
        cubit.graphController.cameraScale,
        closeTo(scaleBefore, 0.001),
        reason: 'revealing the person pans the camera; it must not zoom',
      );
    });

    testWidgets('the reveal pan animates instead of jumping', (tester) async {
      final cubit = await _pump(tester);
      await _parkAtGlobal(
        tester,
        cubit,
        finder: _node,
        graphId: _requestGraphId,
        target: Offset(_railCentreX(tester, _wide), _wide.height / 2),
      );
      final scaleBefore = cubit.graphController.cameraScale;
      final start = _viewportOf(cubit, _requestGraphId);

      // Sample the camera frame by frame from the tap on (2 s at ~60 fps
      // covers a double-tap disambiguation delay plus the pan).
      await tester.tap(_node);
      await tester.pump();
      final samples = <Offset>[_viewportOf(cubit, _requestGraphId)];
      final scales = <double>[cubit.graphController.cameraScale];
      for (var i = 0; i < 120; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        samples.add(_viewportOf(cubit, _requestGraphId));
        scales.add(cubit.graphController.cameraScale);
      }
      await tester.pumpAndSettle();
      expect(cubit.state.selectedRequestId, _requestId);
      final end = _viewportOf(cubit, _requestGraphId);

      final travel = (end - start).distance;
      expect(
        travel,
        greaterThan(20),
        reason: 'the node under the sheet must be panned into view',
      );

      final firstMoved = samples.firstWhere(
        (s) => (s - start).distance > 1,
        orElse: () => end,
      );
      expect(
        (firstMoved - end).distance,
        greaterThan(1),
        reason:
            'the first frame that moves the camera must not already be the '
            'final position (a jump); start $start, end $end',
      );

      final between = samples.where(
        (s) => (s - start).distance > 1 && (s - end).distance > 1,
      );
      expect(
        between,
        isNotEmpty,
        reason: 'at least one frame must show the camera mid-pan',
      );
      for (final s in between) {
        // A pan moves along the straight line from start to end.
        expect(
          (s - start).distance + (s - end).distance,
          lessThan(travel + 2),
          reason: 'mid-pan frame $s is off the start→end line',
        );
      }
      for (final scale in scales) {
        expect(
          scale,
          closeTo(scaleBefore, 0.001),
          reason: 'the animated reveal pans; it must never zoom',
        );
      }
    });

    testWidgets('375×667 and 360×640 revealPanFor succeeds at peek', (
      tester,
    ) async {
      for (final size in [kPhoneSurface, const Size(360, 640)]) {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final cubit = await _pump(tester, size: size);
        final compactNode = _nodeFinder(_compactRequestId);
        if (compactNode.evaluate().isEmpty) {
          cubit.graphController.jumpToPosition(
            _sceneOf(cubit, _compactRequestGraphId),
          );
          await tester.pumpAndSettle();
        }
        await tester.tap(compactNode);
        await tester.pumpAndSettle();
        final context = tester.element(find.byType(ConstellationBody));
        final tt = context.tt;
        final mapH = size.height - tt.appBarHeight - tt.bottomNavHeight;
        final insets = cubit.fieldCameraViewportInsets(
          context,
          contextPanelVisible: true,
          compactSheetHeight: mapH * tt.fieldSheetPeekFraction,
        );
        final payload = cubit
            .graphController
            .renderSnapshot
            .topology
            .nodesById
            .values
            .map((n) => n.payload)
            .whereType<FieldBeaconNode>()
            .firstWhere((b) => b.request?.id == _compactRequestId);
        expect(
          cubit.revealPanFor(payload, insets: insets, centreVertically: true),
          isNotNull,
        );
        cubit.selectRequest(null);
        await tester.pumpAndSettle();
      }
    });

    testWidgets('compact: a node under the bottom sheet ends up above it', (
      tester,
    ) async {
      final cubit = await _pump(tester, size: _compact);
      final compactNode = _nodeFinder(_compactRequestId);
      if (compactNode.evaluate().isEmpty) {
        // Off-screen nodes are culled; centre it (pan only) so it is built.
        cubit.graphController.jumpToPosition(
          _sceneOf(cubit, _compactRequestGraphId),
        );
        await tester.pumpAndSettle();
      }
      expect(compactNode, findsOneWidget);
      // Low in the window: the bottom-docked preview will open over it.
      await _parkAtGlobal(
        tester,
        cubit,
        finder: compactNode,
        graphId: _compactRequestGraphId,
        target: Offset(_compact.width / 2, _compact.height - 120),
      );
      final scaleBefore = cubit.graphController.cameraScale;
      final centreBefore = tester.getCenter(compactNode);

      await tester.tap(compactNode);
      await tester.pump();
      await tester.pumpAndSettle();
      expect(cubit.state.selectedRequestId, _compactRequestId);
      expect(_preview, findsOneWidget);

      final panel = tester.getRect(_preview);
      _expectUnder(panel, centreBefore);

      final node = tester.getRect(compactNode);
      expect(
        node.bottom,
        lessThanOrEqualTo(panel.top),
        reason:
            'the selected node must sit above the bottom sheet, not under '
            'it (node $node, sheet $panel)',
      );
      expect(node.top, greaterThanOrEqualTo(0));
      expect(node.left, greaterThanOrEqualTo(0));
      expect(node.right, lessThanOrEqualTo(_compact.width));
      expect(
        cubit.graphController.cameraScale,
        closeTo(scaleBefore, 0.001),
        reason: 'revealing the node pans the camera; it must not zoom',
      );
    });
  });
}
