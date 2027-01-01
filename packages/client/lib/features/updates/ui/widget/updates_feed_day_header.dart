import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'updates_day_groups.dart';

/// Localized calendar-day heading shared by Updates and Activity.
///
/// [TenturaSectionHeader] owns layout and semantics. This adapter supplies the
/// day label shared by the two receipt feeds.
class UpdatesFeedDayHeader extends StatelessWidget {
  const UpdatesFeedDayHeader({required this.day, this.inset = true, super.key});

  final DateTime day;
  final bool inset;

  @override
  Widget build(BuildContext context) => TenturaSectionHeader(
    spacing: SectionSpacing.separated,
    label: updatesDayHeaderLabel(
      day: day,
      now: DateTime.now(),
      l10n: L10n.of(context)!,
      locale: Localizations.localeOf(context),
    ),
    inset: inset,
  );
}
