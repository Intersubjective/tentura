import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart'
    show HardwareKeyboard, LogicalKeyboardKey;

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/features/graph/domain/entity/edge_details.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/people_tags/ui/widget/add_to_tag_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/constellation/constellation_geometry.dart';

import 'package:tentura_root/domain/constellation/constellation_layout.dart';
import 'package:tentura_root/domain/constellation/constellation_formation_arrangement.dart';
import 'package:tentura_root/domain/constellation/constellation_sector_arrangement.dart';
import 'package:tentura_root/domain/constellation/layout/layout_geometry.dart';
import '../bloc/constellation_cubit.dart';
import '../bloc/constellation_selection_cubit.dart';
import '../util/layout_geometry_adapters.dart';
import 'constellation_tidied_snack_bar.dart';
import '../util/constellation_graph_scene.dart';

export '../bloc/constellation_selection_cubit.dart'
    show ConstellationSelectionCubit, maybeConstellationSelection;

/// Field multi-select (#642) and «Arrange in a sector» (#644) on the map.
///
/// Touch: the toolbar toggle turns a tap into "add to / remove from the
/// selection" (no long-press). Desktop: Shift-, Ctrl- or Cmd-click does the
/// same without the toggle, and a Shift-drag on the map draws a box that adds
/// everything inside it.

/// Handles a map node tap for the selection; true when the tap was used.
bool constellationSelectionTap(
  BuildContext context,
  ConstellationCubit cubit,
  NodeDetails node,
) {
  final selection = maybeConstellationSelection(context);
  if (selection == null || cubit.state.isComposing) return false;
  final state = selection.state;
  final picking = state.choosing || state.selecting;
  if (state.mode == ConstellationSelectionMode.sector ||
      (!picking && !ConstellationSelectionCubit.modifierHeld)) {
    return false;
  }
  final target = cubit.anchorTargetForNode(node);
  if (target != null) selection.toggle(target);
  // In select mode a tap on yourself does nothing rather than open.
  return target != null || picking;
}

/// App-bar toggle for select mode.
class ConstellationSelectionToggle extends StatelessWidget {
  const ConstellationSelectionToggle({super.key});

  @override
  Widget build(BuildContext context) {
    final selection = maybeConstellationSelection(context);
    if (selection == null) return const SizedBox.shrink();
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    return BlocBuilder<
      ConstellationSelectionCubit,
      ConstellationMultiSelection
    >(
      bloc: selection,
      buildWhen: (previous, current) => previous.selecting != current.selecting,
      // On/off is read as a toggle state, not only as "current" (#678).
      builder: (context, state) => MergeSemantics(
        child: Semantics(
          toggled: state.selecting,
          child: IconButton(
            key: const Key('constellation.app_bar.select'),
            tooltip: l10n.constellationSelectMany,
            isSelected: state.selecting,
            onPressed: () => selection.setSelecting(!state.selecting),
            icon: Icon(Icons.select_all, color: tt.icon),
            constraints: BoxConstraints(
              minWidth: tt.buttonHeight,
              minHeight: tt.buttonHeight,
            ),
          ),
        ),
      ),
    );
  }
}

/// The map layers of the selection, above the nodes: rings around selected
/// nodes, the Shift-drag box and, while editing, the sector and its handles.
class ConstellationSelectionLayers extends StatelessWidget {
  const ConstellationSelectionLayers({
    required this.cubit,
    this.hitsNode,
    this.onCanvasSecondary,
    this.onCanvasLongPress,
    super.key,
  });

  final ConstellationCubit cubit;

  /// The map's own tap hit test (labels included): a pointer it claims is
  /// left to the map, so a label tap still toggles its node.
  final bool Function(Offset local)? hitsNode;
  final ValueChanged<Offset>? onCanvasSecondary;
  final ValueChanged<Offset>? onCanvasLongPress;

  @override
  Widget build(BuildContext context) {
    final selection = maybeConstellationSelection(context);
    if (selection == null || cubit.state.isComposing) {
      return const SizedBox.shrink();
    }
    return BlocConsumer<
      ConstellationSelectionCubit,
      ConstellationMultiSelection
    >(
      bloc: selection,
      // A target the sector preview arranged was deselected, or left the
      // Field: the preview closed with nothing written, so say why.
      listenWhen: (previous, current) =>
          previous.sector != null &&
          current.sector == null &&
          current.isActive &&
          previous.targets.any((target) => !current.contains(target)),
      listener: (context, _) => showSnackBar(
        context,
        text: L10n.of(context)!.constellationArrangeCancelled,
      ),
      builder: (context, state) => Stack(
        fit: StackFit.expand,
        children: [
          if (state.arranging)
            IgnorePointer(
              child: _ArrangingLiftRings(cubit: cubit),
            ),
          if (state.activeTargets.isNotEmpty)
            IgnorePointer(
              child: _SelectionRings(
                cubit: cubit,
                targets: state.activeTargets,
              ),
            ),
          if (state.mode != ConstellationSelectionMode.sector)
            _BoxSelect(
              cubit: cubit,
              selection: selection,
              hitsNode: hitsNode,
              onCanvasSecondary: onCanvasSecondary,
              onCanvasLongPress: onCanvasLongPress,
            )
          else
            _SectorEditor(cubit: cubit, selection: selection),
        ],
      ),
    );
  }
}

class _SelectionRings extends StatelessWidget {
  const _SelectionRings({required this.cubit, required this.targets});

  final ConstellationCubit cubit;
  final Set<ConstellationAnchorTarget> targets;

  @override
  Widget build(BuildContext context) {
    final controller = cubit.graphController;
    final scheme = Theme.of(context).colorScheme;
    final tt = context.tt;
    return ListenableBuilder(
      listenable: Listenable.merge([controller, controller.cameraRevision]),
      builder: (context, _) {
        final snapshot = controller.renderSnapshot;
        final scale = controller.cameraScale;
        final rings = <(Offset, double)>[];
        for (final target in targets) {
          final graphId = constellationGraphNodeIdForTarget(target);
          final node = snapshot.topology.nodesById[graphId];
          final point = snapshot.resolvePosition(graphId);
          if (node == null || point == null) continue;
          rings.add((
            controller.sceneToViewportLocal(Offset(point.x, point.y)),
            math.max(node.size.width, node.size.height) * scale / 2 +
                tt.tightGap * 2,
          ));
        }
        return CustomPaint(
          key: const Key('constellation.selection.rings'),
          painter: _RingsPainter(
            rings: rings,
            color: scheme.primary,
            stroke: TenturaSpacing.focusRing * 1.5,
          ),
        );
      },
    );
  }
}

class _ArrangingLiftRings extends StatelessWidget {
  const _ArrangingLiftRings({required this.cubit});

  final ConstellationCubit cubit;

  @override
  Widget build(BuildContext context) {
    final disableMotion = MediaQuery.disableAnimationsOf(context);
    if (disableMotion) {
      return const SizedBox.shrink();
    }
    final controller = cubit.graphController;
    final scheme = Theme.of(context).colorScheme;
    final tt = context.tt;
    return ListenableBuilder(
      listenable: Listenable.merge([controller, controller.cameraRevision]),
      builder: (context, _) {
        final snapshot = controller.renderSnapshot;
        final scale = controller.cameraScale;
        final rings = <(Offset, double)>[];
        for (final entry in snapshot.topology.nodesById.entries) {
          final node = entry.value.payload;
          if (!cubit.canDragNode(node)) continue;
          final point = snapshot.resolvePosition(entry.key);
          if (point == null) continue;
          rings.add((
            controller.sceneToViewportLocal(Offset(point.x, point.y)),
            math.max(entry.value.size.width, entry.value.size.height) *
                    scale /
                    2 +
                tt.tightGap * 2,
          ));
        }
        return CustomPaint(
          key: const Key('constellation.arranging.lift_rings'),
          painter: _RingsPainter(
            rings: rings,
            color: scheme.primary,
            stroke: TenturaSpacing.focusRing * 1.5,
            dashed: true,
          ),
        );
      },
    );
  }
}

