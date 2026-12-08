import 'package:flutter/material.dart';

/// Shows a popup menu aligned to [anchorContext]'s render box.
///
/// Workaround: PopupMenuButton with a custom child often drops taps on Flutter
/// web (especially mobile Firefox). Prefer this helper from TextButton or
/// IconButton onPressed, or use PopupMenuButton.icon for icon-only triggers.
/// See flutter/flutter#164282 and beacon-create picker rows (InkWell).
Future<T?> showAnchoredPopupMenu<T>({
  required BuildContext anchorContext,
  required List<PopupMenuEntry<T>> items,
}) async {
  final box = anchorContext.findRenderObject() as RenderBox?;
  if (box == null || !box.hasSize) return null;

  final overlay =
      Overlay.of(anchorContext).context.findRenderObject() as RenderBox?;
  if (overlay == null) return null;

  final position = RelativeRect.fromRect(
    Rect.fromPoints(
      box.localToGlobal(Offset.zero, ancestor: overlay),
      box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay),
    ),
    Offset.zero & overlay.size,
  );

  return _showPopupMenu(
    context: anchorContext,
    position: position,
    items: items,
  );
}

/// Shows a popup menu with its top-left at [globalPosition], adjusted to fit
/// inside the navigator's overlay. Returns the selected value or null.
Future<T?> showPointerPopupMenu<T>({
  required BuildContext context,
  required Offset globalPosition,
  required List<PopupMenuEntry<T>> items,
  AnimationStyle? popUpAnimationStyle,
}) async {
  final overlay = Navigator.of(context).overlay?.context.findRenderObject();
  if (overlay is! RenderBox || !overlay.hasSize) return null;

  return _showPopupMenu(
    context: context,
    position: _PointerMenuPosition(overlay.globalToLocal(globalPosition)),
    items: items,
    popUpAnimationStyle: popUpAnimationStyle,
  );
}

Future<T?> _showPopupMenu<T>({
  required BuildContext context,
  required RelativeRect position,
  required List<PopupMenuEntry<T>> items,
  AnimationStyle? popUpAnimationStyle,
}) => showMenu<T>(
  context: context,
  position: position,
  items: items,
  popUpAnimationStyle: popUpAnimationStyle,
);

final class _PointerMenuPosition extends RelativeRect {
  // Material grows the menu to the right when the right inset exceeds the
  // left inset. It still clamps the finished menu to the chosen display pane.
  _PointerMenuPosition(Offset pointer)
    : super.fromLTRB(pointer.dx, pointer.dy, pointer.dx + 1, 0);

  // Keep the actual pointer as the origin for choosing a pane on a foldable.
  @override
  Rect toRect(Rect container) =>
      (container.topLeft + Offset(left, top)) & Size.zero;
}
