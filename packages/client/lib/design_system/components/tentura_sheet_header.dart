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
    this.onClose,
    super.key,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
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
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (subtitle case final detail?) ...[
                  SizedBox(height: tt.tightGap),
                  Text(detail, style: TenturaText.bodySmall(tt.textMuted)),
                ],
              ],
            ),
          ),
          TenturaDismissButton(
            label:
                L10n.of(context)?.buttonClose ??
                MaterialLocalizations.of(context).closeButtonTooltip,
            emphasised: true,
            onPressed: onClose ?? () => Navigator.maybePop(context),
          ),
        ],
      ),
    );
  }
}