class _RingsPainter extends CustomPainter {
  const _RingsPainter({
    required this.rings,
    required this.color,
    required this.stroke,
    this.dashed = false,
  });

  final List<(Offset, double)> rings;
  final Color color;
  final double stroke;
  final bool dashed;

  @override
  void paint(Canvas canvas, Size size) {
    final halo = Paint()
      ..color = color.withValues(alpha: 0.16)
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke * 3;
    final ring = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    for (final (centre, radius) in rings) {
      canvas.drawCircle(centre, radius + stroke, halo);
      if (dashed) {
        _drawDashedCircle(canvas, centre, radius, ring);
      } else {
        canvas.drawCircle(centre, radius, ring);
      }
    }
  }

  static void _drawDashedCircle(
    Canvas canvas,
    Offset centre,
    double radius,
    Paint paint,
  ) {
    const dash = 6.0;
    const gap = 5.0;
    final circumference = 2 * math.pi * radius;
    var distance = 0.0;
    while (distance < circumference) {
      final sweep = math.min(dash, circumference - distance);
      final startAngle = distance / radius;
      final sweepAngle = sweep / radius;
      canvas.drawArc(
        Rect.fromCircle(center: centre, radius: radius),
        startAngle,
        sweepAngle,
        false,
        paint,
      );
      distance += dash + gap;
    }
  }

  @override
  bool shouldRepaint(_RingsPainter old) =>
      old.color != color ||
      old.stroke != stroke ||
      old.dashed != dashed ||
      old.rings.length != rings.length ||
      !_sameRings(old.rings, rings);

  static bool _sameRings(List<(Offset, double)> a, List<(Offset, double)> b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Moves the camera for gestures a selection layer takes from the map: two
/// fingers (or a trackpad) pan and pinch, the wheel zooms at the pointer.
final class _Camera {
  _Camera(this.controller);

  final GraphController<NodeDetails, EdgeDetails> controller;

  /// The scale of the running gesture at the last update; null between
  /// gestures.
  double? _scale;

  /// The InteractiveViewer wheel rate.
  static const _wheelRate = 200.0;

  // The recognizer ends and restarts its gesture when a finger joins or
  // leaves, and reports scale relative to that restart and focal movement
  // as a delta that leaves out the jump of the average; both are used as
  // given, so nothing is lost or doubled across a restart.
  void start(ScaleStartDetails _) => _scale = 1;

  void update(ScaleUpdateDetails details) {
    final scale = _scale ?? details.scale;
    final previous = details.localFocalPoint - details.focalPointDelta;
    // Zoom about where the fingers were, then carry that point along with
    // them, so the map stays under the fingers.
    if (scale > 0 && details.scale > 0 && details.scale != scale) {
      zoomAround(previous, details.scale / scale);
    }
    panBy(details.focalPointDelta);
    _scale = details.scale;
  }

  void end() => _scale = null;

  void wheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (event) {
      final scroll = event as PointerScrollEvent;
      zoomAround(
        scroll.localPosition,
        math.exp(-scroll.scrollDelta.dy / _wheelRate),
      );
    });
  }

  void panBy(Offset delta) {
    final size = controller.viewportSize;
    if (size == null || delta == Offset.zero) return;
    controller.jumpToPosition(
      controller.viewportLocalToScene(size.center(Offset.zero) - delta),
    );
  }

  void zoomAround(Offset focal, double factor) {
    final size = controller.viewportSize;
    if (size == null || !factor.isFinite || factor <= 0) return;
    final before = controller.viewportLocalToScene(focal);
    controller.zoomBy(factor);
    final after = controller.viewportLocalToScene(focal);
    controller.jumpToPosition(
      controller.viewportLocalToScene(size.center(Offset.zero)) +
          (before - after),
    );
  }
}

/// Smallest screen extent a node takes for "is this on a node", so a node
/// drawn tiny at a low zoom still gets its taps and drags.
const double _minNodeHitExtent = kMinInteractiveDimension;

/// The nodes whose body, as drawn on screen, meets [rect] (viewport
/// coordinates), whatever the zoom.
List<ConstellationAnchorTarget> _targetsIn(
  ConstellationCubit cubit,
  Rect rect, {
  double minExtent = 0,
}) {
  final controller = cubit.graphController;
  final snapshot = controller.renderSnapshot;
  final scale = controller.cameraScale;
  // Pick people (including private markers) before items, regardless of
  // the paint layer used for the markers.
  final people = <ConstellationAnchorTarget>[];
  final items = <ConstellationAnchorTarget>[];
  for (final MapEntry(key: graphId, value: node)
      in snapshot.topology.nodesById.entries) {
    final point = snapshot.resolvePosition(graphId);
    if (point == null) continue;
    final body = Rect.fromCenter(
      center: controller.sceneToViewportLocal(Offset(point.x, point.y)),
      width: math.max(node.size.width * scale, minExtent),
      height: math.max(node.size.height * scale, minExtent),
    );
    if (!body.overlaps(rect)) continue;
    final payload = node.payload;
    final target = cubit.anchorTargetForNode(payload);
    if (target == null || !cubit.canDragNode(payload)) continue;
    (payload is FieldBeaconNode ? items : people).add(target);
  }
  return people..addAll(items);
}

/// Whether a pointer at [local] lands on a node (yourself included).
bool _onNode(ConstellationCubit cubit, Offset local) {
  final controller = cubit.graphController;
  final snapshot = controller.renderSnapshot;
  final scale = controller.cameraScale;
  for (final MapEntry(key: graphId, value: node)
      in snapshot.topology.nodesById.entries) {
    final point = snapshot.resolvePosition(graphId);
    if (point == null) continue;
    final body = Rect.fromCenter(
      center: controller.sceneToViewportLocal(Offset(point.x, point.y)),
      width: math.max(node.size.width * scale, _minNodeHitExtent),
      height: math.max(node.size.height * scale, _minNodeHitExtent),
    );
    if (body.contains(local)) return true;
  }
  return false;
}

/// Pointers down anywhere in the app, so a gesture another layer already
/// owns (a finger on a node) keeps its next finger too.
final class _PointersDown {
  _PointersDown() {
    GestureBinding.instance.pointerRouter.addGlobalRoute(_route);
  }

  final _down = <int>{};

  bool get any => _down.isNotEmpty;

  void _route(PointerEvent event) {
    switch (event) {
      case PointerDownEvent() || PointerPanZoomStartEvent():
        _down.add(event.pointer);
      case PointerUpEvent() || PointerCancelEvent() || PointerPanZoomEndEvent():
        _down.remove(event.pointer);
      default:
    }
  }

  void dispose() =>
      GestureBinding.instance.pointerRouter.removeGlobalRoute(_route);
}

/// One pointer session of a selection layer: from the first pointer down to
/// the last one up. A scale gesture ends and restarts whenever a finger
/// joins or leaves; the session does not, so a box is never committed half
/// way and a pinch never turns back into a box or an aim.
final class _Session {
  final _pointers = <int>{};

  /// More than one pointer took part: a pan or pinch from here on.
  bool multi = false;

  bool get active => _pointers.isNotEmpty;

  void down(PointerEvent event) {
    if (_pointers.isEmpty) {
      multi = false;
    }
    _pointers.add(event.pointer);
    // A trackpad gesture is a two-finger one.
    if (_pointers.length > 1 || event is PointerPanZoomStartEvent) {
      multi = true;
    }
  }

  void up(PointerEvent event) => _pointers.remove(event.pointer);
}

