import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura_root/domain/constellation/constellation_layout.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/domain/constellation_minimap.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_camera_controls.dart';
import 'package:tentura/features/graph/ui/util/graph_scene_ids.dart';
import 'package:tentura/ui/test_ids.dart';
import '../../support/phone_surface.dart';
import 'fixtures/constellation_field_test_harness.dart';
import 'fixtures/floating_field_test_harness.dart';
import 'fixtures/constellation_reference_fixture.dart';
import 'package:tentura/features/constellation/ui/util/constellation_tap_resolver.dart';
import 'dart:math' as math;

Matrix4 _cameraMatrix(WidgetTester tester) {
  final viewer = tester.widget<InteractiveViewer>(
    find.byType(InteractiveViewer),
  );
  return viewer.transformationController!.value.clone();
}

Rect _usableViewport(
  WidgetTester tester,
  ConstellationCubit cubit, {
  required bool contextPanelVisible,
}) {
  final context = tester.element(find.byType(ConstellationBody));
  final insets = cubit.fieldCameraViewportInsets(
    context,
    contextPanelVisible: contextPanelVisible,
  );
  final pixel = cubit.graphController.viewportSize!;
  return Rect.fromLTRB(
    insets.left,
    insets.top,
    pixel.width - insets.right,
    pixel.height - insets.bottom,
  );
}

Rect _sceneNodeRect(ConstellationCubit cubit, String graphId) {
  final snapshot = cubit.graphController.renderSnapshot;
  final point = snapshot.resolvePosition(graphId);
  final sceneNode = snapshot.topology.nodesById[graphId];
  if (point == null || sceneNode == null) {
    return Rect.zero;
  }
  final bounds = constellationPlacedNodeBounds(
    centre: (x: point.x, y: point.y),
    footprint: cubit.layoutFootprints[graphId],
    size: (
      width: sceneNode.size.width,
      height: sceneNode.size.height,
    ),
  );
  return Rect.fromLTRB(
    bounds.left,
    bounds.top,
    bounds.right,
    bounds.bottom,
  );
}

void _expectFootprintsInsideUsable(
  WidgetTester tester,
  ConstellationCubit cubit, {
  required bool contextPanelVisible,
}) {
  final controller = cubit.graphController;
  final usable = _usableViewport(
    tester,
    cubit,
    contextPanelVisible: contextPanelVisible,
  );
  for (final graphId in controller.renderSnapshot.topology.nodesById.keys) {
    if (controller.renderSnapshot.resolvePosition(graphId) == null) {
      continue;
    }
    final sceneRect = _sceneNodeRect(cubit, graphId);
    final topLeft = controller.sceneToViewportLocal(sceneRect.topLeft);
    final bottomRight = controller.sceneToViewportLocal(sceneRect.bottomRight);
    final viewportRect = Rect.fromPoints(topLeft, bottomRight);
    expect(
      usable.left - 1,
      lessThanOrEqualTo(viewportRect.left),
      reason: '$graphId left outside usable',
    );
    expect(
      usable.top - 1,
      lessThanOrEqualTo(viewportRect.top),
      reason: '$graphId top outside usable',
    );
    expect(
      viewportRect.right,
      lessThanOrEqualTo(usable.right + 1),
      reason: '$graphId right outside usable',
    );
    expect(
      viewportRect.bottom,
      lessThanOrEqualTo(usable.bottom + 1),
      reason: '$graphId bottom outside usable',
    );
  }
}

void _expectFitAllFramingPolicy(
  WidgetTester tester,
  ConstellationCubit cubit, {
  required bool contextPanelVisible,
}) {
  expect(cubit.graphController.cameraScale, lessThanOrEqualTo(1.0));
  expectEveryFieldNodeBodyInSafeRectForTests(cubit);
}

