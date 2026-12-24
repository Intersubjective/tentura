import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart';

/// Use at pointer down for both the graph and its node menu recognizers.
bool isGraphContextClick(int buttons) =>
    buttons == kSecondaryMouseButton ||
    (buttons == kPrimaryMouseButton &&
        defaultTargetPlatform == TargetPlatform.macOS &&
        HardwareKeyboard.instance.isControlPressed);

/// Resolves a stable node id for scene topology and layout.
typedef GraphNodeIdResolver<N> = GraphNodeId Function(N node);

/// Resolves a stable edge id for scene topology and layout.
typedef GraphEdgeIdResolver<E> = GraphEdgeId Function(E edge);

/// Resolves layout node size from a payload.
typedef GraphNodeSizeResolver<N> = double Function(N node);

/// Resolves whether a node is fixed during force-directed simulation.
typedef GraphNodeSimulationFixedResolver<N> = bool Function(N node);

/// Resolves an edge source payload.
typedef GraphEdgeSourceResolver<E, N> = N Function(E edge);

/// Resolves an edge destination payload.
typedef GraphEdgeDestinationResolver<E, N> = N Function(E edge);

/// Called when a node drag is captured.
typedef NodeDragStartCallback<N> = void Function(
  N node,
  Offset scenePosition,
);

/// Called while a captured node moves.
typedef NodeDragUpdateCallback<N> = void Function(
  N node,
  Offset scenePosition,
  Offset globalPosition,
);

/// Optional transform applied to a proposed drag centre before presentation.
///
/// Return the centre that should be displayed and reported to drag callbacks.
/// When null, the raw grab-offset centre is used unchanged.
typedef NodeDragPositionTransform<N> = Offset Function(
  N node,
  Offset proposedSceneCentre,
);

/// Called when a captured node drag ends with all pointers released.
typedef NodeDragEndCallback<N> = void Function(
  N node,
  Offset scenePosition,
  Offset globalPosition,
);

/// Called when a node drag is cancelled without a successful drop write.
typedef NodeDragCancelCallback<N> = void Function(N node);

/// Called when a pointer releases over a node without starting a drag.
typedef NodeTapCallback<N> = void Function(N node);

/// Called after a touch/stylus hold on a draggable node within [kTouchSlop].
///
/// Return true to lift the node and continue the same pointer as a drag.
typedef NodeLongPressCallback<N> = bool Function(
  N node,
  Offset scenePosition,
);

/// Optional override for which node a tap resolves to (scene coordinates).
typedef NodeTapHitTester = GraphNodeId? Function(
  Offset scenePosition,
  List<GraphNodeId> orderedNodeIds,
);

/// Returns whether [node] may be dragged when node-drag hooks are enabled.
typedef CanDragNodePredicate<N> = bool Function(N node);

/// Configuration for the graph view.
/// Used as a convenient way to pass multiple parameters
/// to the internal widgets.
@immutable
class GraphViewConfiguration {
  /// { @nodoc }
  const GraphViewConfiguration({
    required this.nodeBuilder,
    required this.edgePainter,
    required this.labelBuilder,
    required this.canvasBackgroundBuilder,
    required this.builder,
    this.canDragNodePredicate,
    this.onNodeDragStart,
    this.onNodeDragUpdate,
    this.onNodeDragEnd,
    this.onNodeDragCancel,
    this.transformNodeDragPosition,
    this.onNodeTap,
    this.onCanvasTap,
    this.onCanvasSecondaryTap,
    this.onCanvasLongPress,
    this.onCanvasLongPressDrag,
    this.onCanvasLongPressDragFailed,
    this.onNodeLongPress,
    this.nodeTapHitTester,
    this.nodePaintOrder,
    this.touchNodeDragLocked = false,
    this.cancelNodeDragOnMultiTouch = false,
  });

  /// { @nodoc }
  final NodeBuilder<dynamic> nodeBuilder;

