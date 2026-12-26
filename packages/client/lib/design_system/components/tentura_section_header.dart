import 'package:flutter/material.dart';

import '../tentura_spacing.dart';
import '../tentura_text.dart';
import '../tentura_tokens.dart';
import 'tentura_count_badge.dart';

/// Section title with an optional count badge, inline hint, subtitle, and
/// trailing widget.
class TenturaSectionHeader extends StatelessWidget {
  const TenturaSectionHeader({
    required this.label,
    super.key,
    this.count,
    this.attentionCount = false,
    this.subtitle,
    this.subtitleContent,
    this.helperText,
    this.trailing,
    this.inset = false,
    this.inCard = false,
    this.semanticsIdentifier,
  }) : assert(
         subtitle == null || subtitleContent == null,
         'Supply either a text subtitle or subtitle content, not both.',
       );

  final String label;
  final int? count;
  final bool attentionCount;
  final String? subtitle;
  final Widget? subtitleContent;

  /// Muted hint next to the heading; wraps below when space is limited.
  final String? helperText;
  final Widget? trailing;

  /// Applies the responsive screen gutter on both sides.
  final bool inset;

  /// Heads a card's content: the card's own padding is the space above.
  final bool inCard;

  final String? semanticsIdentifier;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;

    final heading = Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            label,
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
    );
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (helperText case final hint?)
          Wrap(
            spacing: tt.iconTextGap,
            runSpacing: tt.tightGap,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              heading,
              Text(hint, style: TenturaText.bodySmall(tt.textMuted)),
            ],
          )
        else
          heading,
        if (subtitle case final detail?) ...[
          SizedBox(height: tt.tightGap),
          Text(
            detail,
            style: TenturaText.bodySmall(tt.textMuted),
          ),
        ],
        if (subtitleContent case final content?) ...[
          SizedBox(height: tt.tightGap),
          content,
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
        top: inCard ? 0 : tt.sectionGap,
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
