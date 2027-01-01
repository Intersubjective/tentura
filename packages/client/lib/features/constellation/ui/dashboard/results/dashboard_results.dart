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

/// DashboardNetwork only renders open entries. Closed results carry their own
/// author and authorized helper summaries, even when the Field is empty.
class DashboardResults extends StatelessWidget {
  const DashboardResults({
    required this.state,
    required this.actions,
    super.key,
  });
  final FieldDashboard state;
  final DashboardActions actions;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final page = state.results;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TenturaSectionHeader(label: l10n.dashboardResults),
        TenturaTechCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              for (final (index, result) in page.items.take(2).indexed) ...[
                if (index > 0) const TenturaHairlineDivider(),
                _row(context, result),
              ],
              if (page.loading) const TenturaCircularProgress(),
              if (page.failed)
                TextButton(
                  onPressed: actions.cubit.refreshResults,
                  child: Text(l10n.dashboardRetry),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _row(BuildContext context, DashboardResult result) {
    final tt = context.tt;
    final l10n = L10n.of(context)!;
    final date = DateFormat.yMMMd(
      l10n.localeName,
    ).format(result.closedAt.toLocal());
    final people = result.helpers.items;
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
                TenturaAvatarStack(profiles: people),
                Text(
                  DashboardParticipants.format(
                    l10n,
                    people.first.displayName,
                    result.total,
                    second: people.elementAtOrNull(1)?.displayName,
                    third: people.elementAtOrNull(2)?.displayName,
                  ),
                  style: TenturaText.meta(tt.textMuted),
                ),
              ],
            ),
      onTap: () => actions.openResult(result.beaconId),
    );
  }
}
