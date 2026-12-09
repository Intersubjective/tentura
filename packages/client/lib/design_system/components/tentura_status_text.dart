import 'package:flutter/material.dart';

import '../tentura_radii.dart';
import '../tentura_spacing.dart';
import '../tentura_text.dart';
import '../tentura_tokens.dart';
import '../tentura_tone.dart';

/// Resolves a semantic [TenturaTone] to a theme token color.
Color tenturaToneColor(TenturaTokens tt, TenturaTone tone) => switch (tone) {
  TenturaTone.neutral => tt.textMuted,
  TenturaTone.info => tt.info,
  TenturaTone.attention => tt.attention,
  TenturaTone.good => tt.good,
  TenturaTone.warn => tt.warn,
  TenturaTone.danger => tt.danger,
  TenturaTone.emphasis => tt.text,
};

/// Colored status line: compact sans (see [TenturaText.status]), no Container/Chip.
class TenturaStatusText extends StatelessWidget {
  const TenturaStatusText(
    this.text, {
    super.key,
    this.tone = TenturaTone.neutral,
    this.maxLines = 1,
    this.textAlign,
    this.overflow,
    this.softWrap = true,
  });

  final String text;
  final TenturaTone tone;

  /// When null, the line wraps freely (list cards). App bars keep [maxLines] = 1.
  final int? maxLines;
  final TextAlign? textAlign;

  /// Defaults to [TextOverflow.clip] when [maxLines] is null (free
  /// wrapping: an ellipsis would still cut after the first line, #267) and
  /// to [TextOverflow.ellipsis] otherwise.
  final TextOverflow? overflow;
  final bool softWrap;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final effectiveOverflow =
        overflow ??
        (maxLines == null ? TextOverflow.clip : TextOverflow.ellipsis);
    return Text(
      text,
      maxLines: maxLines,
      overflow: effectiveOverflow,
      softWrap: softWrap,
      textAlign: textAlign,
      style: TenturaText.status(tenturaToneColor(tt, tone)),
    );
  }
}

/// The detail-header variant of [TenturaStatusText], with an inset surface
/// and a dot in the same tone as the label.
class TenturaStatusPill extends StatelessWidget {
  const TenturaStatusPill(
    this.text, {
    this.tone = TenturaTone.neutral,
    super.key,
  });

  final String text;
  final TenturaTone tone;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    return ConstrainedBox(
      constraints: const BoxConstraints(
        minHeight: TenturaSpacing.statusPillHeight,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tt.inset,
          borderRadius: BorderRadius.circular(TenturaRadii.pill),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: tt.iconTextGap),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(
                dimension: TenturaSpacing.statusPillDot,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: tenturaToneColor(tt, tone),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              SizedBox(width: tt.iconTextGap),
              Flexible(child: TenturaStatusText(text, tone: tone)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Dual-slot operational STATUS (`slot1 · slot2`) with independent tones.
class TenturaStatusLine extends StatelessWidget {
  const TenturaStatusLine({
    required this.slot1,
    required this.slot1Tone,
    this.slot2,
    this.slot2Tone,
    this.maxLines,
    this.overflow = TextOverflow.ellipsis,
    this.softWrap = true,
    super.key,
  });

  final String slot1;
  final String? slot2;
  final TenturaTone slot1Tone;
  final TenturaTone? slot2Tone;
  final int? maxLines;

  /// Unlike [TenturaStatusText], the default stays [TextOverflow.ellipsis]
  /// even with a null [maxLines]: app bars and card headers rely on it to
  /// keep the status on one line.
  final TextOverflow overflow;
  final bool softWrap;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final s2 = slot2?.trim() ?? '';
    if (s2.isEmpty) {
      return TenturaStatusText(
        slot1,
        tone: slot1Tone,
        maxLines: maxLines,
        overflow: overflow,
        softWrap: softWrap,
      );
    }

    final baseStyle = TenturaText.status(tenturaToneColor(tt, slot1Tone));
    final s2Tone = slot2Tone ?? TenturaTone.neutral;
    return Text.rich(
      TextSpan(
        style: baseStyle,
        children: [
          TextSpan(text: slot1),
          TextSpan(
            text: ' · ',
            style: TenturaText.status(
              tenturaToneColor(tt, TenturaTone.neutral),
            ),
          ),
          TextSpan(
            text: s2,
            style: TenturaText.status(tenturaToneColor(tt, s2Tone)),
          ),
        ],
      ),
      maxLines: maxLines,
      overflow: overflow,
      softWrap: softWrap,
    );
  }
}
