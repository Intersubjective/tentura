import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/date_format.dart';

/// Telegram-style centered date pill between messages when the local day changes.
class RoomDateSeparator extends StatelessWidget {
  const RoomDateSeparator({required this.date, super.key});

  final DateTime date;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final locale = l10n.localeName;
    final local = date.toLocal();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final d0 = DateTime(local.year, local.month, local.day);
    final yesterday = today.subtract(const Duration(days: 1));

    final String label;
    if (d0 == today) {
      label = l10n.beaconRoomDateToday;
    } else if (d0 == yesterday) {
      label = l10n.beaconRoomDateYesterday;
    } else if (local.year == now.year) {
      label = formatWeekdayDate(local, locale: locale);
    } else {
      label = formatDateWithYear(local, locale: locale);
    }

    return Padding(
      padding: EdgeInsets.symmetric(vertical: tt.rowGap),
      child: Center(
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: tt.inset,
            shape: const StadiumBorder(),
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: tt.sectionGap,
              vertical: tt.iconTextGap,
            ),
            // Keep the date out of the reply row's interactive semantics.
            child: Semantics(
              container: true,
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TenturaText.labelMedium(tt.textMuted),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
