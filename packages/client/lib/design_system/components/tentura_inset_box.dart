import 'package:flutter/material.dart';

import '../tentura_radii.dart';
import '../tentura_tokens.dart';
import 'tentura_tech_card.dart';

/// Tonal surface for content placed inside a card, such as a quote or preview.
///
/// [TenturaTechCardStatic] uses the outer card surface and its larger corners.
/// This box provides the inset surface and its attention treatment.
class TenturaInsetBox extends StatelessWidget {
  const TenturaInsetBox({required this.child, this.padding, super.key})
    : _attention = false;

  const TenturaInsetBox.attention({
    required this.child,
    this.padding,
    super.key,
  }) : _attention = true;

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final bool _attention;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final showBorder =
        _attention && Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: padding ?? EdgeInsets.all(tt.cardGap),
      decoration: BoxDecoration(
        color: _attention ? tt.attentionInset : tt.inset,
        borderRadius: const BorderRadius.all(
          Radius.circular(TenturaRadii.inset),
        ),
        border: showBorder ? Border.all(color: tt.attentionInsetBorder) : null,
      ),
      child: child,
    );
  }
}