/// Rubber-band (box) selection (#642), the main way to pick several nodes.
///
/// It takes a pointer that goes down on empty map while the select tool is
/// on, or anywhere off a node while Shift is held; everything else (a tap or
/// a drag on a node or its label, a plain drag with the tool off) reaches the
/// map as before. One finger or the mouse draws the box; a second finger
/// turns the gesture into a pan and pinch of the map, and the wheel zooms.
///
/// On release: with Shift the nodes in the box are added, with Ctrl/Cmd they
/// are toggled; otherwise a mouse box replaces the selection and a touch box
/// adds to it (a touch screen has no modifier to add with).
class _BoxSelect extends StatefulWidget {
  const _BoxSelect({
    required this.cubit,
    required this.selection,
    this.hitsNode,
    this.onCanvasSecondary,
    this.onCanvasLongPress,
  });

  final ConstellationCubit cubit;
  final ConstellationSelectionCubit selection;

  /// The map's own tap hit test (labels included), when there is one.
  final bool Function(Offset local)? hitsNode;
  final ValueChanged<Offset>? onCanvasSecondary;
  final ValueChanged<Offset>? onCanvasLongPress;

  @override
  State<_BoxSelect> createState() => _BoxSelectState();
}

class _BoxSelectState extends State<_BoxSelect> {
  late final _camera = _Camera(widget.cubit.graphController);
  final _everywhere = _PointersDown();
  final _session = _Session();
  PointerDownEvent? _press;
  Timer? _hold;
  late ConstellationBoxMerge _merge;
  late bool _contextClick;
  Rect? _box;

  @override
  void dispose() {
    _hold?.cancel();
    _everywhere.dispose();
    super.dispose();
  }

  bool _accepts(Offset local) {
    // The rest of a gesture this layer started stays with it.
    if (_session.active) return true;
    // A finger already down elsewhere (e.g. on a node): the map owns the
    // gesture, so this finger joins its pan or pinch.
    if (_everywhere.any) return false;
    final state = widget.cubit.state;
    if (state.isComposing ||
        state.placementPhase != ConstellationPlacementPhase.idle) {
      return false;
    }
    // Read now, not from the last build: the tool may have just turned on.
    final arranging = widget.selection.state.arranging;
    if (arranging) {
      if (!widget.selection.state.selecting) return false;
    } else if (!widget.selection.state.selecting &&
        !HardwareKeyboard.instance.isShiftPressed) {
      return false;
    }
    return !_onNode(widget.cubit, local) &&
        !(widget.hitsNode?.call(local) ?? false);
  }

  void _down(PointerEvent event) {
    _session.down(event);
    if (_session.multi) {
      _reset();
      return;
    }
    if (event is! PointerDownEvent) return;
    _press = event;
    _contextClick = isGraphContextClick(event.buttons);
    final keyboard = HardwareKeyboard.instance;
    final toggle = defaultTargetPlatform == TargetPlatform.macOS
        ? keyboard.isMetaPressed
        : keyboard.isControlPressed;
    _merge = switch (event.kind) {
      PointerDeviceKind.touch ||
      PointerDeviceKind.stylus => ConstellationBoxMerge.add,
      _ when toggle => ConstellationBoxMerge.toggle,
      _ when keyboard.isShiftPressed => ConstellationBoxMerge.add,
      _ => ConstellationBoxMerge.replace,
    };
    widget.cubit.graphController.setCameraInteractionGated(true);
    final hold = widget.onCanvasLongPress;
    if (hold != null && event.kind == PointerDeviceKind.touch) {
      _hold = Timer(kLongPressTimeout, () {
        _reset();
        hold(_scene(event));
      });
    }
  }

  Offset _scene(PointerDownEvent press) =>
      widget.cubit.graphController.viewportLocalToScene(press.localPosition);

  void _reset() {
    _hold?.cancel();
    _press = null;
    widget.cubit.graphController.setCameraInteractionGated(false);
    if (_box != null) setState(() => _box = null);
  }

  void _move(PointerMoveEvent event) {
    final press = _press;
    if (press == null) return;
    if (_box == null &&
        (event.position - press.position).distance < kTouchSlop) {
      return;
    }
    if (press.buttons != kPrimaryButton) {
      _reset();
      return;
    }
    _hold?.cancel();
    setState(
      () => _box = Rect.fromPoints(press.localPosition, event.localPosition),
    );
  }

