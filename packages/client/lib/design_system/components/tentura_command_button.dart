import 'package:flutter/material.dart';

import '../tentura_tokens.dart';

/// Outlined command with an optional leading icon and selected state.
class TenturaCommandButton extends StatelessWidget {
  const TenturaCommandButton({
    required this.label,
    super.key,
    this.onPressed,
    this.icon,
    this.selected = false,
    this.minInteractive = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final Widget? icon;
  final bool selected;

  /// When true, min height is [kMinInteractiveDimension] (48) instead of 40.
  final bool minInteractive;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final color = Theme.of(context).colorScheme.primary;
    final icon = this.icon;
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        minimumSize: minInteractive
            ? const Size(0, kMinInteractiveDimension)
            : null,
        side: selected ? BorderSide(color: color, width: 2) : null,
        backgroundColor: selected ? color.withValues(alpha: 0.08) : null,
      ),
      child: icon == null
          ? Text(label)
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                icon,
                SizedBox(width: tt.iconTextGap),
                Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
              ],
            ),
    );
  }
}
