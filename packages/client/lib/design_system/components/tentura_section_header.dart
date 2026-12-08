import 'package:flutter/material.dart';

import '../tentura_spacing.dart';
import '../tentura_text.dart';
import '../tentura_tokens.dart';
import 'tentura_count_badge.dart';

/// Section title with an optional count badge and muted subtitle.
class TenturaSectionHeader extends StatelessWidget {
  const TenturaSectionHeader({
    required this.label,
    super.key,
    this.count,
    this.attentionCount = false,
    String? subtitle,
    String? helperText,
    this.semanticsIdentifier,
  }) : subtitle = subtitle ?? helperText;

  final String label;
  final int? count;
  final bool attentionCount;
  final String? subtitle;
  final String? semanticsIdentifier;

  String? get helperText => subtitle;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;

    final header = Column(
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

    final identifier = semanticsIdentifier;
    return Padding(
      padding: EdgeInsets.only(
        top: tt.sectionGap,
        bottom: TenturaSpacing.headingGap,
      ),
      child: Semantics(
        header: true,
        identifier: identifier,
        child: header,
      ),
    );
  }
}