  void _up(PointerEvent event) {
    _session.up(event);
    final press = _press;
    if (press == null) return;
    final box = _box;
    _reset();
    if (event is PointerCancelEvent) return;
    if (box != null) {
      widget.selection.applyBox(_targetsIn(widget.cubit, box), _merge);
    } else if (_contextClick) {
      widget.onCanvasSecondary?.call(_scene(press));
    } else if (press.buttons == kPrimaryButton) {
      final state = widget.selection.state;
      if (state.mode == ConstellationSelectionMode.select &&
          state.selecting &&
          !state.isEmpty) {
        widget.selection.escape();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final box = _box;
    return _HitTestWhen(
      enabled: _accepts,
      child: Listener(
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: _up,
        onPointerCancel: _up,
        onPointerPanZoomStart: _down,
        onPointerPanZoomEnd: _session.up,
        onPointerSignal: _camera.wheel,
        child: GestureDetector(
          key: const Key('constellation.selection.box'),
          behavior: HitTestBehavior.opaque,
          onScaleStart: _camera.start,
          onScaleUpdate: (details) {
            if (_session.multi) _camera.update(details);
          },
          onScaleEnd: (_) => _camera.end(),
          child: CustomPaint(
            key: const Key('constellation.selection.box_rect'),
            painter: box == null
                ? null
                : _BoxPainter(
                    rect: box,
                    color: scheme.primary,
                    stroke: context.tt.tightGap / 2,
                  ),
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
  }
}

class _BoxPainter extends CustomPainter {
  const _BoxPainter({
    required this.rect,
    required this.color,
    required this.stroke,
  });

  final Rect rect;
  final Color color;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..drawRect(rect, Paint()..color = color.withValues(alpha: 0.08))
      ..drawRect(
        rect,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke,
      );
  }

  @override
  bool shouldRepaint(_BoxPainter old) =>
      old.rect != rect || old.color != color || old.stroke != stroke;
}

/// Takes part in hit testing (opaquely) only where [enabled] says so, asked
/// at each pointer down rather than tracked, so a missed key-up never leaves
/// the map blocked.
class _HitTestWhen extends SingleChildRenderObjectWidget {
  const _HitTestWhen({required this.enabled, super.child});

  final bool Function(Offset position) enabled;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderHitTestWhen(enabled);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderHitTestWhen renderObject,
  ) {
    renderObject.enabled = enabled;
  }
}

class _RenderHitTestWhen extends RenderProxyBox {
  _RenderHitTestWhen(this.enabled);

  bool Function(Offset position) enabled;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      size.contains(position) &&
      enabled(position) &&
      super.hitTest(result, position: position);
}

/// The stored-position envelope in scene coordinates, a hair inside its
/// edges so a target on the edge survives rounding.
const LRect _envelope = (
  left:
      kConstellationCanvasCentre +
      kConstellationCoordinateMinUnits * kConstellationRingUnitPixels +
      1,
  top:
      kConstellationCanvasCentre +
      kConstellationCoordinateMinUnits * kConstellationRingUnitPixels +
      1,
  right:
      kConstellationCanvasCentre +
      kConstellationCoordinateMaxUnits * kConstellationRingUnitPixels -
      1,
  bottom:
      kConstellationCanvasCentre +
      kConstellationCoordinateMaxUnits * kConstellationRingUnitPixels -
      1,
);

/// The largest first-ring radius: across the whole envelope.
const double _maxSectorRadius =
    (kConstellationCoordinateMaxUnits - kConstellationCoordinateMinUnits) *
    kConstellationRingUnitPixels;

LPoint _clampToEnvelope(LPoint point) => (
  x: point.x.clamp(_envelope.left, _envelope.right),
  y: point.y.clamp(_envelope.top, _envelope.bottom),
);

typedef _LivePick = ({
  GraphNodeId graphId,
  ConstellationAnchorTarget target,
  NodeDetails payload,
  ScenePoint point,
});

// Resolve only direct picks against the current frame. A stale key, even
// one sharing its id with a live node of another kind, is not actionable.
Iterable<_LivePick> _livePicks(
  ConstellationCubit cubit,
  ConstellationMultiSelection selection,
) sync* {
  final controller = cubit.graphController;
  final snapshot = controller.renderSnapshot;
  for (final target in selection.targets) {
    final graphId = constellationGraphNodeIdForTarget(target);
    final payload = snapshot.topology.nodesById[graphId]?.payload;
    final point = snapshot.resolvePosition(graphId);
    if (payload == null ||
        point == null ||
        !cubit.canDragNode(payload) ||
        cubit.anchorTargetForNode(payload) != target) {
      continue;
    }
    yield (graphId: graphId, target: target, payload: payload, point: point);
  }
}

ConstellationSectorItems constellationSectorItems(
  ConstellationCubit cubit,
  ConstellationMultiSelection selection,
) {
  final targets = <String, ConstellationAnchorTarget>{};
  final members = <ConstellationSectorMember>[];
  for (final pick in _livePicks(cubit, selection)) {
    targets[pick.graphId] = pick.target;
    members.add((
      id: pick.graphId,
      position: (x: pick.point.x, y: pick.point.y),
    ));
  }
  return (
    targets: targets,
    members: members,
    skipped: selection.count - members.length,
  );
}

/// The room each node takes in the sector: its marker and name (its layout
/// footprint when known) and a gap, the same in every direction.
double constellationSectorSpacing(
  BuildContext context,
  ConstellationCubit cubit,
  Iterable<ConstellationAnchorTarget> targets,
) {
  final tt = context.tt;
  final footprints = cubit.layoutFootprints;
  var extent = tt.graphLabelMaxWidthPerson;
  for (final target in targets) {
    if (target.kind == ConstellationAnchorTargetKind.beacon) {
      extent = math.max(extent, tt.graphLabelMaxWidthRequest);
    }
    if (footprints[target.id] case final footprint?) {
      extent = math.max(
        extent,
        math.max(
          footprint.left + footprint.right,
          footprint.top + footprint.bottom,
        ),
      );
    }
  }
  return extent + tt.rowGap;
}

/// Where the arranged nodes would go, by graph node id, and which of them
/// fall off the field; with the band and rings when the formation is a
/// sector.
typedef ConstellationShapePreview = ({
  Map<String, LPoint> targets,
  Set<String> outside,
  ConstellationSectorLayout? sector,
});

/// Where the arranged nodes would go for the arrangement being edited, in
/// its formation, from where they are drawn now (keyed by graph node id);
/// null when there is no arrangement or nothing to place.
ConstellationShapePreview? constellationSectorPreview({
  required ConstellationMultiSelection selection,
  required ConstellationSectorItems items,
  required double minSpacing,
}) {
  final sector = selection.sector;
  if (sector == null || items.members.isEmpty) return null;
  final spacing = minSpacing * sector.spread;
  final ConstellationFormationLayout formation;
  switch (sector.formation) {
    case ConstellationFormation.sector:
      final layout = arrangeConstellationSector(
        centre: sector.centre,
        members: items.members,
        direction: sector.direction,
        span: sector.span,
        innerRadius: sector.radius,
        outerRadius: sector.outerRadius,
        minSpacing: minSpacing,
        bounds: _envelope,
      );
      return (
        targets: layout.targets,
        outside: layout.outside,
        sector: layout,
      );
    case ConstellationFormation.row:
      formation = arrangeConstellationRow(
        centre: sector.centre,
        members: items.members,
        direction: sector.direction,
        spacing: spacing,
        bounds: _envelope,
      );
    case ConstellationFormation.grid:
      formation = arrangeConstellationGrid(
        centre: sector.centre,
        members: items.members,
        direction: sector.direction,
        spacing: spacing,
        bounds: _envelope,
      );
    case ConstellationFormation.circle:
      formation = arrangeConstellationCircle(
        centre: sector.centre,
        members: items.members,
        direction: sector.direction,
        spacing: spacing,
        bounds: _envelope,
      );
  }
  return (
    targets: formation.targets,
    outside: formation.outside,
    sector: null,
  );
}

typedef _ResolvedPreview = ({
  Map<ConstellationAnchorTarget, Offset> destinations,
  Set<String> outside,
  ConstellationSectorLayout? sector,
});

// The bar and painter share the proposal for this immutable draft. Editing
// creates a new draft; camera and remote updates do not.
final _proposals = Expando<_ResolvedPreview>();

_ResolvedPreview? _frozenSectorPreview(
  ConstellationCubit cubit,
  ConstellationMultiSelection selection,
) {
  final draft = selection.sector;
  if (draft == null) return null;
  final cached = _proposals[draft];
  if (cached != null) return cached;
  final inputs = draft.inputs;
  final preview = constellationSectorPreview(
    selection: selection,
    items: inputs.items,
    minSpacing: inputs.minSpacing,
  );
  if (preview == null) return null;
  final destinations = cubit.resolveArrangement({
    for (final MapEntry(key: id, value: point) in preview.targets.entries)
      ?inputs.items.targets[id]: point.offset,
  });
  if (destinations.isEmpty) return null;
  return _proposals[draft] = (
    destinations: destinations,
    outside: preview.outside,
    sector: preview.sector,
  );
}

/// The viewer's scene centre: where the field is arranged around.
Offset _viewerScenePoint(ConstellationCubit cubit) {
  final point = cubit.graphController.renderSnapshot.resolvePosition(
    constellationGraphNodeIdForDomain(cubit.viewerId),
  );
  return point == null
      ? constellationCanvasCentrePoint().offset
      : Offset(point.x, point.y);
}

/// The sector a new arrangement starts with (#644).
///
/// Around the viewer when the viewer is on screen, as the field itself is
/// arranged around the viewer: pointed at the arranged nodes, its first ring
/// where the nearest of them is, so they move as little as possible. When the
/// viewer is off screen (the user is working on a far part of the field) a
/// full circle around the middle of the arranged nodes instead, so the
/// centre handle is on screen to grab. Its outer radius is the smallest that
/// holds every node [minSpacing] apart
/// ([constellationSectorCompactOuterRadius]). [items] and [minSpacing] are
/// frozen in the draft: the preview and Apply use them from then on.
ConstellationSectorDraft constellationSectorInitialDraft({
  required ConstellationCubit cubit,
  required ConstellationSectorItems items,
  required double minSpacing,
}) {
  final draft = _initialSector(
    cubit: cubit,
    items: items,
    minSpacing: minSpacing,
  );
  return draft.copyWith(
    inputs: ConstellationShapeInputs(items: items, minSpacing: minSpacing),
    outerRadius: constellationSectorCompactOuterRadius(
      innerRadius: draft.radius,
      span: draft.span,
      count: items.members.length,
      minSpacing: minSpacing,
    ).clamp(draft.radius, _maxSectorRadius),
  );
}

ConstellationSectorDraft _initialSector({
  required ConstellationCubit cubit,
  required ConstellationSectorItems items,
  required double minSpacing,
}) {
  final controller = cubit.graphController;
  final viewer = _viewerScenePoint(cubit);
  final size = controller.viewportSize;
  final points = [for (final member in items.members) member.position];
  final viewerOnScreen =
      size == null ||
      (Offset.zero & size)
          .deflate(kMinInteractiveDimension)
          .contains(controller.sceneToViewportLocal(viewer));
  if (viewerOnScreen || points.isEmpty) {
    var nearest = double.infinity;
    for (final point in points) {
      nearest = math.min(nearest, (point.offset - viewer).distance);
    }
    return ConstellationSectorDraft(
      centre: _clampToEnvelope(viewer.lPoint),
      radius: nearest.isFinite
          ? nearest.clamp(minSpacing, _maxSectorRadius)
          : minSpacing,
      direction: constellationSectorCentroidDirection(
        centre: viewer.lPoint,
        points: points,
      ),
    );
  }
  var x = 0.0;
  var y = 0.0;
  for (final point in points) {
    x += point.x;
    y += point.y;
  }
  return ConstellationSectorDraft(
    centre: _clampToEnvelope((x: x / points.length, y: y / points.length)),
    radius: minSpacing,
    direction: -math.pi / 2,
    span: kConstellationSectorMaxSpan,
  );
}

Offset _unit(double angle) => Offset(math.cos(angle), math.sin(angle));

/// The arrangement as drawn now, in viewport coordinates: the shape follows
/// the scene (it grows and shrinks with the zoom). A row, grid or circle has
/// no band: a press anywhere within its farthest place grabs it.
final class _SectorGeometry {
  _SectorGeometry({
    required GraphController<NodeDetails, EdgeDetails> controller,
    required this.draft,
    required this.preview,
    required this.hit,
  }) : centre = controller.sceneToViewportLocal(draft.centre.offset),
       scale = controller.cameraScale {
    final band = preview?.sector;
    if (draft.formation == ConstellationFormation.sector) {
      inner = (band?.inner ?? draft.radius) * scale;
      outer = (band?.outer ?? draft.outerRadius) * scale;
    } else {
      var farthest = 0.0;
      for (final target in preview?.destinations.values ?? const <Offset>[]) {
        farthest = math.max(
          farthest,
          (target - draft.centre.offset).distance,
        );
      }
      inner = 0;
      outer = farthest * scale;
    }
    // A press on a node of the outer ring still grabs the sector.
    reach = outer + draft.inputs.minSpacing * scale / 2;
  }

  final ConstellationSectorDraft draft;
  final _ResolvedPreview? preview;
  final Offset centre;
  final double scale;

  /// Diameter of the area around the centre a press grabs.
  final double hit;

  /// Viewport radius of the inner edge (the first ring).
  late final double inner;

  /// Viewport radius of the outer edge (the last ring).
  late final double outer;

  /// How far from the centre a press still grabs the sector.
  late final double reach;

  /// Whether the shape is a sector band (and not a row, grid or circle).
  bool get isSector => draft.formation == ConstellationFormation.sector;

  /// Whether a press at [local] grabs the sector: on its centre or inside
  /// its shape.
  bool grabs(Offset local) {
    final offset = local - centre;
    if (offset.distance <= hit / 2) return true;
    if (offset.distance > reach) return false;
    if (!isSector || draft.isFullCircle) return true;
    final along =
        (math.atan2(offset.dy, offset.dx) - draft.start) % (2 * math.pi);
    return along <= draft.span;
  }
}

/// The sector's centre being dragged: the sector and the pointer when it
/// was grabbed.
typedef _CentreDrag = ({ConstellationSectorDraft draft, Offset downScene});

/// Editing «Arrange in a sector» on the map (#644): a press on the sector's
/// centre or inside its shape drags the centre; Size, turning, width and
/// moving the centre without a pointer are on the bar. Ghosts show where
/// every node will go, from the nodes and places frozen when the preview
/// opened; nothing is written until Apply. A node of the preview that leaves
/// the Field is deselected, which closes the preview.
///
/// A press off the sector moves the map with one finger or the mouse; a
/// second finger hands the gesture to the camera (pan and pinch), and the
/// wheel zooms anywhere.
class _SectorEditor extends StatefulWidget {
  const _SectorEditor({required this.cubit, required this.selection});

  final ConstellationCubit cubit;
  final ConstellationSelectionCubit selection;

  @override
  State<_SectorEditor> createState() => _SectorEditorState();
}

class _SectorEditorState extends State<_SectorEditor> {
  late final _camera = _Camera(widget.cubit.graphController);
  final _session = _Session();

  /// Whether the first pointer of the session landed on the sector.
  bool _pressed = false;
  _CentreDrag? _drag;

  @override
  void initState() {
    super.initState();
    widget.cubit.graphController.addListener(_dropTargetsOffField);
  }

  @override
  void dispose() {
    widget.cubit.graphController.removeListener(_dropTargetsOffField);
    super.dispose();
  }

  /// A node of the preview that is no longer on the Field (removed, or
  /// hidden) is no longer selected either, so the preview closes.
  void _dropTargetsOffField() {
    final sector = widget.selection.state.sector;
    if (sector == null) return;
    final nodes =
        widget.cubit.graphController.renderSnapshot.topology.nodesById;
    final gone = [
      for (final MapEntry(key: graphId, value: target)
          in sector.inputs.items.targets.entries)
        if (!nodes.containsKey(graphId)) target,
    ];
    if (gone.isNotEmpty) widget.selection.removeAll(gone);
  }

  _SectorGeometry? _geometry() {
    final sector = widget.selection.state.sector;
    if (sector == null) return null;
    return _SectorGeometry(
      controller: widget.cubit.graphController,
      draft: sector,
      preview: _frozenSectorPreview(widget.cubit, widget.selection.state),
      hit: math.max(context.tt.buttonHeight, kMinInteractiveDimension),
    );
  }

  void _down(PointerEvent event) {
    final first = !_session.active;
    _session.down(event);
    // A second finger: the rest of the session moves the map.
    _pressed = first && (_geometry()?.grabs(event.localPosition) ?? false);
    _drag = null;
  }

  void _onStart(ScaleStartDetails details) {
    final sector = widget.selection.state.sector;
    if (_session.multi ||
        details.pointerCount > 1 ||
        !_pressed ||
        sector == null) {
      _drag = null;
      _camera.start(details);
      return;
    }
    _drag = (
      draft: sector,
      downScene: widget.cubit.graphController.viewportLocalToScene(
        details.localFocalPoint,
      ),
    );
  }

  void _onUpdate(ScaleUpdateDetails details) {
    final drag = _drag;
    if (_session.multi || details.pointerCount > 1 || drag == null) {
      _drag = null;
      _camera.update(details);
      return;
    }
    final scene = widget.cubit.graphController.viewportLocalToScene(
      details.localFocalPoint,
    );
    widget.selection.editSector(
      drag.draft.copyWith(
        centre: _clampToEnvelope(
          (drag.draft.centre.offset + scene - drag.downScene).lPoint,
        ),
      ),
    );
  }

  void _onEnd(ScaleEndDetails _) {
    _camera.end();
    _drag = null;
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.cubit.graphController;
    final sector = widget.selection.state.sector;
    final tt = context.tt;
    final editor = GestureDetector(
      key: const Key('constellation.selection.sector_editor'),
      behavior: HitTestBehavior.opaque,
      onScaleStart: _onStart,
      onScaleUpdate: _onUpdate,
      onScaleEnd: _onEnd,
      child: ListenableBuilder(
        listenable: Listenable.merge([controller, controller.cameraRevision]),
        builder: (context, _) {
          final geometry = _geometry();
          if (geometry == null) return const SizedBox.expand();
          return _SectorView(cubit: widget.cubit, geometry: geometry);
        },
      ),
    );
    // Every finger on the editor counts for the session, the formations'
    // panel included: a second finger there still hands the gesture to the
    // camera.
    Widget session(Widget child) => Listener(
      onPointerDown: _down,
      onPointerUp: _session.up,
      onPointerCancel: _session.up,
      onPointerPanZoomStart: _down,
      onPointerPanZoomEnd: _session.up,
      onPointerSignal: _camera.wheel,
      child: child,
    );
    if (sector == null) return session(editor);
    // The formations float on the map, at its left edge clear of the camera
    // buttons on the right, and on the half away from the hub so the hub
    // stays free to drag: the capped top chrome has no room left for them
    // on a phone, nor the shared row on a wide screen.
    final panel = Material(
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      elevation: 3,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tt.cardRadius),
      ),
      child: Padding(
        padding: EdgeInsets.all(tt.tightGap),
        child: _FormationChoice(
          selected: sector.formation,
          onSelected: widget.selection.formSector,
        ),
      ),
    );
    return session(
      Stack(
        fit: StackFit.expand,
        children: [
          editor,
          ListenableBuilder(
            listenable: Listenable.merge([
              controller,
              controller.cameraRevision,
            ]),
            builder: (context, child) {
              final height = controller.viewportSize?.height;
              final hub = controller.sceneToViewportLocal(sector.centre.offset);
              final atTop = height == null || hub.dy > height / 2;
              return Positioned(
                top: atTop ? tt.rowGap : null,
                bottom: atTop ? null : tt.rowGap,
                left: tt.rowGap,
                right: tt.rowGap * 2 + tt.buttonHeight,
                child: Align(
                  alignment: atTop
                      ? AlignmentDirectional.topStart
                      : AlignmentDirectional.bottomStart,
                  child: child,
                ),
              );
            },
            child: panel,
          ),
        ],
      ),
    );
  }
}

/// The sector and its ghosts.
class _SectorView extends StatelessWidget {
  const _SectorView({required this.cubit, required this.geometry});

  final ConstellationCubit cubit;
  final _SectorGeometry geometry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tt = context.tt;
    final controller = cubit.graphController;
    final snapshot = controller.renderSnapshot;
    final preview = geometry.preview;
    final ghosts = <_Ghost>[];
    if (preview != null) {
      for (final MapEntry(key: anchor, value: target)
          in preview.destinations.entries) {
        final graphId = constellationGraphNodeIdForTarget(anchor);
        final node = snapshot.topology.nodesById[graphId];
        final now = snapshot.resolvePosition(graphId);
        if (node == null || now == null) continue;
        ghosts.add((
          from: controller.sceneToViewportLocal(Offset(now.x, now.y)),
          to: controller.sceneToViewportLocal(target),
          radius:
              math.max(node.size.width, node.size.height) * geometry.scale / 2,
          outside: preview.outside.contains(graphId),
        ));
      }
    }
    return CustomPaint(
      key: const Key('constellation.sector.shape'),
      painter: _SectorPainter(
        geometry: geometry,
        ghosts: ghosts,
        color: scheme.primary,
        guide: tt.divider,
        error: scheme.error,
        stroke: tt.tightGap / 2,
      ),
    );
  }
}

typedef _Ghost = ({Offset from, Offset to, double radius, bool outside});

class _SectorPainter extends CustomPainter {
  const _SectorPainter({
    required this.geometry,
    required this.ghosts,
    required this.color,
    required this.guide,
    required this.error,
    required this.stroke,
  });

