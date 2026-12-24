import 'package:flutter/material.dart';

import '../tentura_radii.dart';
import '../tentura_text.dart';
import '../tentura_tokens.dart';
import '../tentura_tone.dart';
import 'tentura_status_text.dart';

/// Read-only, single-line chip for a semantic tone or a plain colored label.
class TenturaToneChip extends StatelessWidget {
  const TenturaToneChip({
    required this.label,
    required this.tone,
    this.icon,
    this.outlined = false,
    this.semanticsLabel,
    super.key,
  }) : _plainColor = null;

  const TenturaToneChip.plain({
    required this.label,
    required Color color,
    this.icon,
    this.semanticsLabel,
    super.key,
  }) : tone = TenturaTone.neutral,
       _plainColor = color,
       outlined = false;

  final String label;
  final TenturaTone tone;
  final Color? _plainColor;
  final IconData? icon;
  final bool outlined;

  /// Replaces the visible label in the semantics tree when provided.
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final foreground = _plainColor ?? tenturaToneColor(tt, tone);
    final iconData = icon;
    Widget content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (iconData != null) ...[
          Icon(iconData, size: tt.iconSize * 0.65, color: foreground),
          SizedBox(width: tt.iconTextGap),
        ],
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TenturaText.labelSmall(foreground),
          ),
        ),
      ],
    );
    if (_plainColor == null) {
      content = Container(
        padding: EdgeInsets.symmetric(
          horizontal: tt.iconTextGap,
          vertical: tt.tightGap,
        ),
        decoration: BoxDecoration(
          color: foreground.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(TenturaRadii.avatar),
          border: outlined
              ? Border.all(color: foreground.withValues(alpha: 0.45))
              : null,
        ),
        child: content,
      );
    }
    final spokenLabel = semanticsLabel;
    return spokenLabel == null
        ? content
        : Semantics(
            container: true,
            excludeSemantics: true,
            label: spokenLabel,
            child: content,
          );
  }
}
