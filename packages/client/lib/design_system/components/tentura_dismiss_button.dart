import 'package:flutter/material.dart';

import '../tentura_tokens.dart';

/// The row dismiss action promoted from the mini-card's close control.
/// Owns the touch target and shares one accessible label across callers.
class TenturaDismissButton extends StatelessWidget {
  const TenturaDismissButton({
    required this.label,
    required this.onPressed,
    this.focusNode,
    this.emphasised = false,
    this.buttonKey,
    super.key,
  });

  final FocusNode? focusNode;
  final Key? buttonKey;
  final String label;
  final bool emphasised;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    return SizedBox(
      width: kMinInteractiveDimension,
      height: kMinInteractiveDimension,
      // #416: the icon label is the one announcement; the tooltip is for
      // the mouse only.
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: IconButton(
          key: buttonKey,
          focusNode: focusNode,
          onPressed: onPressed,
          iconSize: tt.iconSize,
          padding: EdgeInsets.zero,
          color: emphasised ? tt.text : tt.textFaint,
          icon: Icon(Icons.close, semanticLabel: label),
        ),
      ),
    );
  }
}
