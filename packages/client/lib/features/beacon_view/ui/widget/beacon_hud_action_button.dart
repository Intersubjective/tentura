import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/widget/tentura_focus_semantics.dart';

/// Compact beacon HUD action control (matches operational header rail, e.g. Forward).
class BeaconHudActionButton extends StatelessWidget {
  const BeaconHudActionButton({
    required this.icon,
    required this.label,
    super.key,
    this.onPressed,
    this.filled = false,
    this.minimumSize,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool filled;
  final Size? minimumSize;

  @override
  Widget build(BuildContext context) {
    final labelStyle = Theme.of(context).textTheme.labelMedium;
    if (filled) {
      return FilledButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: 16),
        label: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        style: FilledButton.styleFrom(
          textStyle: labelStyle,
          padding: const EdgeInsets.symmetric(
            horizontal: TenturaSpacing.row,
            vertical: TenturaSpacing.row,
          ),
          visualDensity: VisualDensity.compact,
          minimumSize: minimumSize,
        ),
      );
    }
    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 16),
      label: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: labelStyle,
      ),
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(
          horizontal: TenturaSpacing.row,
          vertical: TenturaSpacing.row,
        ),
        visualDensity: VisualDensity.compact,
        minimumSize: minimumSize,
      ),
    );
  }
}

/// Icon-only HUD action (same chrome as [BeaconHudActionButton], for compact slots).
class BeaconHudIconActionButton extends StatelessWidget {
  const BeaconHudIconActionButton({
    required this.icon,
    required this.tooltip,
    super.key,
    this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return TenturaFocusSemantics(
      builder: (_, focused) => Semantics(
        button: true,
        label: tooltip,
        focused: onPressed == null ? null : focused,
        onTap: onPressed,
        excludeSemantics: true,
        child: Tooltip(
          message: tooltip,
          child: OutlinedButton(
            onPressed: onPressed,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(44, 40),
              padding: const EdgeInsets.symmetric(
                horizontal: TenturaSpacing.row,
                vertical: TenturaSpacing.row,
              ),
              visualDensity: VisualDensity.compact,
            ),
            child: Icon(icon, size: 16),
          ),
        ),
      ),
    );
  }
}