  final _SectorGeometry geometry;
  final List<_Ghost> ghosts;
  final Color color;
  final Color guide;
  final Color error;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    if (geometry.isSector) _paintBand(canvas);
    final line = Paint()
      ..color = guide
      ..strokeWidth = stroke;
    for (final ghost in ghosts) {
      final tint = ghost.outside ? error : color;
      canvas
        ..drawLine(ghost.from, ghost.to, line)
        ..drawCircle(
          ghost.to,
          ghost.radius,
          Paint()..color = tint.withValues(alpha: 0.16),
        )
        ..drawCircle(
          ghost.to,
          ghost.radius,
          Paint()
            ..color = tint
            ..style = PaintingStyle.stroke
            ..strokeWidth = stroke * 2,
        );
    }
  }

  /// The sector's band, its edges and the rings the nodes go on.
  void _paintBand(Canvas canvas) {
    final draft = geometry.draft;
    final centre = geometry.centre;
    final full = draft.isFullCircle;
    final inner = geometry.inner;
    final outer = geometry.outer;
    final outerRect = Rect.fromCircle(center: centre, radius: outer);
    final innerRect = Rect.fromCircle(center: centre, radius: inner);
    // The band the nodes go in: from the inner arc to the outer one.
    final shape = full
        ? (Path()
            ..fillType = PathFillType.evenOdd
            ..addOval(outerRect)
            ..addOval(innerRect))
        : (Path()
            ..arcTo(outerRect, draft.start, draft.span, true)
            ..arcTo(innerRect, draft.end, -draft.span, false)
            ..close());
    final thin = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke / 2;
    canvas
      ..drawPath(shape, Paint()..color = color.withValues(alpha: 0.06))
      ..drawPath(shape, thin);
    // The edges run on to the centre faintly, so the band reads as part of a
    // sector around it.
    final faint = Paint()
      ..color = guide.withValues(alpha: 0.5)
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke / 2;
    if (!full) {
      for (final angle in [draft.start, draft.end]) {
        canvas.drawLine(centre, centre + _unit(angle) * inner, faint);
      }
    }
    // The rings the nodes go on, faintly; the inner and outer edge in full.
    for (final radius in geometry.preview?.sector?.rings ?? const <double>[]) {
      _arc(canvas, centre, radius * geometry.scale, draft, faint);
    }
    final edge = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke * 2;
    _arc(canvas, centre, inner, draft, edge);
    _arc(canvas, centre, outer, draft, edge);
  }

