import 'package:flutter/material.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import '../../bloc/field_dashboard_cubit.dart';
import '../dashboard_actions.dart';

/// Calendar slot: composes TenturaSectionHeader with Field navigation.
/// Inline: shrink-wrap vertically. Full page: own the Scaffold and back action.
class DashboardCalendar extends StatelessWidget {
  const DashboardCalendar({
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
      title: l10n.dashboardCalendar,
      month: l10n.dashboardMonth,
      today: l10n.dashboardToday,
      noDay: l10n.dashboardNoDay,
      nextWeek: l10n.dashboardNextWeek,
      previousWeek: l10n.dashboardPreviousWeek,
      nextMonth: l10n.dashboardNextMonth,
      previousMonth: l10n.dashboardPreviousMonth,
      starts: l10n.dashboardStarts,
      newOnDay: l10n.dashboardNewOnDay,
    );
    final title = copy.title;
    if (fullPage) {
      return Scaffold(appBar: TenturaTopBar.of(context, title: Text(title)));
    }
    return TenturaSectionHeader(
      label: title,
      trailing: TextButton(
        onPressed: () => actions.show(DashboardPage.month),
        child: Text(copy.month),
      ),
    );
  }
}
