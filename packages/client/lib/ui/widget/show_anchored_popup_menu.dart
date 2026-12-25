import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

/// Shows a popup menu aligned to [anchorContext]'s render box.
///
/// On compact widths the same entries open in a bottom sheet; wider layouts keep
/// the anchored popup. Workaround: PopupMenuButton with a custom child often
/// drops taps on Flutter web (especially mobile Firefox). Prefer this helper
/// from TextButton or IconButton onPressed, or use PopupMenuButton.icon for
/// icon-only triggers on wide layouts only.
/// See flutter/flutter#164282 and beacon-create picker rows (InkWell).
Future<T?> showAnchoredPopupMenu<T>({
  required BuildContext anchorContext,
  required List<PopupMenuEntry<T>> items,
  String? sheetTitle,
}) async {
  if (items.isEmpty) return null;
  if (anchorContext.windowClass == WindowClass.compact) {
    return _showPopupMenuSheet<T>(
      context: anchorContext,
      items: items,
      title: sheetTitle,
    );
  }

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
///
/// At compact width, touch and stylus long-press use the same bottom sheet as
/// [showAnchoredPopupMenu]; mouse secondary tap keeps the pointer popup.
Future<T?> showPointerPopupMenu<T>({
  required BuildContext context,
  required Offset globalPosition,
  required List<PopupMenuEntry<T>> items,
  AnimationStyle? popUpAnimationStyle,
  PointerDeviceKind? pointerDeviceKind,
  String? sheetTitle,
}) async {
  if (items.isEmpty) return null;
  final touchPointer =
      pointerDeviceKind == null ||
      pointerDeviceKind == PointerDeviceKind.touch ||
      pointerDeviceKind == PointerDeviceKind.stylus;
  if (context.windowClass == WindowClass.compact && touchPointer) {
    return _showPopupMenuSheet<T>(
      context: context,
      items: items,
      title: sheetTitle,
    );
  }

  final overlay = Navigator.of(context).overlay?.context.findRenderObject();
  if (overlay is! RenderBox || !overlay.hasSize) return null;

  return _showPopupMenu(
    context: context,
    position: _PointerMenuPosition(overlay.globalToLocal(globalPosition)),
    items: items,
    popUpAnimationStyle: popUpAnimationStyle,
  );
}

Future<T?> _showPopupMenuSheet<T>({
  required BuildContext context,
  required List<PopupMenuEntry<T>> items,
  String? title,
}) {
  return showTenturaAdaptiveSheet<T>(
    context: context,
    useRootNavigator: true,
    useBottomSafeArea: true,
    builder: (sheetContext) {
      final tt = sheetContext.tt;
      final rows = <Widget>[];
      for (final entry in items) {
        switch (entry) {
          case PopupMenuDivider():
            if (rows.isNotEmpty) {
              rows.add(Divider(height: 1, indent: tt.menuTextStart));
            }
          case final PopupMenuItem<T> item:
            if (!item.enabled) {
              rows.add(
                Padding(
                  padding: EdgeInsetsDirectional.only(
                    start: tt.screenHPadding,
                    end: tt.screenHPadding,
                    top: tt.tightGap,
                    bottom: tt.tightGap,
                  ),
                  child: DefaultTextStyle.merge(
                    style: TenturaText.labelLarge(tt.textMuted),
                    child: item.child ?? const SizedBox.shrink(),
                  ),
                ),
              );
              continue;
            }
            rows.add(
              ListTile(
                key: item.key,
                enabled: item.enabled,
                contentPadding: EdgeInsetsDirectional.only(
                  start: tt.screenHPadding,
                  end: tt.screenHPadding,
                ),
                title: item.child,
                onTap: () {
                  item.onTap?.call();
                  Navigator.pop(sheetContext, item.value);
                },
              ),
            );
          default:
            continue;
        }
      }
      return TenturaSheetBody(
        header: title == null ? null : TenturaSheetHeader(title: title),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: rows,
        ),
      );
    },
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
