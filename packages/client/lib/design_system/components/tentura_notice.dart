import 'package:flutter/material.dart';

import '../tentura_text.dart';
import '../tentura_tokens.dart';
import '../tentura_tone.dart';
import 'tentura_inset_box.dart';
import 'tentura_status_text.dart';
import 'tentura_tech_card.dart';
import 'tentura_text_action.dart';

enum _NoticeSurface { plain, card, inset, bar }

/// Inline explanation with optional context and one action.
///
/// [TenturaStatusText] handles a single status line. `TenturaEmptyState` takes
/// over an empty surface. A notice groups its copy and controls in place.
class TenturaNotice extends StatelessWidget {
  const TenturaNotice({
    this.icon,
    this.title,
    this.message,
    this.actionLabel,
    this.onAction,
    this.child,
    this.tone = TenturaTone.neutral,
    this.messageKey,
    this.messageMaxLines,
    super.key,
  }) : assert(tone != TenturaTone.attention, _unsupportedToneMessage),
       leading = null,
       trailing = null,
       padding = null,
       messageStyle = null,
       _surface = _NoticeSurface.plain;

  const TenturaNotice.card({
    this.icon,
    this.title,
    this.message,
    this.actionLabel,
    this.onAction,
    this.child,
    this.tone = TenturaTone.neutral,
    this.messageKey,
    this.messageMaxLines,
    super.key,
  }) : assert(tone != TenturaTone.attention, _unsupportedToneMessage),
       leading = null,
       trailing = null,
       padding = null,
       messageStyle = null,
       _surface = _NoticeSurface.card;

  const TenturaNotice.inset({
    this.icon,
    this.title,
    this.message,
    this.actionLabel,
    this.onAction,
    this.child,
    this.tone = TenturaTone.neutral,
    this.messageKey,
    this.messageMaxLines,
    this.trailing,
    this.padding,
    this.messageStyle,
    super.key,
  }) : assert(tone != TenturaTone.attention, _unsupportedToneMessage),
       leading = null,
       _surface = _NoticeSurface.inset;

  const TenturaNotice.bar({
    this.icon,
    this.leading,
    this.title,
    this.message,
    this.actionLabel,
    this.onAction,
    this.child,
    this.tone = TenturaTone.neutral,
    this.messageKey,
    this.messageMaxLines,
    super.key,
  }) : assert(tone != TenturaTone.attention, _unsupportedToneMessage),
       assert(
         icon == null || leading == null,
         'A notice bar takes either an icon or a custom leading widget.',
       ),
       trailing = null,
       padding = null,
       messageStyle = null,
       _surface = _NoticeSurface.bar;

  static const _unsupportedToneMessage =
      'TenturaNotice supports neutral, info, warn, danger, and good tones.';

  final IconData? icon;

  /// An alternative to the bar icon, for statuses with ongoing progress.
  final Widget? leading;

  /// Inline control for an inset notice that already reserves space at the end.
  final Widget? trailing;
  final EdgeInsetsGeometry? padding;

  final String? title;
  final String? message;

  /// Typography override for an inset notice; the copy stays muted.
  final TextStyle? messageStyle;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Widget? child;
  final TenturaTone tone;
  final Key? messageKey;
  final int? messageMaxLines;
  final _NoticeSurface _surface;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final glyph = icon;
    final leadingWidget = glyph == null
        ? leading
        : Icon(glyph, size: tt.iconSize, color: tenturaToneColor(tt, tone));
    final copy = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title case final heading?)
          Text(heading, style: TenturaText.titleSmall(tt.text)),
        if (message case final body?) ...[
          if (title != null) SizedBox(height: tt.tightGap),
          Text(
            body,
            key: messageKey,
            maxLines: messageMaxLines,
            style:
                messageStyle?.copyWith(color: tt.textMuted) ??
                TenturaText.bodySmall(tt.textMuted),
          ),
        ],
        if ((actionLabel, onAction) case (final label?, final callback?))
          TenturaTextAction(
            label: label,
            onPressed: callback,
            flushStart: true,
            minInteractive: true,
          ),
        if (child case final extra?) ...[
          SizedBox(height: tt.tightGap),
          extra,
        ],
      ],
    );
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: trailing == null
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        if (leadingWidget != null) ...[
          leadingWidget,
          SizedBox(width: tt.iconTextGap),
        ],
        Flexible(
          fit: trailing == null ? FlexFit.loose : FlexFit.tight,
          // A height-capped inset notice (the Field hold hint) scrolls its
          // copy and keeps the trailing control in place.
          child: trailing == null
              ? copy
              : SingleChildScrollView(primary: false, child: copy),
        ),
        ?trailing,
      ],
    );
    return switch (_surface) {
      _NoticeSurface.plain => content,
      _NoticeSurface.card => TenturaTechCard(child: content),
      _NoticeSurface.inset => TenturaInsetBox(
        padding: padding,
        child: Material(type: MaterialType.transparency, child: content),
      ),
      _NoticeSurface.bar => SizedBox(
        width: double.infinity,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: tt.screenHPadding,
            vertical: tt.tightGap,
          ),
          child: content,
        ),
      ),
    };
  }
}