Future<void> _disorientCamera(ConstellationCubit cubit) async {
  final controller = cubit.graphController;
  controller.zoomBy(0.3);
  const egoGraphId = '${TenturaGraphNodeKind.fieldPerson}:ego';
  final egoPoint = controller.renderSnapshot.resolvePosition(egoGraphId);
  if (egoPoint != null) {
    controller.jumpToPosition(
      Offset(egoPoint.x + 280, egoPoint.y + 220),
    );
  }
}

List<ConstellationAnchor> _pinnedReferenceAnchors() {
  final loadedAt = DateTime.utc(2026, 9, 9, 12);
  final revision = ConstellationAnchorRevision(BigInt.one);
  return [
    ConstellationAnchor(
      target: ConstellationAnchorTarget.person('am'),
      position: const ConstellationAnchorPosition(
        xUnits: 4,
        yUnits: -2,
        coordinateSpaceVersion: 1,
      ),
      revision: revision,
      placedAt: loadedAt,
    ),
    ConstellationAnchor(
      target: ConstellationAnchorTarget.beacon('req-in-2'),
      position: const ConstellationAnchorPosition(
        xUnits: -3,
        yUnits: 4,
        coordinateSpaceVersion: 1,
      ),
      revision: revision,
      placedAt: loadedAt,
    ),
  ];
}

Rect _globalRect(WidgetTester tester, Finder finder) {
  return tester.getTopLeft(finder) & tester.getSize(finder);
}

Iterable<Rect> _placedLabelRects(WidgetTester tester) sync* {
  for (final id in ['fp:ego', 'fp:am', 'fp:in', 'fp:sm']) {
    final finder = find.byKey(ValueKey('constellation.label.$id'));
    if (finder.evaluate().isEmpty) {
      continue;
    }
    yield _globalRect(tester, finder);
  }
  for (final id in [
    'fr:req-ego-1',
    'fr:req-in-2',
    'fr:req-am-1',
    'fr:req-sm-1',
  ]) {
    final finder = find.byKey(ValueKey('constellation.label.$id'));
    if (finder.evaluate().isEmpty) {
      continue;
    }
    yield _globalRect(tester, finder);
  }
}

void _expectBadgeUpperCorner({
  required Rect badgeRect,
  required Rect bodyRect,
  required bool onEndSide,
}) {
  expect(badgeRect.center.dy, lessThan(bodyRect.center.dy));
  if (onEndSide) {
    expect(badgeRect.center.dx, greaterThan(bodyRect.center.dx));
  } else {
    expect(badgeRect.center.dx, lessThan(bodyRect.center.dx));
  }
  expect(badgeRect.bottom, lessThanOrEqualTo(bodyRect.bottom + 0.5));
}

Finder _nodeStack(Finder bodyFinder) {
  return find.ancestor(
    of: bodyFinder,
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is Stack &&
          widget.clipBehavior == Clip.none &&
          widget.alignment == Alignment.center,
    ),
  );
}

final class _NonLinearTextScaler extends TextScaler {
  @override
  double get textScaleFactor => 1.0;

  @override
  double scale(double fontSize) => math.min(fontSize * 2, fontSize + 6);

  @override
  TextScaler clamp({double minScaleFactor = 0, double maxScaleFactor = 4}) =>
      this;
}

