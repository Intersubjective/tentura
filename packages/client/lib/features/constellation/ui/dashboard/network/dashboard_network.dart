import 'package:flutter/material.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import '../../bloc/field_dashboard_cubit.dart';
import '../dashboard_actions.dart';

/// Network slot: composes TenturaSectionHeader with Field navigation.
/// Inline: shrink-wrap vertically. Full page: own the Scaffold and back action.
class DashboardNetwork extends StatelessWidget {
  const DashboardNetwork({
    required this.state,
    required this.actions,
    this.fullPage = false,
    super.key,
  });
  final FieldDashboard state;
  final DashboardActions actions;
  final bool fullPage;
  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final copy = (
      title: l10n.dashboardNetwork,
      open: l10n.dashboardOpen,
      week: l10n.dashboardWeek,
      weekend: l10n.dashboardWeekend,
      newBadge: l10n.dashboardNew,
      noMatches: l10n.dashboardNoMatches,
      nextCard: l10n.dashboardNextCard,
      previousCard: l10n.dashboardPreviousCard,
      allCount: l10n.dashboardAllCount,
      newCount: l10n.dashboardNewCount,
    );
    final title = copy.title;
    if (fullPage) {
      return Scaffold(appBar: TenturaTopBar.of(context, title: Text(title)));
    }
    return TenturaSectionHeader(
      label: title,
      trailing: TextButton(
        onPressed: () => actions.show(DashboardPage.network),
        child: Text(copy.allCount(state.count(state.all.length))),
      ),
    );
  }
}