  /// { @nodoc }
  final EdgePainter<dynamic, dynamic> edgePainter;

  /// { @nodoc }
  final LabelBuilder<dynamic>? labelBuilder;

  /// { @nodoc }
  final WidgetBuilder? canvasBackgroundBuilder;

  /// { @nodoc }
  final ChildBuilder? builder;

  /// Optional predicate for draggable nodes. Defaults to allowing drag.
  final CanDragNodePredicate<dynamic>? canDragNodePredicate;

  /// Optional node-drag lifecycle hooks. When all are null the graph keeps the
  /// stock [InteractiveViewer] behaviour.
  final NodeDragStartCallback<dynamic>? onNodeDragStart;

  /// { @nodoc }
  final NodeDragUpdateCallback<dynamic>? onNodeDragUpdate;

  /// { @nodoc }
  final NodeDragEndCallback<dynamic>? onNodeDragEnd;

  /// { @nodoc }
  final NodeDragCancelCallback<dynamic>? onNodeDragCancel;

  /// Optional clamp/transform of the dragged node centre during pointer move.
  final NodeDragPositionTransform<dynamic>? transformNodeDragPosition;

  /// Optional short-press selection hook using scene hit order.
  final NodeTapCallback<dynamic>? onNodeTap;

  /// Called for a primary short press that hits no node, in scene coordinates.
  final void Function(Offset scenePosition)? onCanvasTap;

  /// Called for a secondary short press on empty canvas, in scene coordinates.
  final void Function(Offset scenePosition)? onCanvasSecondaryTap;

  /// Called for a primary long press that hits no node, in scene coordinates.
  final void Function(Offset scenePosition)? onCanvasLongPress;

  /// Resolves the node an empty-canvas primary long press lifts, in scene
  /// coordinates. The lift runs through the node drag hooks with the press's
  /// grab offset; a lift released before the pointer moves past touch slop
  /// ends as a cancel. Null leaves the press to [onCanvasLongPress].
  final GraphNodeId? Function(Offset scenePosition)? onCanvasLongPressDrag;

  /// Called when [onCanvasLongPressDrag] named a node the press could not
  /// grab (it has no position on the graph). No node drag started, so neither
  /// [onNodeDragEnd] nor [onNodeDragCancel] will follow: the app must undo
  /// whatever it set up when it named the node.
  final void Function(GraphNodeId nodeId)? onCanvasLongPressDragFailed;

  /// Touch/stylus long press on a draggable node; never fires with canvas long
  /// press for the same gesture.
  final NodeLongPressCallback<dynamic>? onNodeLongPress;

  /// When true, touch and stylus presses on nodes pan the camera instead of
  /// capturing the node. Mouse and trackpad drags are unchanged.
  final bool touchNodeDragLocked;

  /// Cancel rather than commit a node move when another pointer joins.
  final bool cancelNodeDragOnMultiTouch;

  /// Optional tap target resolver; defaults to the body hit-test result.
  final NodeTapHitTester? nodeTapHitTester;

  /// Optional shared paint/hit order. Later entries paint and hit-test on top.
  final List<GraphNodeId>? nodePaintOrder;

  /// Whether node-drag hooks are active.
  bool get nodeDragEnabled =>
      onNodeDragStart != null ||
      onNodeDragUpdate != null ||
      onNodeDragEnd != null ||
      onNodeDragCancel != null;

  /// Whether the node pointer layer is active.
  bool get nodePointerLayerEnabled =>
      nodeDragEnabled ||
      onNodeTap != null ||
      onCanvasTap != null ||
      onCanvasSecondaryTap != null ||
      onCanvasLongPress != null ||
      onCanvasLongPressDrag != null ||
      onNodeLongPress != null;

  /// Returns whether [node] may be dragged.
  bool isNodeDraggable(dynamic node) =>
      (canDragNodePredicate ?? _defaultCanDragNode)(node);

  static bool _defaultCanDragNode(dynamic node) => true;
}
