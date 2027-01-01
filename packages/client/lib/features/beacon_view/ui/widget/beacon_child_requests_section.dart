import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura_root/domain/entity/beacon_hierarchy_child_group.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/beacon_hierarchy_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/beacon_hierarchy_state.dart';
import 'package:tentura/features/beacon_threads/ui/widget/beacon_child_request_card.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_state.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_hud_action_button.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/accordion_expansion.dart';

class BeaconChildRequestsSection extends StatelessWidget {
  const BeaconChildRequestsSection({
    required this.beaconState,
    super.key,
  });

  final BeaconViewState beaconState;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final theme = Theme.of(context);

    return BlocBuilder<BeaconHierarchyCubit, BeaconHierarchyState>(
      buildWhen: (p, c) =>
          p.capabilities != c.capabilities ||
          p.active != c.active ||
          p.finished != c.finished ||
          p.deleted != c.deleted ||
          p.status != c.status ||
          p.capabilitiesError != c.capabilitiesError,
      builder: (context, hierarchyState) {
        if (hierarchyState.capabilitiesError != null &&
            !hierarchyState.hasCapabilities) {
          return _groupErrorNotice(
            l10n,
            onRetry: () => context.read<BeaconHierarchyCubit>().load(),
          );
        }

        if (!hierarchyState.canListChildren) {
          return const SizedBox.shrink();
        }

        final capabilities = hierarchyState.capabilities!;
        final showCreate = capabilities.canCreateChild;
        // A refresh of Active may keep displaying the last empty result.
        // Initial reads are gated by the Request screen; failed groups must
        // still reach their own retry notices rather than appearing empty.
        final allEmpty = [
          hierarchyState.active,
          hierarchyState.finished,
          hierarchyState.deleted,
        ].every((slice) => slice.items.isEmpty && slice.error == null);
        final showEmptyRow =
            allEmpty &&
            !hierarchyState.finished.loading &&
            !hierarchyState.deleted.loading;
        Future<void> onCreateChild() => GetIt.I<AppNavigator>().createBeacon(
          parentBeaconId: beaconState.beacon.id,
        );
        if (showEmptyRow) {
          if (!showCreate) return const SizedBox.shrink();
          return Padding(
            padding: EdgeInsets.only(top: tt.sectionGap),
            child: TenturaListRow(
              inset: TenturaListRowInset.none,
              title: Text(
                '${l10n.beaconChildRequestsTitle} · ${l10n.requestChildRequestsNone}',
                style: theme.textTheme.titleSmall,
              ),
              trailing: TenturaTextAction(
                key: TestIds.key(TestIds.childRequestCreate),
                label: l10n.requestChildRequestsCreate,
                semanticsLabel: l10n.beaconCreateChildRequest,
                icon: const Icon(Icons.add),
                onPressed: onCreateChild,
              ),
            ),
          );
        }

        final wide = context.windowClass != WindowClass.compact;
        final title = Text(
          l10n.beaconChildRequestsTitle,
          style: theme.textTheme.titleSmall,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(height: tt.sectionGap),
            if (showCreate && wide)
              // Title and button at their own widths; when both don't fit, the
              // button moves under the title instead of being cut off (#465).
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: tt.iconTextGap,
                runSpacing: tt.rowGap,
                children: [
                  title,
                  BeaconHudActionButton(
                    key: TestIds.key(TestIds.childRequestCreate),
                    icon: Icons.add,
                    label: l10n.beaconCreateChildRequest,
                    onPressed: onCreateChild,
                  ),
                ],
              )
            else
              Row(
                children: [
                  Expanded(child: title),
                  if (showCreate)
                    BeaconHudIconActionButton(
                      key: TestIds.key(TestIds.childRequestCreate),
                      icon: Icons.add,
                      tooltip: l10n.beaconCreateChildRequest,
                      onPressed: onCreateChild,
                    ),
                ],
              ),
            _ChildGroupSection(
              key: TestIds.key(TestIds.childRequestsActive),
              title: l10n.beaconChildRequestsActiveTitle,
              group: BeaconHierarchyChildGroup.active,
              slice: hierarchyState.active,
              currentUserId: beaconState.myProfile.id,
            ),
            _ChildGroupSection(
              key: TestIds.key(TestIds.childRequestsFinished),
              title: l10n.beaconChildRequestsFinishedTitle,
              group: BeaconHierarchyChildGroup.finished,
              slice: hierarchyState.finished,
              currentUserId: beaconState.myProfile.id,
            ),
            _DeletedChildGroupSection(
              slice: hierarchyState.deleted,
              currentUserId: beaconState.myProfile.id,
            ),
          ],
        );
      },
    );
  }
}

