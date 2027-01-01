import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/material.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import '../bloc/field_dashboard_cubit.dart';
import 'calendar/dashboard_calendar.dart';
import 'dashboard_actions.dart';
import 'friends/dashboard_friends.dart';
import 'network/dashboard_network.dart';
import 'news/dashboard_news.dart';
import 'results/dashboard_results.dart';

/// Field's single scroll owner. TenturaSectionHeader covers one section, not
/// A2's asymmetric two-column grouping of those sections.
class FieldOverview extends StatelessWidget {
  const FieldOverview({super.key});
  @override
  Widget build(BuildContext context) {
    final cubit = context.read<FieldDashboardCubit>();
    final actions = DashboardActions(cubit);
    final tt = context.tt;
    final wide = MediaQuery.sizeOf(context).width >= 960;
    return BlocBuilder<FieldDashboardCubit, FieldDashboard>(
      builder: (context, state) {
        if (!state.ready) return const Center(child: TenturaCircularProgress());
        final friends = state.friends.visible
            ? DashboardFriends(state: state, actions: actions)
            : null;
        final results = state.results.visible
            ? DashboardResults(state: state, actions: actions)
            : null;
        if (state.all.isEmpty &&
            state.news.isEmpty &&
            results == null &&
            friends == null) {
          return TenturaEmptyState(
            icon: Icons.grid_view_outlined,
            title: L10n.of(context)!.dashboardEmpty,
          );
        }
        final left = Column(
          spacing: tt.cardGap,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (state.news.isNotEmpty)
              DashboardNews(state: state, actions: actions),
            DashboardNetwork(state: state, actions: actions),
            if (wide && results != null) results,
          ],
        );
        final calendar = DashboardCalendar(state: state, actions: actions);
        return SingleChildScrollView(
          key: PageStorageKey('field.overview.${cubit.viewerId}'),
          primary: false,
          padding: EdgeInsets.symmetric(
            horizontal: tt.screenHPadding,
            vertical: tt.tightGap,
          ),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: wide
                    ? TenturaSpacing.composerContentMaxWidth
                    : TenturaSpacing.readingMaxWidth,
              ),
              child: wide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: left),
                        SizedBox(width: tt.sectionGap),
                        Expanded(
                          child: Column(
                            spacing: tt.cardGap,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [calendar, ?friends],
                          ),
                        ),
                      ],
                    )
                  : Column(
                      spacing: tt.cardGap,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        left,
                        calendar,
                        ?friends,
                        ?results,
                      ],
                    ),
            ),
          ),
        );
      },
    );
  }
}