  static void _arc(
    Canvas canvas,
    Offset centre,
    double radius,
    ConstellationSectorDraft draft,
    Paint paint,
  ) {
    final rect = Rect.fromCircle(center: centre, radius: radius);
    if (draft.isFullCircle) {
      canvas.drawOval(rect, paint);
    } else {
      canvas.drawArc(rect, draft.start, draft.span, false, paint);
    }
  }

  @override
  bool shouldRepaint(_SectorPainter old) => true;
}

/// Bottom bar of the selection: the count, «Arrange in a sector» and
/// «Clear selection»; while editing a sector, its controls.
class ConstellationSelectionBar extends StatelessWidget {
  const ConstellationSelectionBar({
    required this.cubit,
    this.slot,
    this.peopleTagsEnabled = kPeopleTagsEnabled,
    this.arrangingEmbedded = false,
    this.inline = false,
    super.key,
  });

  final ConstellationCubit cubit;

  /// Immutable snapshot for the Home slot, outside the page's providers.
  final ({
    ConstellationSelectionCubit selection,
    ConstellationMultiSelection state,
  })?
  slot;

  // An old control must not operate on a subsequent selection, even if the
  // same element is reused. Context is local to the rendered control only.
  bool _isCurrent(BuildContext context) {
    final snapshot = slot;
    return snapshot == null ||
        (context.mounted &&
            identical(context.widget, this) &&
            !cubit.isClosed &&
            cubit.state.field != null &&
            !cubit.state.isComposing &&
            !snapshot.selection.isClosed &&
            identical(snapshot.selection.state, snapshot.state));
  }

  VoidCallback _guard(BuildContext context, VoidCallback action) => () {
    if (_isCurrent(context)) action();
  };

  /// «Add to tag…» is offered for the selected people.
  final bool peopleTagsEnabled;

  /// Rendered inside the arranging toolbar row without outer chrome (#938).
  final bool arrangingEmbedded;

  /// Share the visibility row without resizing the map on selection.
  final bool inline;

  /// One turn of the rotate buttons.
  static const rotateStep = math.pi / 12;

  /// One step of the Size buttons: both radii are multiplied (or divided)
  /// by it.
  static const sizeStep = 1.25;

