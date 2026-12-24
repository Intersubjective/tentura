import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/widget/show_anchored_popup_menu.dart';

/// One magnet action, reachable by button, touch hold or secondary click.
/// A held source can also be dragged; releasing it without moving opens its
/// menu instead, so the hold menu does not steal a drag in progress.
class ConstellationTagMagnetControl extends StatefulWidget {
  const ConstellationTagMagnetControl({
    required this.child,
    required this.actionLabel,
    required this.onAction,
    this.onDrop,
    this.inScrollableRow = false,
    super.key,
  });

  final Widget child;
  final String actionLabel;
  final VoidCallback onAction;
  final ValueChanged<Offset>? onDrop;

  /// A horizontal swipe belongs to the tag strip. Once a vertical drag
  /// wins, the tag can still travel freely in both directions.
  final bool inScrollableRow;

  @override
  State<ConstellationTagMagnetControl> createState() =>
      _ConstellationTagMagnetControlState();
}

class _ConstellationTagMagnetControlState
    extends State<ConstellationTagMagnetControl> {
  Offset? _start;
  int? _pointer;

  // A second finger can land anywhere on the canvas, outside this control.
  // Invalidate the drop before either draggable reports its end (also on
  // cancellation), and watch only for the lifetime of the first pointer.
  void _begin(PointerDownEvent event) {
    if (_pointer != null) return;
    _pointer = event.pointer;
    _start = event.position;
    GestureBinding.instance.pointerRouter.addGlobalRoute(_watchPointer);
  }

  void _watchPointer(PointerEvent event) {
    if (event is PointerDownEvent && event.pointer != _pointer) _start = null;
    if (event.pointer == _pointer &&
        (event is PointerUpEvent || event is PointerCancelEvent)) {
      _stopWatching();
    }
  }

  void _stopWatching() {
    if (_pointer == null) return;
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_watchPointer);
    _pointer = null;
    _start = null;
  }

  @override
  void dispose() {
    _stopWatching();
    super.dispose();
  }

  Future<void> _menu(Offset at) async {
    final selected = await showPointerPopupMenu<bool>(
      context: context,
      globalPosition: at,
      items: [
        PopupMenuItem(value: true, child: Text(widget.actionLabel)),
      ],
    );
    if (selected == true && mounted) widget.onAction();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<TenturaTokens>();
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: widget.child),
        IconButton(
          tooltip: widget.actionLabel,
          icon: Icon(
            Icons.more_vert,
            size: tokens?.inlineMetaIconSize,
            color: tokens?.icon,
          ),
          onPressed: () {
            final box = context.findRenderObject()! as RenderBox;
            unawaited(_menu(box.localToGlobal(box.size.center(Offset.zero))));
          },
        ),
      ],
    );
    final onDrop = widget.onDrop;
    final feedback = Material(child: widget.child);
    void finish(DraggableDetails details) {
      final start = _start;
      _start = null;
      if (!mounted || start == null) return;
      if ((details.offset - start).distance <= kTouchSlop) {
        unawaited(_menu(details.offset));
      } else {
        onDrop?.call(details.offset);
      }
    }

    return Listener(
      onPointerDown: _begin,
      onPointerCancel: (_) => _start = null,
      child: GestureDetector(
        onSecondaryTapUp: (details) => unawaited(_menu(details.globalPosition)),
        onLongPressStart: onDrop == null
            ? (details) => unawaited(_menu(details.globalPosition))
            : null,
        child: onDrop == null
            ? content
            // The first recognizer to win handles the whole gesture.
            // Keep hold-and-release for the menu and hold-then-drag too.
            : Draggable<bool>(
                data: true,
                affinity: widget.inScrollableRow ? Axis.vertical : null,
                dragAnchorStrategy: pointerDragAnchorStrategy,
                feedback: feedback,
                onDragEnd: finish,
                child: LongPressDraggable<bool>(
                  data: true,
                  dragAnchorStrategy: pointerDragAnchorStrategy,
                  feedback: feedback,
                  onDragEnd: finish,
                  child: content,
                ),
              ),
      ),
    );
  }
}
