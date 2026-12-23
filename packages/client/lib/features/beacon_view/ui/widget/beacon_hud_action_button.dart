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
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final labelStyle = Theme.of(context).textTheme.labelMedium;
    final padding = const EdgeInsets.symmetric(horizontal: TenturaSpacing.row);
    final chromeStyle = ButtonStyle(
      padding: WidgetStatePropertyAll(padding),
      minimumSize: WidgetStatePropertyAll(Size(0, tt.buttonHeight)),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: WidgetStatePropertyAll(labelStyle),
    );
    final chrome = filled
        ? FilledButton.icon(
            onPressed: onPressed,
            style: chromeStyle,
            icon: Icon(icon, size: 16),
            label: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          )
        : OutlinedButton.icon(
            onPressed: onPressed,
            style: chromeStyle,
            icon: Icon(icon, size: 16),
            label: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: labelStyle,
            ),
          );
    return _HudTouchTarget(onPressed: onPressed, child: chrome);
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
    final tt = context.tt;
    final chrome = OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        minimumSize: Size(48, tt.buttonHeight),
        padding: const EdgeInsets.symmetric(horizontal: TenturaSpacing.row),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Icon(icon, size: 16),
    );
    return TenturaFocusSemantics(
      builder: (_, focused) => Semantics(
        button: true,
        label: tooltip,
        focused: onPressed == null ? null : focused,
        onTap: onPressed,
        excludeSemantics: true,
        child: Tooltip(
          message: tooltip,
          child: _HudTouchTarget(
            onPressed: onPressed,
            minWidth: kMinInteractiveDimension,
            child: chrome,
          ),
        ),
      ),
    );
  }
}

class _HudTouchTarget extends StatelessWidget {
  const _HudTouchTarget({
    required this.child,
    required this.onPressed,
    this.minWidth = kMinInteractiveDimension,
  });

  final Widget child;
  final VoidCallback? onPressed;
  final double minWidth;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: minWidth,
        minHeight: kMinInteractiveDimension,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onPressed,
          customBorder: const StadiumBorder(),
          child: Align(
            alignment: Alignment.center,
            widthFactor: 1,
            heightFactor: 1,
            child: child,
          ),
        ),
      ),
    );
  }
}
