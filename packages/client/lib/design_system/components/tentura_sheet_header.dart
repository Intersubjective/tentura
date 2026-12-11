import 'package:flutter/material.dart';

import '../../ui/l10n/l10n.dart';
import '../tentura_text.dart';
import '../tentura_tokens.dart';
import 'tentura_dismiss_button.dart';

/// Sheet title with optional supporting text and a leading widget.
///
/// `TenturaSectionHeader` uses uppercase section typography. Sheet titles
/// preserve their casing and use [TenturaDismissButton] for the close action.
class TenturaSheetHeader extends StatelessWidget {
  const TenturaSheetHeader({
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.closeEnabled = true,
    this.closeKey,
    this.titleFocusNode,
    this.onClose,
    super.key,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;

  /// An action shown before the close button.
  final Widget? trailing;
  final bool closeEnabled;
  final Key? closeKey;

  /// Focus and announce a replacement title when the sheet changes steps.
  final FocusNode? titleFocusNode;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final titleText = Text(
      title,
      style: Theme.of(context).textTheme.titleMedium,
    );
    final focusNode = titleFocusNode;
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        tt.screenHPadding,
        tt.rowGap,
        tt.screenHPadding / 2,
        tt.rowGap / 2,
      ),
      child: Row(
        children: [
          if (leading case final start?) ...[
            start,
            SizedBox(width: tt.iconTextGap),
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
            SizedBox(width: tt.tightGap),
            action,
          ],
          TenturaDismissButton(
            buttonKey: closeKey,
            label:
                L10n.of(context)?.buttonClose ??
                MaterialLocalizations.of(context).closeButtonTooltip,
            emphasised: true,
            onPressed: closeEnabled
                ? onClose ?? () => Navigator.maybePop(context)
                : null,
          ),
        ],
      ),
    );
  }
}
