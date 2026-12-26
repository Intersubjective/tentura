import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

/// Hands the Home shell's banner to the tab screens, which show it under their
/// app bar with [ShellBannerSlot].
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

/// A home-tab root's body with the shell banner, if any, on top of it: below
/// the app bar, as Material places a banner, and inside the content column.
class ShellBannerSlot extends StatelessWidget {
  const ShellBannerSlot({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final banner = ShellBannerScope.maybeOf(context);
    if (banner == null) return child;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TenturaContentColumn(child: Builder(builder: banner)),
        Expanded(child: child),
      ],
    );
  }
}
