import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'package:tentura/app/platform/browser_history_position.dart';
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
/// At compact width a touch or stylus long-press ([pointerDeviceKind]) opens
/// the same bottom sheet as [showAnchoredPopupMenu]. A mouse, or a caller that
/// does not name its pointer, keeps the popup at the pointer.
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
  ensureBrowserMenuBackEntry();
  return showTenturaAdaptiveSheet<T>(
    context: context,
    useRootNavigator: true,
    useBottomSafeArea: true,
    builder: (sheetContext) {
      final tt = sheetContext.tt;
      return TenturaSheetBody(
        header: title == null ? null : TenturaSheetHeader(title: title),
        // The rows bring their own side gutter.
        padding: EdgeInsetsDirectional.only(bottom: tt.rowGap),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final entry in items)
              switch (entry) {
                PopupMenuDivider() => const Divider(height: 1),
                final PopupMenuItem<T> item => ListTile(
                  key: item.key,
                  enabled: item.enabled,
                  // As tight as a touch target allows: a long menu must fit a
                  // small phone, not end in the middle of a row.
                  minTileHeight: kMinInteractiveDimension,
                  contentPadding: EdgeInsetsDirectional.symmetric(
                    horizontal: tt.screenHPadding,
                  ),
                  title: item.child,
                  // Close first, as PopupMenuItem does: onTap may open another
                  // sheet, which a later pop would close instead of this one.
                  onTap: () {
                    // Run navigation only after the sheet route is gone. Calling
                    // onTap in the same turn as pop leaves the menu sheet under
                    // the pushed page on web, so browser Back resurrects it.
                    final action = item.onTap;
                    Navigator.pop(sheetContext, item.value);
                    if (action != null) {
                      SchedulerBinding.instance.addPostFrameCallback(
                        (_) => action(),
                      );
                    }
                  },
                ),
                _ => entry,
              },
          ],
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
}) {
  ensureBrowserMenuBackEntry();
  return showMenu<T>(
    context: context,
    position: position,
    items: items,
    popUpAnimationStyle: popUpAnimationStyle,
  );
}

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