  /// How far one press of a move button takes the centre, on screen.
  static const moveStep = kMinInteractiveDimension;

  /// Size up or down by one step; the outer radius stops at the largest the
  /// field holds.
  void _resize(ConstellationSelectionCubit selection, {required bool up}) {
    final sector = selection.state.sector;
    if (sector == null) return;
    selection.scaleSector(
      up
          ? math.min(sizeStep, _maxSectorRadius / sector.outerRadius)
          : 1 / sizeStep,
    );
  }

  /// Moves the centre one [moveStep] along [direction] on screen.
  void _move(ConstellationSelectionCubit selection, Offset direction) {
    final sector = selection.state.sector;
    if (sector == null) return;
    final by = direction * moveStep / cubit.graphController.cameraScale;
    selection.editSector(
      sector.copyWith(
        centre: _clampToEnvelope((sector.centre.offset + by).lPoint),
      ),
    );
  }

  void _beginSector(
    BuildContext context,
    ConstellationSelectionCubit selection,
  ) {
    final items = constellationSectorItems(cubit, selection.state);
    selection.beginSector(
      constellationSectorInitialDraft(
        cubit: cubit,
        items: items,
        minSpacing: constellationSectorSpacing(
          context,
          cubit,
          items.targets.values,
        ),
      ),
    );
  }

  Future<void> _tidyUp(BuildContext context, Set<String> people) async {
    final count = await cubit.tidyUp(selection: people);
    if (count > 0 && context.mounted) {
      showConstellationTidiedSnackBar(
        context,
        count: count,
        onUndo: cubit.undoArrangement,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (slot case final snapshot?) {
      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): _guard(
            context,
            snapshot.selection.escape,
          ),
        },
        child: _bar(context, snapshot.selection, snapshot.state),
      );
    }
    final selection = maybeConstellationSelection(context);
    if (selection == null) return const SizedBox.shrink();
    return BlocBuilder<
      ConstellationSelectionCubit,
      ConstellationMultiSelection
    >(
      bloc: selection,
      builder: (context, state) {
        if (cubit.state.isComposing ||
            state.choosing ||
            (state.arranging && !arrangingEmbedded) ||
            (!state.isActive && !arrangingEmbedded) ||
            (arrangingEmbedded && state.isEmpty && state.sector == null)) {
          return const SizedBox.shrink();
        }
        return _bar(context, selection, state);
      },
    );
  }

  Widget _bar(
    BuildContext context,
    ConstellationSelectionCubit selection,
    ConstellationMultiSelection state,
  ) {
    final tt = context.tt;
    final inner = state.sector == null
        ? ListenableBuilder(
            listenable: cubit.graphController,
            builder: (_, _) => _selectionRow(context, selection, state),
          )
        : _sectorControls(context, selection, state);
    if (arrangingEmbedded) return inner;
    final bar = Material(
      key: const Key('constellation.selection.bar'),
      color: tt.card,
      elevation: 3,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tt.cardRadius),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: tt.screenHPadding,
          vertical: tt.tightGap,
        ),
        child: inner,
      ),
    );
    if (slot != null || inline) return bar;
    return Padding(
      padding: EdgeInsets.all(tt.rowGap),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: TenturaSpacing.listPaneWidth,
          ),
          child: bar,
        ),
      ),
    );
  }

  Widget _selectionRow(
    BuildContext context,
    ConstellationSelectionCubit selection,
    ConstellationMultiSelection state,
  ) {
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final targets = <ConstellationAnchorTarget>{};
    final people = <ConstellationAnchorTarget>{};
    final requests = <ConstellationAnchorTarget>{};
    final posts = <ConstellationAnchorTarget>{};
    for (final pick in _livePicks(cubit, state)) {
      targets.add(pick.target);
      switch (pick.payload) {
        case FieldBeaconNode(kind: BeaconKind.post):
          posts.add(pick.target);
        case FieldBeaconNode(kind: BeaconKind.request):
          requests.add(pick.target);
        default:
          people.add(pick.target);
      }
    }
    if (arrangingEmbedded && targets.isEmpty) return const SizedBox.shrink();
    final categories = [
      for (final (label, group) in [
        (l10n.constellationFieldSearchPeople, people),
        (l10n.constellationFieldSearchRequests, requests),
        (l10n.constellationFieldSearchPosts, posts),
      ])
        if (group.isNotEmpty)
          Tooltip(
            message: '${l10n.constellationSelectionClear}: $label',
            excludeFromSemantics: true,
            child: TextButton.icon(
              icon: const Icon(Icons.close),
              label: Text('$label ${group.length}'),
              onPressed: _guard(
                context,
                () => selection.applyBox(
                  targets.difference(group),
                  ConstellationBoxMerge.replace,
                ),
              ),
            ),
          ),
    ];
    final reason = targets.length < 2
        ? l10n.constellationArrangeNeedsTwo
        : targets.length > kConstellationSectorMaxItems
        ? l10n.constellationArrangeTooMany(kConstellationSectorMaxItems)
        : null;
    final arrange = Tooltip(
      message: reason ?? l10n.constellationArrangeSector,
      // A tonal button with a sector icon, so it stands out in the bar; at
      // phone width the label shortens and the icon stays.
      child: FilledButton.tonalIcon(
        key: const Key('constellation.selection.arrange'),
        onPressed: reason == null
            ? _guard(context, () => _beginSector(context, selection))
            : null,
        icon: const Icon(Icons.pie_chart_outline),
        label: Text(
          l10n.constellationArrangeSector,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
    final peopleIds = [
      for (final target in people)
        if (target.kind == ConstellationAnchorTargetKind.person) target.id,
    ];
    final status = Row(
      children: [
        Expanded(
          child: Semantics(
            liveRegion: true,
            // The empty hint fits the pointer (#681): a mouse or trackpad
            // has no two fingers to move the map with.
            child: ListenableBuilder(
              listenable: RendererBinding.instance.mouseTracker,
              builder: (context, _) => Text(
                targets.isNotEmpty
                    ? l10n.constellationSelectionCount(targets.length)
                    : RendererBinding.instance.mouseTracker.mouseIsConnected
                    ? l10n.constellationSelectionHintMouse
                    : l10n.constellationSelectionHint,
                key: const Key('constellation.selection.count'),
                style: theme.textTheme.bodyMedium,
              ),
            ),
          ),
        ),
        Tooltip(
          message: l10n.constellationSelectionClear,
          excludeFromSemantics: true,
          child: IconButton(
            key: const Key('constellation.selection.clear'),
            onPressed: _guard(
              context,
              state.arranging ? selection.clearTargets : selection.clear,
            ),
            icon: Icon(
              Icons.deselect,
              semanticLabel: l10n.constellationSelectionClear,
            ),
          ),
        ),
        if (state.selecting)
          IconButton(
            key: const Key('constellation.selection.done'),
            tooltip: l10n.constellationSelectionDone,
            onPressed: _guard(context, () => selection.setSelecting(false)),
            icon: const Icon(Icons.check),
          ),
      ],
    );
    // The map starts below the capped top toolbar. Keep the primary action
    // in the first run when the embedded actions wrap.
    final arrangeFirst = arrangingEmbedded && !inline;
    final actions = [
      if (arrangeFirst) arrange,
      TextButton(
        onPressed: _guard(context, () => cubit.gather(targets)),
        child: Text(l10n.constellationGather),
      ),
      if (peopleIds.isNotEmpty && peopleTagsEnabled)
        TextButton(
          onPressed: _guard(
            context,
            () => showAddPeopleToTagSheet(context, personIds: peopleIds),
          ),
          child: Text(l10n.peopleTagsAddToTag),
        ),
      if (peopleIds.isNotEmpty)
        TextButton(
          onPressed: _guard(
            context,
            () => _tidyUp(context, peopleIds.toSet()),
          ),
          child: Text(l10n.constellationTidyUp),
        ),
      if (targets.any(cubit.isAnchored))
        TextButton(
          onPressed: _guard(
            context,
            () => cubit.unpinAnchors(targets),
          ),
          child: Text(l10n.constellationUnpinTarget),
        ),
      if (!arrangeFirst) arrange,
    ];
    if (inline) {
      // Revealing an action scrolls it horizontally. Keep the tab order
      // independent of its changing position relative to Clear.
      return FocusTraversalGroup(
        policy: WidgetOrderTraversalPolicy(),
        child: Row(
          children: [
            Expanded(child: status),
            if (targets.isNotEmpty)
              Flexible(
                flex: 3,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [...actions, ...categories]),
                ),
              ),
          ],
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        status,
        if (categories.isNotEmpty)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: categories),
          ),
        if (targets.isNotEmpty)
          Wrap(alignment: WrapAlignment.end, children: actions),
      ],
    );
  }

  Widget _sectorControls(
    BuildContext context,
    ConstellationSelectionCubit selection,
    ConstellationMultiSelection state,
  ) {
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final sector = state.sector!;
    final degrees = (sector.span * 180 / math.pi).round();
    final preview = _frozenSectorPreview(cubit, state);
    final skipped = sector.inputs.items.skipped;
    final offField = preview != null && preview.outside.isNotEmpty;
    final notes = [
      l10n.constellationArrangeEditHint,
      if (skipped > 0) l10n.constellationArrangeSkipped(skipped),
    ];
    final hints = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.only(top: context.tt.tightGap),
          child: Text(
            notes.join(' '),
            key: const Key('constellation.selection.sector_hint'),
            style: theme.textTheme.bodyMedium,
          ),
        ),
        for (final (shown, text, key) in [
          (
            state.submission == SectorSubmission.failed,
            l10n.constellationArrangeFailed,
            'constellation.selection.sector_error',
          ),
          (
            offField,
            l10n.constellationArrangeOffField,
            'constellation.selection.sector_off_field',
          ),
          (
            sector.crowded,
            l10n.constellationArrangeCollision,
            'constellation.selection.formation_collision',
          ),
        ])
          if (shown)
            Padding(
              padding: EdgeInsets.only(top: context.tt.tightGap),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  text,
                  key: Key(key),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
            ),
      ],
    );

    final angles = Row(
      children: [
        IconButton(
          key: const Key('constellation.selection.rotate_left'),
          tooltip: l10n.constellationArrangeRotateLeft,
          onPressed: _guard(
            context,
            () => selection.aimSector(
              direction: sector.direction - rotateStep,
            ),
          ),
          icon: const Icon(Icons.rotate_left),
        ),
        // Only a sector has a width.
        if (sector.formation != ConstellationFormation.sector)
          const Spacer()
        else
          Expanded(
            child: Slider(
              key: const Key('constellation.selection.width'),
              value: sector.span,
              min: kConstellationSectorMinSpan,
              max: kConstellationSectorMaxSpan,
              divisions: 23,
              label: '$degrees°',
              semanticFormatterCallback: (_) =>
                  '${l10n.constellationArrangeWidth}: $degrees°',
              onChanged: (value) {
                if (_isCurrent(context)) selection.aimSector(span: value);
              },
            ),
          ),
        IconButton(
          key: const Key('constellation.selection.rotate_right'),
          tooltip: l10n.constellationArrangeRotateRight,
          onPressed: _guard(
            context,
            () => selection.aimSector(
              direction: sector.direction + rotateStep,
            ),
          ),
          icon: const Icon(Icons.rotate_right),
        ),
      ],
    );
    IconButton control(
      String key,
      String tooltip,
      IconData icon,
      VoidCallback action,
    ) => IconButton(
      key: Key('constellation.selection.$key'),
      tooltip: tooltip,
      onPressed: _guard(context, action),
      icon: Icon(icon),
    );
    final adjustments = Wrap(
      alignment: WrapAlignment.center,
      children: [
        control(
          'size_down',
          l10n.constellationArrangeSizeDown,
          Icons.zoom_in_map,
          () => _resize(selection, up: false),
        ),
        control(
          'size_up',
          l10n.constellationArrangeSizeUp,
          Icons.zoom_out_map,
          () => _resize(selection, up: true),
        ),
        for (final (key, label, icon, direction) in [
          (
            'move_left',
            l10n.constellationArrangeMoveLeft,
            Icons.arrow_back,
            const Offset(-1, 0),
          ),
          (
            'move_up',
            l10n.constellationArrangeMoveUp,
            Icons.arrow_upward,
            const Offset(0, -1),
          ),
          (
            'move_down',
            l10n.constellationArrangeMoveDown,
            Icons.arrow_downward,
            const Offset(0, 1),
          ),
          (
            'move_right',
            l10n.constellationArrangeMoveRight,
            Icons.arrow_forward,
            const Offset(1, 0),
          ),
        ])
          control(key, label, icon, () => _move(selection, direction)),
      ],
    );
    final buttons = Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: context.tt.rowGap,
      runSpacing: context.tt.tightGap,
      children: [
        TextButton(
          key: const Key('constellation.selection.sector_cancel'),
          onPressed: _guard(context, selection.cancelSector),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
        FilledButton(
          key: const Key('constellation.selection.sector_apply'),
          onPressed: preview == null || state.submission == SectorSubmission.preparing
              ? null
              : _guard(context, () => unawaited(selection.applySector(
                  sector,
                  (current) => cubit.submitArrangement(preview.destinations, isCurrent: current),
                ))),
          child: Text(l10n.constellationArrangeApply),
        ),
      ],
    );
    if (inline) {
      return Row(
        children: [
          Expanded(child: SingleChildScrollView(child: hints)),
          // The slider gets the room the Size and move buttons take.
          Expanded(flex: 2, child: angles),
          adjustments,
          buttons,
        ],
      );
    }
    // The controls first: on a phone the top chrome is capped, and the hint
    // may scroll out of view but the controls must not.
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [angles, adjustments, buttons, hints],
    );
  }
}