class _ChildGroupSection extends StatelessWidget {
  const _ChildGroupSection({
    required this.title,
    required this.group,
    required this.slice,
    required this.currentUserId,
    super.key,
  });

  final String title;
  final BeaconHierarchyChildGroup group;
  final BeaconHierarchyGroupSlice slice;
  final String currentUserId;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    if (slice.loading && slice.items.isEmpty) {
      return SizedBox(height: tt.rowGap * 3);
    }
    if (slice.error != null && slice.items.isEmpty) {
      return Padding(
        padding: EdgeInsets.only(top: tt.rowGap),
        child: _groupErrorNotice(
          l10n,
          onRetry: () =>
              context.read<BeaconHierarchyCubit>().refreshGroup(group),
        ),
      );
    }
    if (slice.items.isEmpty) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: EdgeInsets.only(top: tt.rowGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.labelLarge),
          for (final summary in slice.items)
            Padding(
              padding: EdgeInsets.only(top: tt.cardGap),
              child: BeaconChildRequestCard(
                key: TestIds.key(TestIds.childRequestCard(summary.beaconId)),
                summary: summary,
                currentUserId: currentUserId,
              ),
            ),
          if (slice.error != null)
            Padding(
              padding: EdgeInsets.only(top: tt.cardGap),
              child: _groupErrorNotice(
                l10n,
                onRetry: () =>
                    context.read<BeaconHierarchyCubit>().refreshGroup(group),
              ),
            )
          else if (slice.hasMore)
            Padding(
              padding: EdgeInsets.only(top: tt.cardGap),
              child: Align(
                alignment: Alignment.centerLeft,
                child: TenturaTextAction(
                  label: l10n.beaconChildRequestsLoadMore,
                  onPressed: () =>
                      context.read<BeaconHierarchyCubit>().loadMore(group),
                ),
              ),
            )
          else if (slice.loadingMore)
            Padding(
              padding: EdgeInsets.only(top: tt.cardGap),
              child: const Center(
                child: TenturaCircularProgress(adaptive: true),
              ),
            ),
        ],
      ),
    );
  }
}

class _DeletedChildGroupSection extends StatelessWidget {
  const _DeletedChildGroupSection({
    required this.slice,
    required this.currentUserId,
  });

  final BeaconHierarchyGroupSlice slice;
  final String currentUserId;

  @override
  Widget build(BuildContext context) {
    if (slice.items.isEmpty) {
      return const SizedBox.shrink();
    }

    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final cubit = context.read<BeaconHierarchyCubit>();

    return Padding(
      padding: EdgeInsets.only(top: tt.rowGap),
      child: AccordionExpansionGroup(
        requestedExpandedId: slice.expanded ? 'child_requests_deleted' : null,
        child: AccordionExpansionTile(
          id: 'child_requests_deleted',
          onExpansionChanged: cubit.setDeletedExpanded,
          title: Text(
            l10n.beaconChildRequestsDeletedTitle,
            style: Theme.of(context).textTheme.labelLarge,
          ),
          leading: const Icon(Icons.delete_outline),
          children: [
            for (final summary in slice.items)
              Padding(
                padding: EdgeInsets.only(bottom: tt.cardGap),
                child: BeaconChildRequestCard(
                  key: TestIds.key(
                    TestIds.childRequestCard(summary.beaconId),
                  ),
                  summary: summary,
                  currentUserId: currentUserId,
                ),
              ),
            if (slice.error != null)
              _groupErrorNotice(
                l10n,
                onRetry: () => cubit.refreshGroup(
                  BeaconHierarchyChildGroup.deleted,
                ),
              )
            else if (slice.hasMore)
              Align(
                alignment: Alignment.centerLeft,
                child: TenturaTextAction(
                  label: l10n.beaconChildRequestsLoadMore,
                  onPressed: () => cubit.loadMore(
                    BeaconHierarchyChildGroup.deleted,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

TenturaNotice _groupErrorNotice(L10n l10n, {required VoidCallback onRetry}) =>
    TenturaNotice(
      tone: TenturaTone.danger,
      message: l10n.beaconViewLoadErrorBody,
      actionLabel: l10n.myWorkRetry,
      onAction: onRetry,
    );
