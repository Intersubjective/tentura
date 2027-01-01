import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import '../bloc/field_dashboard_cubit.dart';
import '../dashboard/calendar/dashboard_calendar.dart';
import '../dashboard/dashboard_actions.dart';
import '../dashboard/friends/dashboard_friends.dart';
import '../dashboard/network/dashboard_network.dart';
import '../dashboard/news/dashboard_news.dart';
import '../dashboard/field_overview.dart';
import '../dashboard/results/dashboard_results.dart';

/// Route adapter: the inline FieldOverview cannot own a pushed page.
@RoutePage()
class FieldDashboardScreen extends StatelessWidget {
  const FieldDashboardScreen({
    @PathParam('section') required this.section,
    super.key,
  });
  final String section;
  @override
  Widget build(BuildContext context) {
    final actions = DashboardActions(context.read<FieldDashboardCubit>());
    return BlocBuilder<FieldDashboardCubit, FieldDashboard>(
      builder: (context, state) {
        if (!state.ready) return const Center(child: TenturaCircularProgress());
        return switch (DashboardPage.values.asNameMap()[section]) {
          DashboardPage.news => DashboardNews(
            state: state,
            actions: actions,
            fullPage: true,
          ),
          DashboardPage.network => DashboardNetwork(
            state: state,
            actions: actions,
            fullPage: true,
          ),
          DashboardPage.friends ||
          DashboardPage.friendRequests => DashboardFriends(
            state: state,
            actions: actions,
            fullPage: true,
            individual: section == DashboardPage.friendRequests.name,
          ),
          DashboardPage.results => DashboardResults(
            state: state,
            actions: actions,
            fullPage: true,
          ),
          DashboardPage.month => DashboardCalendar(
            state: state,
            actions: actions,
            fullPage: true,
          ),
          null => const Scaffold(body: SafeArea(child: FieldOverview())),
        };
      },
    );
  }
}
