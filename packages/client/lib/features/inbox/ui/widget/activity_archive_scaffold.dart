import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/ui/navigation/home_tab.dart';

import 'activity_filter_pane.dart';

/// A list opened from Activity: Following, Dismissed or the history.
///
/// On a wide window it stands beside [ActivityFilterPane] as one more filter
/// of Activity; narrower it is a screen of its own with [title] and [leading]
/// in the bar.
class ActivityArchiveScaffold extends StatelessWidget {
  const ActivityArchiveScaffold({
    required this.section,
    required this.title,
    required this.leading,
    required this.onSection,
    required this.body,
    this.actions,
    this.paneFooter,
    super.key,
  });

  final ActivitySection section;
  final String title;
  final Widget leading;
  final ValueChanged<ActivitySection> onSection;

  /// Told whether the filters stand beside it.
  final Widget Function(BuildContext context, {required bool hasFilterPane})
  body;
  final List<Widget>? actions;
  final Widget? paneFooter;

  @override
  Widget build(BuildContext context) => HomeRailFrame(
    selectedTab: HomeTab.inbox,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final tt = context.tt;
        final hasFilterPane = TenturaFilterPaneLayout.fits(
          context,
          constraints.maxWidth,
        );
        return Scaffold(
          backgroundColor: tt.bg,
          appBar: hasFilterPane
              ? TenturaTopBar.of(
                  context,
                  title: const SizedBox.shrink(),
                  alignment: TenturaTopBarAlignment.besideFilterPane,
                  actions: actions,
                )
              : TenturaTopBar.of(
                  context,
                  leading: leading,
                  title: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  actions: actions,
                ),
          body: SafeArea(
            minimum: TenturaFilterPaneLayout.screenPadding(
              context,
              besidePane: hasFilterPane,
            ),
            child: TenturaFilterPaneLayout(
              pane: hasFilterPane
                  ? ActivityFilterPane(
                      section: section,
                      onSection: onSection,
                      footer: paneFooter,
                    )
                  : null,
              content: Builder(
                builder: (context) =>
                    body(context, hasFilterPane: hasFilterPane),
              ),
            ),
          ),
        );
      },
    ),
  );
}
