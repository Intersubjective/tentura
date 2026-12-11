import 'package:flutter/material.dart';

import '../tentura_spacing.dart';
import '../tentura_text.dart';
import '../tentura_tokens.dart';
import 'tentura_count_badge.dart';

/// Section title with an optional count badge, subtitle, and trailing widget.
class TenturaSectionHeader extends StatelessWidget {
  const TenturaSectionHeader({
    required this.label,
    super.key,
    this.count,
    this.attentionCount = false,
    String? subtitle,
    String? helperText,
    this.trailing,
    this.inset = false,
    this.semanticsIdentifier,
  }) : subtitle = subtitle ?? helperText;

  final String label;
  final int? count;
  final bool attentionCount;
  final String? subtitle;
  final Widget? trailing;

  /// Applies the responsive screen gutter on both sides.
  final bool inset;

  final String? semanticsIdentifier;

  String? get helperText => subtitle;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;

    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                label.toUpperCase(),
                style: TenturaText.sectionTitle(tt.text),
              ),
            ),
            if (count case final value?) ...[
              SizedBox(width: tt.iconTextGap),
              if (attentionCount)
                TenturaCountBadge.attention(count: value)
              else
                TenturaCountBadge.neutral(count: value),
            ],
          ],
        ),
        if (subtitle case final detail?) ...[
          SizedBox(height: tt.tightGap),
          Text(
            detail,
            style: TenturaText.bodySmall(tt.textMuted),
          ),
        ],
      ],
    );

    final header = Semantics(
      container: true,
      header: true,
      identifier: semanticsIdentifier,
      child: title,
    );
    final action = trailing;
    return Padding(
      padding: EdgeInsetsDirectional.only(
        start: inset ? tt.screenHPadding : 0,
        end: inset ? tt.screenHPadding : 0,
        top: tt.sectionGap,
        bottom: TenturaSpacing.headingGap,
      ),
      child: action == null
          ? header
          : Row(
              children: [
                Expanded(child: header),
                SizedBox(width: tt.iconTextGap),
                action,
              ],
            ),
    );
  }
}
