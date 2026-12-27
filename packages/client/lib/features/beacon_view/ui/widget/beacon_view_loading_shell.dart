import 'package:flutter/material.dart';

import 'package:tentura/ui/navigation/home_tab.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/ui/widget/auto_leading_with_fallback.dart';

/// Home rail tab for a Request opened from [entry] query (`?entry=`).
HomeTab homeTabForBeaconViewEntry(String? entry) => switch (entry?.trim()) {
  kBeaconEntryInbox => HomeTab.inbox,
  kBeaconEntryRoomNotification => HomeTab.updates,
  _ => HomeTab.work,
};

/// Back-only top bar shared by the kind gate and the Request first-load shell
/// (#545 PR A). The arrow stands where the loaded page keeps it: on wide
/// windows at the start of the two panes, unless [singleColumn].
PreferredSizeWidget beaconViewLoadingShellAppBar(
  BuildContext context, {
  required VoidCallback onBack,
  bool singleColumn = false,
}) => TenturaTopBar.of(
  context,
  contentMaxWidth: !singleColumn && context.windowClass == WindowClass.expanded
      ? context.tt.chatPanesMaxWidth
      : null,
  title: const SizedBox.shrink(),
  leading: AutoLeadingWithFallback(
    fallbackPath: kPathMyWork,
    onFallback: onBack,
  ),
);

/// Full-frame shell while the kind gate or Request body gate has not revealed.
class BeaconViewLoadingShellFrame extends StatelessWidget {
  const BeaconViewLoadingShellFrame({
    required this.entry,
    required this.onBack,
    this.body = const SizedBox.shrink(),
    super.key,
  });

  final String? entry;
  final VoidCallback onBack;
  final Widget body;

  @override
  Widget build(BuildContext context) {
    return HomeRailFrame(
      selectedTab: homeTabForBeaconViewEntry(entry),
      child: Scaffold(
        appBar: beaconViewLoadingShellAppBar(
          context,
          onBack: onBack,
        ),
        body: SafeArea(child: body),
      ),
    );
  }
}
