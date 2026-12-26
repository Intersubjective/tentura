import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

/// Hands the Home shell's banner to the tab screens, which show it in their
/// empty state with [ShellBannerSlot].
class ShellBannerScope extends InheritedWidget {
  const ShellBannerScope({
    required this.banner,
    required super.child,
    super.key,
  });

  final WidgetBuilder banner;

  static WidgetBuilder? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ShellBannerScope>()?.banner;

  @override
  bool updateShouldNotify(ShellBannerScope oldWidget) => false;
}

/// The shell banner, if any, after the main action of a home tab's empty
/// state. A tab with content never shows it; Settings keeps a permanent entry.
class ShellBannerSlot extends StatelessWidget {
  const ShellBannerSlot({super.key});

  @override
  Widget build(BuildContext context) {
    final banner = ShellBannerScope.maybeOf(context);
    if (banner == null) return const SizedBox.shrink();
    return Align(
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: TenturaSpacing.emptyStateMaxWidth,
        ),
        child: TenturaAnimatedHeight(child: Builder(builder: banner)),
      ),
    );
  }
}
