import 'package:flutter/material.dart';

import '../tentura_tokens.dart';

/// One choice of a colour or drawing, shown by [child] itself: tag colours,
/// chat backgrounds. [child] draws the selected state; the choice is spoken
/// as [label].
class TenturaSwatchButton extends StatelessWidget {
  const TenturaSwatchButton({
    required this.label,
    required this.selected,
    required this.onTap,
    required this.child,
    this.dimension = kMinInteractiveDimension,
    super.key,
  }) : assert(
         dimension >= kMinInteractiveDimension,
         'A swatch keeps the minimum tap target.',
       );

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Widget child;
  final double dimension;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: label,
    excludeSemantics: true,
    onTap: onTap,
    child: InkResponse(
      onTap: onTap,
      radius: context.tt.buttonHeight / 2,
      child: SizedBox.square(
        dimension: dimension,
        child: Center(child: child),
      ),
    ),
  );
}
