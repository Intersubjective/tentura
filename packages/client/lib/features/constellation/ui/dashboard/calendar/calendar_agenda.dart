import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/domain/constellation_request_identity.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_identity_tile.dart';

import '../../bloc/field_dashboard_cubit.dart';
import '../dashboard_participants.dart';

/// The selected day's rows, shared by the week card and the month page.
/// TenturaListRow supplies the interaction; the Request tile supplies its cover.
class CalendarAgenda extends StatelessWidget {
  const CalendarAgenda({
    required this.entries,
    required this.onOpen,
    super.key,
  });

  final List<DashboardEntry> entries;
  final ValueChanged<DashboardEntry> onOpen;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final l10n = L10n.of(context)!;
    if (entries.isEmpty) {
      return Padding(
        padding: tt.cardPadding,
        child: Text(l10n.dashboardNoDay, style: TenturaText.meta(tt.textMuted)),
      );
    }
    final clock = DateFormat.jm(l10n.localeName);
    final meta = TenturaText.meta(tt.textMuted);
    final badge = TenturaToneChip(
      label: l10n.dashboardNew,
      tone: TenturaTone.info,
    );
    final stackBadge = MediaQuery.textScalerOf(context).scale(1) > 1.3;

    Widget row(DashboardEntry entry) {
      final request = entry.request;
      final start = entry.start!;
      final end = request.endAt?.toLocal();
      final time =
          end != null && end.isAfter(start) && DateUtils.isSameDay(start, end)
          ? '${clock.format(start)}–${clock.format(end)}'
          : clock.format(start);
      final address = request.addressLabel?.trim() ?? '';
      final detail =
          entry.participants(l10n) ?? entry.author?.displayName?.trim() ?? '';
      return TenturaListRow(
        key: ValueKey(entry.id),
        inset: TenturaListRowInset.card,
        verticalPadding: tt.rowGap,
        onTap: () => onOpen(entry),
        leading: BeaconIdentityTile(
          beacon: constellationRequestAsIdentityBeacon(request),
          size: tt.avatarSize,
          semanticsIncludeTitle: false,
        ),
        title: Text(request.title, style: TenturaText.titleSmall(tt.text)),
        subtitle: Text(
          [time, if (address.isNotEmpty) address].join(' · '),
          style: meta,
        ),
        supporting: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (detail.isNotEmpty) Text(detail, style: meta),
            if (entry.isNew && stackBadge) badge,
          ],
        ),
        trailing: entry.isNew && !stackBadge ? badge : null,
      );
    }

    return Column(
      children: [
        for (final entry in entries) ...[
          if (entry != entries.first) const TenturaHairlineDivider(),
          row(entry),
        ],
      ],
    );
  }
}
