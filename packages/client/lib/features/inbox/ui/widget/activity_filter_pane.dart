import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../bloc/inbox_cubit.dart';

/// What Activity can show. A phone opens all but [current] from the menu.
enum ActivitySection { current, watching, rejected, history }

/// «2 for you · 12 updates»; null while there is nothing of either.
String? activitySummary(
  L10n l10n, {
  required int? forYou,
  required int updates,
}) {
  final parts = [
    if (forYou != null) l10n.activitySubtitleForYou(forYou),
    if (updates > 0) l10n.activitySubtitleUpdates(updates),
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

/// The filters of Activity beside its lists on a wide window, the same on
/// each of them.
class ActivityFilterPane extends StatelessWidget {
  const ActivityFilterPane({
    required this.section,
    required this.onSection,
    this.summary,
    this.footer,
    super.key,
  });

  static const paneKey = Key('activity-filter-pane');

  final ActivitySection section;
  final ValueChanged<ActivitySection> onSection;

  /// What [ActivitySection.current] holds. The other lists have no summary;
  /// its place stays, so that the filters do not move.
  final String? summary;

  /// What only this [section] offers, under the filters.
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    // The history has no inbox behind it, and no count to show.
    final watching = context.select<InboxCubit?, int>(
      (cubit) => cubit?.state.watching.length ?? 0,
    );
    return TenturaFilterPane<ActivitySection>(
      key: paneKey,
      title: l10n.inbox,
      subtitle: summary,
      otherSubtitles: [activitySummary(l10n, forYou: 99, updates: 99)!],
      groups: [
        (
          label: null,
          items: [
            for (final value in ActivitySection.values)
              (
                value: value,
                label: switch (value) {
                  ActivitySection.current => l10n.activityFilterCurrent,
                  ActivitySection.watching => l10n.inboxWatching,
                  ActivitySection.rejected => l10n.inboxRejectedTitle,
                  ActivitySection.history =>
                    l10n.notificationHistoryScreenTitle,
                },
                count: value == ActivitySection.watching ? watching : 0,
              ),
          ],
        ),
      ],
      selected: section,
      onSelected: (value) {
        if (value != section) onSection(value);
      },
      footer: footer,
    );
  }
}
