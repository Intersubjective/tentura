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
    this.keyboardOnly = false,
    this.buttonKey,
    super.key,
  });

  final FocusNode? focusNode;
  final Key? buttonKey;
  final String label;
  final bool emphasised;

  /// Keeps the named assistive-technology action and Tab stop without a
  /// hidden pointer target. A check appears only when the action has focus.
  final bool keyboardOnly;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: kMinInteractiveDimension,
    height: kMinInteractiveDimension,
    child: keyboardOnly ? _keyboardAction() : _iconButton(context),
  );

  // #416: the icon label is the one announcement; the tooltip is for the
  // mouse only.
  Widget _iconButton(BuildContext context) {
    final tt = context.tt;
    return Tooltip(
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
    );
  }

  Widget _keyboardAction() => Semantics(
    key: buttonKey,
    container: true,
    button: true,
    label: label,
    enabled: onPressed != null,
    onTap: onPressed,
    child: Actions(
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) => onPressed?.call(),
        ),
        ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
          onInvoke: (_) => onPressed?.call(),
        ),
      },
      child: Focus(
        focusNode: focusNode,
        canRequestFocus: onPressed != null,
        child: Builder(
          builder: (context) => Focus.of(context).hasPrimaryFocus
              ? Center(
                  child: Icon(
                    Icons.done,
                    size: context.tt.iconSize,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ),
    ),
  );
}
