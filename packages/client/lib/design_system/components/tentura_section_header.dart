import 'package:flutter/material.dart';

import 'package:tentura/ui/widget/one_node_button.dart';

import '../tentura_spacing.dart';
import '../tentura_text.dart';
import '../tentura_tokens.dart';
import 'tentura_count_badge.dart';

/// Exactly one owner of the vertical space around a heading.
enum SectionSpacing {
  /// Start a new section; no preceding spacer or parent Column.spacing.
  separated,

  /// Card or preceding content already supplies the top gap.
  flushTop,

  /// Both edges are owned by the host (e.g. an accordion's tap target).
  embedded,
}

/// Section title with an optional count badge, inline hint, subtitle, and
/// trailing widget. With [onToggle] it is the button that opens and closes the
/// section below it.
class TenturaSectionHeader extends StatelessWidget {
  const TenturaSectionHeader({
    required this.label,
    required this.spacing,
    super.key,
    this.count,
    this.attentionCount = false,
    this.subtitle,
    this.subtitleContent,
    this.helperText,
    this.trailing,
    this.inset = false,
    this.semanticsIdentifier,
    this.expanded = false,
    this.onToggle,
  }) : assert(
         subtitle == null || subtitleContent == null,
         'Supply either a text subtitle or subtitle content, not both.',
       ),
       assert(
         onToggle == null || trailing == null,
         'The arrow of a section that folds stands in the trailing place.',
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

  final SectionSpacing spacing;

  final String? semanticsIdentifier;

  /// Whether the section below is open; only read with [onToggle].
  final bool expanded;
  final VoidCallback? onToggle;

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

    final toggle = onToggle;
    final header = toggle == null
        ? Semantics(
            container: true,
            header: true,
            identifier: semanticsIdentifier,
            child: title,
          )
        : _toggleButton(context, title, toggle);
    final action = trailing;
    return Padding(
      padding: EdgeInsetsDirectional.only(
        start: inset ? tt.screenHPadding : 0,
        end: inset ? tt.screenHPadding : 0,
        top: spacing == SectionSpacing.separated ? tt.sectionGap : 0,
        bottom: spacing == SectionSpacing.embedded
            ? 0
            : TenturaSpacing.headingGap,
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

  Widget _toggleButton(
    BuildContext context,
    Widget title,
    VoidCallback toggle,
  ) {
    final tt = context.tt;
    return OneNodeButton(
      identifier: semanticsIdentifier,
      enabled: true,
      label: label,
      expanded: expanded,
      onTap: toggle,
      child: InkWell(
        onTap: toggle,
        child: ConstrainedBox(
          constraints: TenturaSpacing.interactiveMinConstraints,
          child: Row(
            children: [
              Expanded(child: title),
              SizedBox(width: tt.iconTextGap),
              Icon(
                expanded ? Icons.expand_less : Icons.expand_more,
                size: tt.iconSize,
                color: tt.icon,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
