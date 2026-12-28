import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/features/inbox/ui/screen/inbox_screen.dart';
import 'package:tentura/features/inbox/ui/widget/activity_archive_scaffold.dart';
import 'package:tentura/features/inbox/ui/widget/activity_filter_pane.dart';

import '../bloc/updates_feed_cubit.dart';
import '../widget/updates_feed_pane.dart';
import 'package:tentura/ui/widget/auto_leading_with_fallback.dart';
import 'package:tentura/consts.dart';

@RoutePage()
/// Full notification history (all surfaces, unscoped).
class UpdatesScreen extends StatefulWidget {
  const UpdatesScreen({super.key});

  @override
  State<UpdatesScreen> createState() => _UpdatesScreenState();
}

class _UpdatesScreenState extends State<UpdatesScreen> {
  final _searchOpen = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _searchOpen.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final compact = context.windowClass == WindowClass.compact;

    return BlocProvider(
      create: (_) => UpdatesFeedCubit(
        destinationId: AttentionFeedDestinationId.history,
      ),
      child: Builder(
        builder: (context) {
          final hasUnread = context.select<UpdatesFeedCubit, bool>(
            (cubit) => cubit.state.canReadAll,
          );
          return ActivityArchiveScaffold(
            section: ActivitySection.history,
            title: l10n.notificationHistoryScreenTitle,
            leading: const AutoLeadingWithFallback(
              fallbackPath: kPathInbox,
            ),
            onSection: (section) =>
                unawaited(switchActivitySection(context, section)),
            paneFooter: const UpdatesViewFilter(),
            // "Read all" and search live in the bar, not on a row of
            // their own under it (UI review #201).
            actions: [
              // #258: text at every width, never an icon-only ✓✓.
              TenturaTextAction(
                label: l10n.updatesMarkAllSeen,
                onPressed: hasUnread
                    ? () => unawaited(markAllUpdatesSeen(context))
                    : null,
              ),
              if (compact)
                ValueListenableBuilder<bool>(
                  valueListenable: _searchOpen,
                  builder: (context, open, _) => IconButton(
                    tooltip: l10n.updatesSearchHint,
                    isSelected: open,
                    onPressed: () => _searchOpen.value = !open,
                    icon: const Icon(Icons.search),
                  ),
                ),
            ],
            body: (context, {required hasFilterPane}) => UpdatesFeedPane(
              searchOpen: _searchOpen,
              showViewControl: !hasFilterPane,
            ),
          );
        },
      ),
    );
  }
}
