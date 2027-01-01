import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_identity_tile.dart';

import '../../../domain/entity/dashboard_result.dart';
import '../../bloc/field_dashboard_cubit.dart';
import '../dashboard_actions.dart';
import '../dashboard_participants.dart';
import '../dashboard_paged_list.dart';

/// DashboardNetwork only renders open entries. Closed results carry their own
/// author and authorized helper summaries, even when the Field is empty.
class DashboardResults extends StatelessWidget {
  const DashboardResults({
    required this.state,
    required this.actions,
    this.fullPage = false,
    super.key,
  });
  final bool fullPage;
  final FieldDashboard state;
  final DashboardActions actions;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    return DashboardPagedList<DashboardResult>(
      section: state.results,
      title: l10n.dashboardResults,
      empty: l10n.dashboardNoResults,
      fullPage: fullPage,
      previewSize: 2,
      actions: actions,
      page: DashboardPage.results,
      load: actions.cubit.moreResults,
      row: _row,
    );
  }

  Widget _row(BuildContext context, DashboardResult result) {
    final tt = context.tt;
    final l10n = L10n.of(context)!;
    final date = DateFormat.yMMMd(
      l10n.localeName,
    ).format(result.closedAt.toLocal());
    final roster = result.helpers;
    final people = roster.items;
    final expanded = fullPage && people.length > 3;
    return TenturaListRow(
      key: ValueKey(result.beaconId),
      inset: TenturaListRowInset.card,
      verticalPadding: tt.rowGap,
      leading: BeaconIdentityTile(
        beacon: Beacon.empty.copyWith(
          id: result.beaconId,
          title: result.title,
          author: result.author,
        ),
        size: tt.avatarSize,
      ),
      title: Text(result.title, style: TenturaText.titleSmall(tt.text)),
      subtitle: Text(
        '${result.author.displayName} · $date',
        style: TenturaText.meta(tt.textMuted),
      ),
      supporting: people.isEmpty
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TenturaAvatarStack(profiles: people.take(3).toList()),
                Text(
                  expanded || result.total > 3
                      ? (fullPage ? people : people.take(3))
                            .map((p) => p.displayName)
                            .join(', ')
                      : DashboardParticipants.format(
                          l10n,
                          people.first.displayName,
                          result.total,
                          second: people.elementAtOrNull(1)?.displayName,
                          third: people.elementAtOrNull(2)?.displayName,
                        ),
                  style: TenturaText.meta(tt.textMuted),
                ),
                if (fullPage && roster.loading)
                  const TenturaCircularProgress()
                else if (fullPage && roster.continuation != null)
                  TextButton(
                    onPressed: () => actions.cubit.moreHelpers(result),
                    child: Text(
                      roster.failed
                          ? l10n.dashboardRetry
                          : l10n.dashboardMoreHelpers,
                    ),
                  ),
              ],
            ),
      onTap: () => actions.openResult(result.beaconId),
    );
  }
}
