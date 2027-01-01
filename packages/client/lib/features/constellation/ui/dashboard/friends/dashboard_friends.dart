import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../../domain/entity/dashboard_friend.dart';
import '../../bloc/field_dashboard_cubit.dart';
import '../dashboard_actions.dart';
import '../dashboard_paged_list.dart';

/// DashboardNetwork has no person grouping. Keep the same paged list as
/// Results, with an explicit action for the person's other Requests.
class DashboardFriends extends StatelessWidget {
  const DashboardFriends({
    required this.state,
    required this.actions,
    this.fullPage = false,
    this.individual = false,
    super.key,
  });
  final FieldDashboard state;
  final DashboardActions actions;
  final bool fullPage;
  final bool individual;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    if (individual) {
      return DashboardPagedList<DashboardFriendRequest>(
        section: state.friendRequests,
        title: state.selectedFriend?.displayName ?? l10n.dashboardFriends,
        empty: l10n.dashboardNoFriends,
        fullPage: true,
        previewSize: 0,
        actions: actions,
        page: DashboardPage.friendRequests,
        load: actions.cubit.moreFriendRequests,
        row: _row,
      );
    }
    return DashboardPagedList<DashboardFriend>(
      section: state.friends,
      title: l10n.dashboardFriends,
      empty: l10n.dashboardNoFriends,
      fullPage: fullPage,
      previewSize: 3,
      actions: actions,
      page: DashboardPage.friends,
      load: actions.cubit.moreFriends,
      row: (context, friend) => _row(context, friend.representative, friend),
    );
  }

  Widget _row(
    BuildContext context,
    DashboardFriendRequest request, [
    DashboardFriend? friend,
  ]) {
    final tt = context.tt;
    final profile = friend?.person ?? request.author;
    return TenturaListRow(
      key: ValueKey(friend?.person.id ?? request.beaconId),
      inset: TenturaListRowInset.card,
      verticalPadding: tt.rowGap,
      leading: TenturaAvatar(
        sizeBucket: TenturaAvatarSize.compact,
        profile: profile,
      ),
      title: Text(
        friend?.person.displayName ?? request.title,
        style: TenturaText.titleSmall(tt.text),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (friend != null)
            Text(request.title, style: TenturaText.body(tt.text)),
          Text(
            request.author.displayName,
            style: TenturaText.meta(tt.textMuted),
          ),
        ],
      ),
      supporting: friend != null && friend.additionalCount > 0
          ? TextButton(
              onPressed: () {
                unawaited(actions.cubit.selectFriend(friend.person));
                actions.show(DashboardPage.friendRequests);
              },
              child: Text(
                L10n.of(context)!.dashboardFriendMore(friend.additionalCount),
              ),
            )
          : null,
      onTap: () => actions.openFriendRequest(request.beaconId),
    );
  }
}
