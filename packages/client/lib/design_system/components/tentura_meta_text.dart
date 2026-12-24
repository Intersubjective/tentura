import 'package:flutter/material.dart';

import '../tentura_text.dart';
import '../tentura_tokens.dart';

/// Muted metadata line (timestamps, middots) using the `bodySmall` role.
class TenturaMetaText extends StatelessWidget {
  const TenturaMetaText(
    this.text, {
    super.key,
    this.maxLines = 1,
    this.overflow = TextOverflow.ellipsis,
    this.tabular = false,
    this.semanticsLabel,
  });

  final String text;
  final int maxLines;
  final TextOverflow overflow;
  final bool tabular;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final style = TenturaText.bodySmall(context.tt.textMuted);
    return Text(
      text,
      maxLines: maxLines,
      overflow: overflow,
      style: tabular ? TenturaText.withTabular(style) : style,
      semanticsLabel: semanticsLabel,
    );
  }
}
