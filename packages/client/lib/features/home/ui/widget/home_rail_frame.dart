import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/navigation/home_tab.dart';

import '../bloc/home_attention_cubit.dart';
import 'home_rail_layout.dart';

/// Home's side navigation around a root route that covers the Home page.
///
/// Root browse routes (Request detail, Following, Rejected, Updates, other
/// people's profiles, Edit profile) are pushed above Home, so on a regular or
/// expanded window they used to drop the rail and the person lost where they
/// were. This frame puts the same rail — same destinations, badges and
/// avatar as Home's — back beside them. Compact windows keep full-screen
/// details and get [child] unchanged.
///
/// Wrap the whole [Scaffold] so its app bar and body share the post-rail
/// width (split header panes line up with the body, #169).
class HomeRailFrame extends StatelessWidget {
  const HomeRailFrame({
    required this.selectedTab,
    required this.child,
    this.allowExtendedRail = true,
    super.key,
  });

  /// The Home tab this route belongs to.
  final HomeTab selectedTab;

  final Widget child;

  /// Whether this route can trade content width for a labeled rail.
  final bool allowExtendedRail;

  @override
  Widget build(BuildContext context) {
    if (context.windowClass == WindowClass.compact) return child;

    // Badged items read Home's attention cubit; a route rendered without it
    // (isolated widget tests) falls back to plain glyphs.
    final badged = GetIt.I.isRegistered<HomeAttentionCubit>();
    void openTab(int index) {
      final spec = HomeTabSpec.fromIndex(index);
      if (spec == null) return;
      unawaited(GetIt.I<AppNavigator>().openHomeTab(spec.tab));
    }

    final layout = Material(
      color: context.tt.frame,
      child: HomeRailLayout(
        selectedTabIndex: HomeTabSpec.forTab(selectedTab).index,
        onTabSelected: openTab,
        badged: badged,
        allowExtendedRail: allowExtendedRail,
        child: child,
      ),
    );
    return badged
        ? BlocProvider.value(
            value: GetIt.I<HomeAttentionCubit>(),
            child: layout,
          )
        : layout;
  }
}