void main() {
  group(floatingFieldTestGroup, () {
    for (final brightness in Brightness.values) {
      for (final size in floatingFieldSurfaces) {
        testWidgets(
          'camera tools keep 48 px targets and neutral floating surfaces (${brightness.name}, ${size.width})',
          (tester) async {
            final cubit = await loadReferenceCubit();
            addTearDown(cubit.close);
            await pumpConstellationBody(
              tester,
              cubit,
              size: size,
              theme: floatingFieldTheme(brightness),
              arrangeV2Enabled: true,
              disableAnimations: true,
            );
            final graph = cubit.graphController;
            graph.zoomBy(1.2 / graph.cameraScale);
            graph.jumpToPosition(
              graph.viewportLocalToScene(Offset.zero) +
                  const Offset(2400, 1800),
            );
            await tester.pumpAndSettle();
            const toggleKey = Key('constellation.minimap.toggle');
            final toggle = find.byKey(toggleKey);
            final minimap = find.byKey(const Key('constellation.minimap'));
            if (minimap.evaluate().isNotEmpty) {
              await tester.tap(toggle);
              await tester.pumpAndSettle();
            }
            expect(minimap, findsNothing);

            final observed = <String, Object>{};
            final expected = <String, Object>{};
            void checkControl(Key key, {bool active = false}) {
              final control = find.byKey(key);
              final context = tester.element(control);
              final icon = tester.element(
                find.descendant(of: control, matching: find.byType(Icon)),
              );
              final glyph =
                  (icon.widget as Icon).color ?? IconTheme.of(icon).color;
              final bounds = tester.getRect(control);
              final matchingBounds = find
                  .ancestor(of: control, matching: floatingSurfaceWidgets())
                  .evaluate()
                  .where((e) {
                    final box = e.findRenderObject();
                    return box is RenderBox &&
                        box.hasSize &&
                        (box.localToGlobal(Offset.zero) & box.size) == bounds;
                  })
                  .toSet();
              final surfaces = [
                ...floatingSurfaces(floatingControlSurfaces(control)),
                ...floatingSurfaces(
                  find.byElementPredicate(matchingBounds.contains),
                ),
              ];
              final name = active ? '$key (expanded)' : '$key';
              observed[name] = [
                bounds.size,
                glyph,
                surfaces.map((s) => s.fill),
                surfaces.map((s) => s.shadows),
              ];
              expected[name] = [
                const Size.square(48),
                context.tt.icon,
                contains(active ? context.tt.selection : context.tt.card),
                paintsFloatingShadow(brightness),
              ];
            }

            for (final key in [
              TestIds.key(TestIds.constellationFitAll),
              TestIds.key(TestIds.constellationCenterOnMe),
              const Key('constellation.camera.arrange'),
              toggleKey,
            ]) {
              checkControl(key);
            }
            await tester.tap(toggle);
            await tester.pumpAndSettle();
            expect(minimap, findsOneWidget);
            checkControl(toggleKey, active: true);
            expect(observed, expected);
          },
        );
      }
    }
  });

  group('ConstellationCameraControls', () {
    testWidgets('cameraViewportInsets leaves a gap past the FAB column (#1034)', (
      tester,
    ) async {
      final cubit = await loadReferenceCubit();
      addTearDown(cubit.close);
      await pumpConstellationBody(tester, cubit);
      await tester.pumpAndSettle();

      final element = tester.element(find.byType(ConstellationBody));
      final context = element as BuildContext;
      final media = MediaQuery.of(context);
      final tt = context.tt;
      final insets = cubit.fieldCameraViewportInsets(
        context,
        contextPanelVisible: false,
      );
      expect(
        insets.right,
        media.padding.right + tt.screenHPadding + tt.buttonHeight + tt.rowGap,
        reason:
            'fit/recenter must reserve the full camera column plus breathing room',
      );
      expect(
        insets.top,
        media.padding.top + tt.rowGap,
        reason: '1055 U2 drops the full-width FAB band from the top inset',
      );
    });

    testWidgets(
      'compact phone keeps minimap collapsed by default (#1055 U2)',
      (tester) async {
        await usePhoneSurface(tester);
        final cubit = await loadReferenceCubit();
        addTearDown(cubit.close);
        await pumpConstellationBody(
          tester,
          cubit,
          size: kPhoneSurface,
          locale: const Locale('ru'),
        );
        await tester.pumpAndSettle();
        expect(cubit.fieldCameraMinimapExpanded, isFalse);
      },
    );

    testWidgets(
      'expanded minimap reserves minimap block in bottom inset (#1055 U2, 375 RU)',
      (tester) async {
        await usePhoneSurface(tester);
        final cubit = await loadReferenceCubit();
        addTearDown(cubit.close);
        await pumpConstellationBody(
          tester,
          cubit,
          size: kPhoneSurface,
          locale: const Locale('ru'),
        );
        await tester.pumpAndSettle(const Duration(milliseconds: 400));
        cubit.graphController.zoomBy(
          0.6 / cubit.graphController.cameraScale,
        );
        await tester.pumpAndSettle();

        final context = tester.element(find.byType(ConstellationBody));
        final tt = context.tt;
        final media = MediaQuery.of(context);
        final bottomChrome = cubit.fieldCameraBottomChromeHeight;

        final collapsed = cubit.fieldCameraViewportSnapshotForTest;
        expect(
          find.byKey(const Key('constellation.minimap.toggle')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('constellation.minimap.toggle')));
        await tester.pumpAndSettle();
        expect(cubit.fieldCameraMinimapExpanded, isTrue);

        final expanded = cubit.fieldCameraViewportSnapshotForTest;
        final minimapBlock =
            tt.buttonHeight +
            tt.tightGap * 2 +
            kConstellationMinimapSize +
            tt.rowGap * 2;
        final expectedBottom =
            media.padding.bottom + math.max(bottomChrome, minimapBlock);
        expect(expanded.bottom, closeTo(expectedBottom, 1));
        expect(
          expanded.bottom - collapsed.bottom,
          closeTo(math.max(0, minimapBlock - bottomChrome), 1),
        );

        await tester.tap(find.byKey(TestIds.key(TestIds.constellationFitAll)));
        await tester.pump();
        _expectFitAllFramingPolicy(
          tester,
          cubit,
          contextPanelVisible: false,
        );
      },
    );

    testWidgets('fit whole field after zoom and pan', (tester) async {
      final cubit = await loadReferenceCubit();
      addTearDown(cubit.close);

      await pumpConstellationBody(tester, cubit);
      await tester.pumpAndSettle();

      await _disorientCamera(cubit);
      await tester.pump();

      await tester.tap(find.byKey(TestIds.key(TestIds.constellationFitAll)));
      await tester.pump();

      _expectFitAllFramingPolicy(tester, cubit, contextPanelVisible: false);
    });

    testWidgets('center on ego restores scale and centres in usable region', (
      tester,
    ) async {
      final cubit = await loadReferenceCubit();
      addTearDown(cubit.close);

      await pumpConstellationBody(tester, cubit);
      await tester.pumpAndSettle();

      await _disorientCamera(cubit);
      await tester.pump();

      await tester.tap(
        find.byKey(TestIds.key(TestIds.constellationCenterOnMe)),
      );
      await tester.pump();

      expect(cubit.graphController.cameraScale, closeTo(1.0, 0.001));
      final usable = _usableViewport(tester, cubit, contextPanelVisible: false);
      const egoGraphId = '${TenturaGraphNodeKind.fieldPerson}:ego';
      final egoScene = cubit.graphController.renderSnapshot.resolvePosition(
        egoGraphId,
      )!;
      final egoViewport = cubit.graphController.sceneToViewportLocal(
        Offset(egoScene.x, egoScene.y),
      );
      expect(egoViewport.dx, closeTo(usable.center.dx, 0.5));
      expect(egoViewport.dy, closeTo(usable.center.dy, 0.5));
    });

    testWidgets('controls disabled during draggingExisting', (tester) async {
      final cubit = await loadReferenceCubit();
      addTearDown(cubit.close);

      await pumpConstellationBody(tester, cubit);
      await tester.pumpAndSettle();

      await _disorientCamera(cubit);
      await tester.pump();
      final matrixBefore = _cameraMatrix(tester);

      cubit.beginDragExisting(
        target: ConstellationAnchorTarget.person('am'),
      );
      await tester.pump();

      final fitButton = tester.widget<IconButton>(
        find.byKey(TestIds.key(TestIds.constellationFitAll)),
      );
      final centerButton = tester.widget<IconButton>(
        find.byKey(TestIds.key(TestIds.constellationCenterOnMe)),
      );
      expect(fitButton.onPressed, isNull);
      expect(centerButton.onPressed, isNull);

      await tester.tap(find.byKey(TestIds.key(TestIds.constellationFitAll)));
      await tester.tap(
        find.byKey(TestIds.key(TestIds.constellationCenterOnMe)),
      );
      await tester.pump();

      expect(
        _cameraMatrix(tester).storage,
        matrixBefore.storage,
      );
    });

    testWidgets('single-node ego-only field fits without degenerate crash', (
      tester,
    ) async {
      final field = ConstellationField(
        loadedAt: DateTime.utc(2026, 9, 9),
        context: '',
        peers: const [],
        edges: const [],
        requests: const [],
      );
      final cubit = await loadReferenceCubit(field: field);
      addTearDown(cubit.close);

      await pumpConstellationBody(tester, cubit);
      await tester.pumpAndSettle();

      cubit.dismissFieldHoldHint();
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(TestIds.key(TestIds.constellationFitAll)));
      await tester.pump();

      // Lone ego fits at 1:1 on the default harness surface with current chrome.
      expect(cubit.graphController.cameraScale, closeTo(1.0, 0.01));
      expect(tester.takeException(), isNull);
    });

    testWidgets('camera transform stable across field mutations', (
      tester,
    ) async {
      final cubit = await loadReferenceCubit();
      addTearDown(cubit.close);

      await pumpConstellationBody(tester, cubit);
      await tester.pumpAndSettle();

      final baseline = _cameraMatrix(tester);

      void expectUnchanged() {
        expect(
          _cameraMatrix(tester).storage,
          baseline.storage,
          reason: 'camera moved unexpectedly',
        );
      }

      // Expanding a person's overflow refits the camera on purpose (#459);
      // see 'expanding the overflow chip refits the camera'.
      cubit.setFilterCapabilitySlugs({'tools'});
      await tester.pumpAndSettle();
      expectUnchanged();

      cubit.setViewMode(ConstellationViewMode.text);
      await tester.pumpAndSettle();
      cubit.setViewMode(ConstellationViewMode.map);
      await tester.pumpAndSettle(const Duration(milliseconds: 400));
      expectUnchanged();

      await cubit.load();
      await tester.pumpAndSettle(const Duration(milliseconds: 400));
      expectUnchanged();
    });

    testWidgets('expanding the overflow chip refits the camera (#459)', (
      tester,
    ) async {
      final cubit = await loadReferenceCubit();
      addTearDown(cubit.close);

      await pumpConstellationBody(tester, cubit);
      await tester.pumpAndSettle();

      final controller = cubit.graphController;
      final idsBefore = controller.renderSnapshot.topology.nodesById.keys
          .toSet();

      // Zoom right in on the ego: the satellites revealed by the chip fan out
      // beyond the visible area unless the camera refits.
      const egoGraphId = '${TenturaGraphNodeKind.fieldPerson}:ego';
      final egoPoint = controller.renderSnapshot.resolvePosition(egoGraphId)!;
      final insets = cubit.fieldCameraViewportInsets(
        tester.element(find.byType(ConstellationBody)),
        contextPanelVisible: false,
      );
      for (var i = 0; i < 30 && controller.cameraScale < 2; i++) {
        controller.zoomBy(1.15);
      }
      controller.jumpToPosition(
        Offset(egoPoint.x, egoPoint.y),
        viewportInsets: insets,
      );
      await tester.pump();
      expect(controller.cameraScale, closeTo(2.0, 0.02));

      final chip = find.byKey(const Key('constellation.overflow.ego'));
      expect(chip, findsOneWidget);
      expect(cubit.isSatelliteOverflowExpanded('ego'), isFalse);
      tester
          .widget<InkWell>(
            find.descendant(of: chip, matching: find.byType(InkWell)),
          )
          .onTap!();
      await tester.pumpAndSettle(const Duration(milliseconds: 400));
      expect(cubit.isSatelliteOverflowExpanded('ego'), isTrue);

      final revealed = controller.renderSnapshot.topology.nodesById.keys
          .toSet()
          .difference(idsBefore);
      expect(revealed, isNotEmpty, reason: 'expanding must reveal requests');

      final usable = _usableViewport(tester, cubit, contextPanelVisible: false);
      for (final graphId in {egoGraphId, ...revealed}) {
        final sceneRect = _sceneNodeRect(cubit, graphId);
        expect(sceneRect, isNot(Rect.zero), reason: '$graphId not placed');
        final viewportRect = Rect.fromPoints(
          controller.sceneToViewportLocal(sceneRect.topLeft),
          controller.sceneToViewportLocal(sceneRect.bottomRight),
        );
        final grown = usable.inflate(1);
        expect(
          viewportRect.left >= grown.left &&
              viewportRect.top >= grown.top &&
              viewportRect.right <= grown.right &&
              viewportRect.bottom <= grown.bottom,
          isTrue,
          reason: '$graphId at $viewportRect is outside $usable after expand',
        );
      }
    });
  });

  // --- merged from constellation_viewport_overlay_test.dart ---

  group('ConstellationViewportOverlay integration', () {
    testWidgets('sm label stays readable after zoom (UI-03)', (tester) async {
      final cubit = await loadReferenceCubit();
      addTearDown(cubit.close);

      await pumpConstellationBody(tester, cubit);
      await tester.pumpAndSettle();
      await frameConstellationFieldAtDistrictDetailForTests(tester, cubit);

      cubit.graphController.zoomBy(1.2);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      final label = find.byKey(const ValueKey('constellation.label.fp:sm'));
      expect(label, findsOneWidget);
      final context = tester.element(label);
      final role = Theme.of(context).textTheme.labelSmall;
      expect(role, isNotNull);
      final painter = TextPainter(
        text: TextSpan(style: role),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      );
      addTearDown(painter.dispose);
      expect(
        tester.getSize(label).height,
        greaterThanOrEqualTo(painter.preferredLineHeight - 0.01),
      );
      final text = tester.widget<Text>(
        find.descendant(of: label, matching: find.byType(Text)),
      );
      expect(text.style?.fontSize, role?.fontSize);
    });

    testWidgets('ego overflow chip tracks body pan', (tester) async {
      final cubit = await loadReferenceCubit();
      addTearDown(cubit.close);

      await pumpConstellationBody(tester, cubit);
      await tester.pumpAndSettle();
      await frameConstellationFieldAtCloseDetailForTests(tester, cubit);

      final chip = find.byKey(const Key('constellation.overflow.ego'));
      final egoBody = find.byKey(TestIds.key(TestIds.graphNode('ego')));
      expect(chip, findsOneWidget);
      expect(egoBody, findsOneWidget);

      final controller = cubit.graphController;
      const egoGraphId = '${TenturaGraphNodeKind.fieldPerson}:ego';
      final scenePoint = controller.renderSnapshot.resolvePosition(egoGraphId)!;
      final scene = Offset(scenePoint.x, scenePoint.y);

      final chipRectBefore = _globalRect(tester, chip);
      final bodyRectBefore = _globalRect(tester, egoBody);
      expect(
        (chipRectBefore.center - bodyRectBefore.center).distance,
        lessThan(2 * kMinInteractiveDimension + 80),
      );

      controller.jumpToPosition(scene + const Offset(100, 0));
      await tester.pumpAndSettle();

      final bodyViewport = controller.sceneToViewportLocal(scene);
      final chipCenter = _globalRect(tester, chip).center;
      expect(
        (chipCenter - bodyViewport).distance,
        lessThan(2 * kMinInteractiveDimension + 80),
      );
    });

    testWidgets('chip toggles expand and shows fewer copy', (tester) async {
      final cubit = await loadReferenceCubit();
      addTearDown(cubit.close);

      await pumpConstellationBody(
        tester,
        cubit,
        locale: const Locale('ru'),
      );
      await tester.pumpAndSettle();
      await frameConstellationFieldAtCloseDetailForTests(tester, cubit);

      final chip = find.byKey(const Key('constellation.overflow.ego'));
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(cubit.isSatelliteOverflowExpanded('ego'), isTrue);
      expect(find.text('Свернуть'), findsOneWidget);

      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(cubit.isSatelliteOverflowExpanded('ego'), isFalse);
    });

    testWidgets('no layout exceptions at text scale 2.0', (tester) async {
      final cubit = await loadReferenceCubit();
      addTearDown(cubit.close);

      await pumpConstellationBody(
        tester,
        cubit,
        textScale: 2.0,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('Constellation status badges (UI-14)', () {
    testWidgets('request status badges respect corner placement', (
      tester,
    ) async {
      final field = constellationReferenceField(
        anchors: _pinnedReferenceAnchors(),
      );
      final cubit = await loadReferenceCubit(field: field);
      addTearDown(cubit.close);
      final holder = ConstellationPresentationFrameHolder();

      await pumpConstellationBody(
        tester,
        cubit,
        presentationFrameHolder: holder,
      );
      await tester.pumpAndSettle();
      await frameConstellationFieldAtCloseDetailForTests(tester, cubit);

      final labelRects = _placedLabelRects(tester).toList();

      final amStack = _nodeStack(
        find.byKey(TestIds.key(TestIds.graphNode('am'))),
      );
      expect(
        find.descendant(
          of: amStack,
          matching: find.byKey(TestIds.key(TestIds.constellationPinMarker)),
        ),
        findsNothing,
      );

      final reqBody = find.byKey(TestIds.key(TestIds.graphNode('req-in-2')));
      final reqStack = _nodeStack(reqBody);
      expect(
        find.descendant(
          of: reqStack,
          matching: find.byKey(TestIds.key(TestIds.constellationPinMarker)),
        ),
        findsNothing,
      );
      final reqStatus = find.descendant(
        of: reqStack,
        matching: find.byKey(
          TestIds.key(TestIds.constellationRequestStatusMarker),
        ),
      );
      expect(reqStatus, findsOneWidget);
      _expectBadgeUpperCorner(
        badgeRect: _globalRect(tester, reqStatus),
        bodyRect: _globalRect(tester, reqBody),
        onEndSide: false,
      );

      for (final badgeRect in [_globalRect(tester, reqStatus)]) {
        for (final labelRect in labelRects) {
          expect(badgeRect.overlaps(labelRect), isFalse);
        }
      }

      final smStack = _nodeStack(
        find.byKey(TestIds.key(TestIds.graphNode('sm'))),
      );
      expect(
        find.descendant(
          of: smStack,
          matching: find.byKey(
            TestIds.key(TestIds.constellationRequestStatusMarker),
          ),
        ),
        findsNothing,
      );

      expect(holder.frame, isNotNull);
    });
  });

  // --- merged from constellation_label_budget_widget_test.dart ---

  testWidgets('body syncs dimensionless text scale ratio from TextScaler', (
    tester,
  ) async {
    final cubit = await loadReferenceCubit();
    addTearDown(cubit.close);

    await pumpConstellationBody(
      tester,
      cubit,
      textScaler: TextScaler.linear(1.0),
    );
    await tester.pump();
    expect(cubit.labelBudgetTextScaleForTest, 1.0);

    await pumpConstellationBody(
      tester,
      cubit,
      textScaler: TextScaler.linear(1.3),
    );
    await tester.pump();
    expect(cubit.labelBudgetTextScaleForTest, closeTo(1.3, 1e-9));

    final nonlinear = _NonLinearTextScaler();
    await pumpConstellationBody(
      tester,
      cubit,
      textScaler: nonlinear,
    );
    await tester.pump();
    final context = tester.element(find.byType(ConstellationBody));
    final reference =
        Theme.of(context).textTheme.labelSmall?.fontSize ??
        fail('The labelSmall role must declare a font size');
    expect(
      cubit.labelBudgetTextScaleForTest,
      closeTo(nonlinear.scale(reference) / reference, 1e-9),
    );
  });
}
