import 'package:flutter/material.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import '../../bloc/field_dashboard_cubit.dart';
import '../dashboard_actions.dart';

/// News slot: composes TenturaSectionHeader with Field navigation.
/// Inline: shrink-wrap vertically. Full page: own the Scaffold and back action.
class DashboardNews extends StatelessWidget {
  const DashboardNews({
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
      title: l10n.dashboardNews,
      newRequest: l10n.dashboardNewRequest,
      all: l10n.dashboardAll,
      markRead: l10n.dashboardMarkRead,
      markAll: l10n.dashboardMarkAll,
      read: l10n.dashboardRead,
      undo: l10n.dashboardUndo,
      readError: l10n.dashboardReadError,
      retry: l10n.dashboardRetry,
      noNews: l10n.dashboardNoNews,
      back: l10n.dashboardBack,
    );
    final title = copy.title;
    if (fullPage) {
      return Scaffold(appBar: TenturaTopBar.of(context, title: Text(title)));
    }
    return TenturaSectionHeader(
      label: title,
      trailing: TextButton(
        onPressed: () => actions.show(DashboardPage.news),
        child: Text(copy.all),
      ),
    );
  }
}
