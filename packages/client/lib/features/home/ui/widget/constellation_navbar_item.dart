import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/test_ids.dart';

/// Field (Constellation) tab icon — deliberately badge-incapable (§9.2 anti-feed).
///
/// Uses the Tentura brand glyph ([TenturaIcons.graph]) in both presentations.
class ConstellationNavbarItem extends StatelessWidget {
  const ConstellationNavbarItem({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    identifier: TestIds.constellationNavItem,
    child: Icon(
      key: TestIds.key(TestIds.constellationNavItem),
      TenturaIcons.graph,
    ),
  );
}

/// Emphasis around the Field destination glyph, without its own tap target.
///
/// Selected: sky outline and info icon. Unselected: same gray as other tabs.
class CommandNavDisk extends StatelessWidget {
  const CommandNavDisk({
    required this.child,
    required this.selected,
    this.inactiveColor,
    super.key,
  });

  final Widget child;
  final bool selected;
  final Color? inactiveColor;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final inactive =
        inactiveColor ?? Theme.of(context).colorScheme.onSurfaceVariant;
    final accent = selected ? tt.info : inactive;
    return SizedBox.square(
      dimension: tt.navIndicatorSize.height,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tt.surface,
          shape: BoxShape.circle,
          border: Border.all(
            color: selected ? tt.skyBorder : inactive,
            width: selected ? 2 : 1,
          ),
        ),
        child: IconTheme(
          data: IconThemeData(size: tt.iconSize, color: accent),
          child: Center(child: child),
        ),
      ),
    );
  }
}