/// The formations the arrangement editor offers, the chosen one selected.
/// Opening the editor moves keyboard focus onto the chosen formation, so the
/// control that opened it (now gone) does not leave focus nowhere.
class _FormationChoice extends StatefulWidget {
  const _FormationChoice({required this.selected, required this.onSelected});

  final ConstellationFormation selected;
  final ValueChanged<ConstellationFormation> onSelected;

  @override
  State<_FormationChoice> createState() => _FormationChoiceState();
}

class _FormationChoiceState extends State<_FormationChoice> {
  final _focus = [
    for (final formation in ConstellationFormation.values)
      FocusNode(debugLabel: 'formation ${formation.name}'),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus[widget.selected.index].requestFocus();
    });
  }

  @override
  void dispose() {
    for (final node in _focus) {
      node.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    return Wrap(
      spacing: tt.tightGap,
      runSpacing: tt.tightGap,
      children: [
        for (final formation in ConstellationFormation.values)
          ChoiceChip(
            key: Key('constellation.selection.formation.${formation.name}'),
            focusNode: _focus[formation.index],
            label: Text(switch (formation) {
              ConstellationFormation.sector =>
                l10n.constellationArrangeFormationSector,
              ConstellationFormation.row =>
                l10n.constellationArrangeFormationRow,
              ConstellationFormation.grid =>
                l10n.constellationArrangeFormationGrid,
              ConstellationFormation.circle =>
                l10n.constellationArrangeFormationCircle,
            }),
            selected: formation == widget.selected,
            // Choosing does not change the chips' widths.
            showCheckmark: false,
            onSelected: (_) => widget.onSelected(formation),
          ),
      ],
    );
  }
}
