import 'package:flutter/material.dart';

import '../../ui/l10n/l10n.dart';
import '../tentura_text.dart';
import '../tentura_tokens.dart';
import 'tentura_dismiss_button.dart';

/// Marks content laid out below a sheet's drag handle. The handle already
/// takes 48 px, so [TenturaSheetHeader] adds no top gap of its own there.
class TenturaSheetDragHandleScope extends InheritedWidget {
  const TenturaSheetDragHandleScope({required super.child, super.key});

  static bool of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<TenturaSheetDragHandleScope>() !=
      null;

  @override
  bool updateShouldNotify(TenturaSheetDragHandleScope oldWidget) => false;
}

/// Sheet title with optional supporting text and a leading widget.
///
/// `TenturaSectionHeader` uses uppercase section typography. Sheet titles
/// preserve their casing and use [TenturaDismissButton] for the close action.
class TenturaSheetHeader extends StatelessWidget {
  const TenturaSheetHeader({
    required this.title,
    this.subtitle,
    this.titleMaxLines,
    this.leading,
    this.leadingGap,
    this.trailing,
    this.trailingGap,
    this.showClose = true,
    this.closeEnabled = true,
    this.closeKey,
    this.closeFocusOrder,
    this.padding,
    this.crossAxisAlignment = CrossAxisAlignment.center,
    this.titleFocusNode,
    this.onClose,
    super.key,
  });

  final String title;
  final String? subtitle;
  final int? titleMaxLines;
  final Widget? leading;
  final double? leadingGap;

  /// An action shown before the close button.
  final Widget? trailing;
  final double? trailingGap;

  /// Hide the close control entirely, rather than disabling it in place.
  final bool showClose;
  final bool closeEnabled;
  final Key? closeKey;
  final FocusOrder? closeFocusOrder;

  /// Use zero when the parent already supplies the sheet's content inset.
  final EdgeInsetsGeometry? padding;
  final CrossAxisAlignment crossAxisAlignment;

  /// Focus and announce a replacement title when the sheet changes steps.
  final FocusNode? titleFocusNode;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final titleText = Text(
      title,
      style: Theme.of(context).textTheme.titleMedium,
      maxLines: titleMaxLines,
      overflow: titleMaxLines == null ? null : TextOverflow.ellipsis,
    );
    final focusNode = titleFocusNode;
    final close = showClose
        ? TenturaDismissButton(
            buttonKey: closeKey,
            label:
                L10n.of(context)?.buttonClose ??
                MaterialLocalizations.of(context).closeButtonTooltip,
            emphasised: true,
            onPressed: closeEnabled
                ? onClose ?? () => Navigator.maybePop(context)
                : null,
          )
        : null;
    final focusOrder = closeFocusOrder;
    return Padding(
      padding:
          padding ??
          EdgeInsetsDirectional.fromSTEB(
            tt.screenHPadding,
            TenturaSheetDragHandleScope.of(context) ? 0 : tt.rowGap,
            tt.screenHPadding / 2,
            tt.rowGap / 2,
          ),
      child: Row(
        crossAxisAlignment: crossAxisAlignment,
        children: [
          if (leading case final start?) ...[
            start,
            SizedBox(width: leadingGap ?? tt.iconTextGap),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  container: true,
                  header: true,
                  liveRegion: focusNode != null,
                  child: focusNode == null
                      ? titleText
                      : Focus(focusNode: focusNode, child: titleText),
                ),
                if (subtitle case final detail?) ...[
                  SizedBox(height: tt.tightGap),
                  Text(detail, style: TenturaText.bodySmall(tt.textMuted)),
                ],
              ],
            ),
          ),
          if (trailing case final action?) ...[
            SizedBox(width: trailingGap ?? tt.tightGap),
            action,
          ],
          if (close != null)
            if (focusOrder == null)
              close
            else
              FocusTraversalOrder(order: focusOrder, child: close),
        ],
      ),
    );
  }
}
