import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/util/availability_presets.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/model/person_action_policy.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/availability_line.dart';
import 'package:tentura/ui/widget/trust_toggle_line.dart';

import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_request_label.dart';
import 'package:tentura/features/friends/ui/dialog/friend_remove_dialog.dart';
import 'package:tentura/features/people_tags/ui/widget/add_to_tag_sheet.dart';
import 'package:tentura/features/people_tags/ui/widget/person_tags_block.dart';
import 'package:tentura/features/phantoms/domain/entity/person_note.dart';
import 'package:tentura/features/phantoms/ui/widget/person_notes_block.dart';
import 'package:tentura/features/phantoms/ui/widget/private_avatar_actions.dart';
import 'package:tentura/features/phantoms/ui/widget/private_person_avatar.dart';

import '../../domain/entity/node_details.dart';
import '../bloc/graph_person_context_cubit.dart';

/// Trust-graph overlay for the selected person's visibility and actions.
class GraphPersonContextPanel extends StatelessWidget {
  const GraphPersonContextPanel({
    required this.profile,
    required this.focusedNode,
    this.isBlocked = false,
    this.onUnblock,
    this.hiddenNeighborCount = 0,
    this.isLoading = false,
    this.canPageMore = false,
    this.onExpand,
    this.discoverableRequests = const [],
    this.requestsExpanded = false,
    this.onToggleRequestsExpanded,
    this.onDiscoverableRequestTap,
    this.personFieldItemsSection,
    this.footer,
    this.subtitle,
    this.onBeforeOpenProfile,
    this.peopleTagsEnabled = kPeopleTagsEnabled,
    this.privateAvatarObjectKey,
    this.onPhotoChanged,
    super.key,
  });

  final Profile profile;
  final bool isBlocked;
  final VoidCallback? onUnblock;
  final UserNode focusedNode;
  final int hiddenNeighborCount;
  final bool isLoading;
  final bool canPageMore;
  final VoidCallback? onExpand;
  final List<ConstellationRequest> discoverableRequests;
  final bool requestsExpanded;
  final VoidCallback? onToggleRequestsExpanded;
  final ValueChanged<ConstellationRequest>? onDiscoverableRequestTap;

  /// Server-backed Field items (Active / Closed / Hidden); replaces
  /// [discoverableRequests] on the Constellation field.
  final Widget? personFieldItemsSection;

  /// Extra action drawn on the same card surface, below the scrollable body.
  final Widget? footer;

  /// A line under the name, e.g. the field's chain of trust (#641).
  final Widget? subtitle;

  /// Runs before navigating to the person's profile (Field Arranging #1062).
  final VoidCallback? onBeforeOpenProfile;

  /// Shows the viewer's private tags on the person; off with the feature gate.
  final bool peopleTagsEnabled;

  final String? privateAvatarObjectKey;
  final Future<void> Function()? onPhotoChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final tt = context.tt;
    final scheme = theme.colorScheme;
    final contextCubit = context.read<GraphPersonContextCubit>();
    final contextState = context.watch<GraphPersonContextCubit>().state;
    // The cubit swaps in the server profile once loaded; the one passed in
    // may lack the visibility flags (Constellation builds it from edges).
    final profile = switch (contextState.selectedProfile) {
      final loaded? when loaded.id == this.profile.id => loaded,
      _ => this.profile,
    };
    final todayUtc = availabilityTodayUtc();
    final policy =
        contextState.hasLoadedAuthoritativeProfile &&
            contextState.selectedProfile?.id == profile.id
        ? PersonActionPolicy.from(
            profile,
            isSelf: false,
            isBlocked: isBlocked,
            todayUtc: todayUtc,
          )
        : null;
    final canShowMore = !isLoading && canPageMore && hiddenNeighborCount > 0;
    final objectKey = privateAvatarObjectKey;

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TenturaAvatar(
              profile: profile,
              withContactBadge: true,
              imageBuilder: objectKey == null
                  ? null
                  : (size, fallback) => PrivatePersonAvatar(
                      objectKey: objectKey,
                      size: size,
                      fallback: fallback,
                    ),
            ),
            SizedBox(width: tt.avatarTextGap),
            Expanded(
              child: Text(
                profile.displayLabel(l10n.unknownPerson),
                style: theme.textTheme.titleMedium,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (onPhotoChanged case final onChanged?)
              PrivateAvatarActions(
                key: ValueKey(profile.id),
                subject: UserNoteSubject(profile.id),
                hasPhoto: privateAvatarObjectKey != null,
                onChanged: onChanged,
              ),
            FocusTraversalOrder(
              order: const NumericFocusOrder(5),
              child: IconButton(
                key: TestIds.key(TestIds.graphPersonContextClose),
                tooltip: l10n.buttonClose,
                onPressed: contextCubit.dismiss,
                icon: const Icon(Icons.close),
              ),
            ),
          ],
        ),
        ?subtitle,
        SizedBox(height: tt.rowGap),
        _OtherProfileAvailabilityLine(
          profile: profile,
          todayUtc: todayUtc,
        ),
        // Between the primary action (1) and request options (2) in tab
        // order, matching the old trust button's place.
        if (!isBlocked)
          FocusTraversalOrder(
            order: const NumericFocusOrder(1.5),
            child: TrustToggleLine(
              trusts: profile.viewerExplicitlyTrustsSubject,
              switchKey: TestIds.key(TestIds.graphPersonContextTrust),
              onChanged: (on) => on
                  ? unawaited(contextCubit.trustSelected())
                  : unawaited(
                      FriendRemoveDialog.show(
                        context,
                        profile: profile,
                        onRemove: contextCubit.untrustSelected,
                      ),
                    ),
            ),
          ),
        if (policy != null)
          _VisibilitySection(
            l10n: l10n,
            profile: profile,
            policy: policy,
          ),
        if (peopleTagsEnabled) ...[
          SizedBox(height: tt.sectionGap),
          PersonTagsBlock(
            personId: profile.id,
            trust: contextState.selectedProfile?.id == profile.id
                ? (
                    viewerTrusts: profile.viewerExplicitlyTrustsSubject,
                    trustsViewer: profile.subjectExplicitlyTrustsViewer,
                  )
                : null,
          ),
        ],
        PersonNotesBlock(subject: UserNoteSubject(profile.id)),
        if (personFieldItemsSection != null) ...[
          SizedBox(height: tt.sectionGap),
          personFieldItemsSection!,
        ] else if (discoverableRequests.isNotEmpty &&
            onToggleRequestsExpanded != null) ...[
          SizedBox(height: tt.sectionGap),
          _DiscoverableRequestsSection(
            l10n: l10n,
            requests: discoverableRequests,
            expanded: requestsExpanded,
            onToggle: onToggleRequestsExpanded!,
            onRequestTap: onDiscoverableRequestTap,
          ),
        ],
        SizedBox(height: tt.sectionGap),
        ..._buildActions(
          context: context,
          l10n: l10n,
          policy: policy,
          canShowMore: canShowMore,
          hiddenCount: hiddenNeighborCount,
          focusedNode: focusedNode,
          contextCubit: contextCubit,
          onExpand: onExpand,
        ),
      ],
    );

    final Widget paddedBody;
    if (footer == null) {
      paddedBody = SingleChildScrollView(child: body);
    } else {
      paddedBody = LayoutBuilder(
        builder: (context, constraints) {
          final scroll = CustomScrollView(
            shrinkWrap: true,
            slivers: [
              SliverToBoxAdapter(child: body),
            ],
          );
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (constraints.maxHeight.isFinite)
                Flexible(child: scroll)
              else
                scroll,
              SizedBox(height: tt.rowGap),
              footer!,
            ],
          );
        },
      );
    }

    return FocusTraversalGroup(
      policy: OrderedTraversalPolicy(),
      child: Material(
        key: TestIds.key(TestIds.graphPersonContextPanel),
        color: scheme.surfaceContainerHigh,
        elevation: 4,
        borderRadius: BorderRadius.circular(tt.cardRadius),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: tt.cardPadding,
          child: paddedBody,
        ),
      ),
    );
  }

  List<Widget> _buildActions({
    required BuildContext context,
    required L10n l10n,
    required PersonActionPolicy? policy,
    required bool canShowMore,
    required int hiddenCount,
    required UserNode focusedNode,
    required GraphPersonContextCubit contextCubit,
    VoidCallback? onExpand,
  }) {
    final screenCubit = context.read<ScreenCubit>();
    final children = <Widget>[];

    void addGap() {
      if (children.isNotEmpty) {
        children.add(SizedBox(height: context.tt.rowGap));
      }
    }

    if (isBlocked) {
      children.add(
        OutlinedButton.icon(
          onPressed: onUnblock,
          icon: const Icon(Icons.block),
          label: Text(l10n.unblockUserMenuItem),
        ),
      );
    }

    switch (policy?.primaryAction) {
      case PersonPrimaryAction.sendRequest:
        addGap();
        children.add(
          FocusTraversalOrder(
            order: const NumericFocusOrder(1),
            child: FilledButton.icon(
              key: TestIds.key(TestIds.graphPersonContextSendRequest),
              onPressed: () => screenCubit.showForwardToPerson(profile.id),
              icon: const Icon(Icons.send_outlined),
              label: Text(l10n.profileSendRequestTo),
            ),
          ),
        );
      // The trust toggle line above carries the trust action (#140).
      case PersonPrimaryAction.trust:
      case null:
        break;
      case PersonPrimaryAction.none:
        if (policy?.showSubjectCantSeeViewerReason ?? false) {
          addGap();
          children.add(
            Text(
              l10n.profileRequestUnavailable,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          );
        }
    }

    if (policy?.showRequestOptions ?? false) {
      addGap();
      children.add(
        FocusTraversalOrder(
          order: const NumericFocusOrder(2),
          child: OutlinedButton.icon(
            key: TestIds.key(TestIds.graphPersonContextRequestOptions),
            onPressed: () => screenCubit.showForwardToPerson(profile.id),
            icon: const Icon(Icons.alt_route_outlined),
            label: Text(l10n.profileRequestOptions),
          ),
        ),
      );
    }

    addGap();
    children.add(
      FocusTraversalOrder(
        order: const NumericFocusOrder(3),
        child: OutlinedButton.icon(
          key: TestIds.key(TestIds.graphPersonContextViewProfile),
          onPressed: () {
            onBeforeOpenProfile?.call();
            screenCubit.showProfile(profile.id);
          },
          icon: const Icon(Icons.person_outline),
          label: Text(l10n.profile),
        ),
      ),
    );

    if (peopleTagsEnabled) {
      addGap();
      children.add(
        OutlinedButton.icon(
          onPressed: () =>
              unawaited(showAddToTagSheet(context, personId: profile.id)),
          icon: const Icon(Icons.label_outline),
          label: Text(l10n.peopleTagsAddToTag),
        ),
      );
    }

    if (canShowMore && onExpand != null) {
      addGap();
      children.add(
        FocusTraversalOrder(
          order: const NumericFocusOrder(4),
          child: OutlinedButton.icon(
            key: TestIds.key(TestIds.graphPersonContextShowMore),
            onPressed: onExpand,
            icon: const Icon(Icons.hub_outlined),
            label: Text(l10n.graphShowMoreConnections(hiddenCount)),
          ),
        ),
      );
    }

    return children;
  }
}

class _OtherProfileAvailabilityLine extends StatelessWidget {
  const _OtherProfileAvailabilityLine({
    required this.profile,
    required this.todayUtc,
  });

  final Profile profile;
  final DateTime todayUtc;

  @override
  Widget build(BuildContext context) {
    final line = otherAvailabilityStatusLine(
      L10n.of(context)!,
      profile.availability,
      todayUtc,
    );
    if (line == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: EdgeInsets.only(bottom: context.tt.rowGap),
      child: TenturaStatusText(
        line,
        maxLines: null,
      ),
    );
  }
}

class _VisibilitySection extends StatelessWidget {
  const _VisibilitySection({
    required this.l10n,
    required this.profile,
    required this.policy,
  });

  final L10n l10n;
  final Profile profile;
  final PersonActionPolicy policy;

  List<String> _directionalLines() {
    final name = profile.shownName;
    return switch (policy.visibilityState) {
      PersonVisibilityState.mutual => [l10n.profileVisibilityMutual],
      PersonVisibilityState.viewerOnly => [
        l10n.profileVisibilityYouCanSee(name),
        l10n.profileVisibilityCantSeeYou(name),
      ],
      PersonVisibilityState.subjectOnly => [
        l10n.profileVisibilityTheyCanSeeYou(name),
        l10n.profileVisibilityYouDontSeeThem(name),
      ],
      PersonVisibilityState.sharedContext => [
        l10n.profileVisibilitySharedContextNote,
      ],
      PersonVisibilityState.neither => [l10n.profileVisibilityNeither],
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tt = context.tt;
    final eyeOpen = policy.isMutuallyVisible;
    final eyeTooltip = eyeOpen
        ? l10n.graphLegendEyeOpen
        : l10n.graphLegendEyeClosed;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Same leading column as TrustToggleLine's icon (#262).
        SizedBox.square(
          dimension: kMinInteractiveDimension,
          child: Center(
            child: Tooltip(
              message: eyeTooltip,
              child: Icon(
                eyeOpen
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                size: tt.iconSize,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final line in _directionalLines())
                Text(
                  line,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DiscoverableRequestsSection extends StatelessWidget {
  const _DiscoverableRequestsSection({
    required this.l10n,
    required this.requests,
    required this.expanded,
    required this.onToggle,
    this.onRequestTap,
  });

  final L10n l10n;
  final List<ConstellationRequest> requests;
  final bool expanded;
  final VoidCallback onToggle;
  final ValueChanged<ConstellationRequest>? onRequestTap;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TenturaTypeLabel(l10n.constellationPersonActiveRequests),
        SizedBox(height: tt.tightGap),
        OutlinedButton.icon(
          key: const Key('constellation.person_expand'),
          onPressed: onToggle,
          icon: Icon(expanded ? Icons.expand_less : Icons.expand_more),
          label: Text(
            expanded
                ? l10n.constellationPersonHideRequests
                : l10n.constellationPersonShowRequests(requests.length),
          ),
        ),
        if (expanded) ...[
          SizedBox(height: tt.rowGap),
          for (final request in requests) ...[
            _DiscoverableRequestRow(
              request: request,
              onTap: onRequestTap == null ? null : () => onRequestTap!(request),
            ),
            SizedBox(height: tt.tightGap),
          ],
        ],
      ],
    );
  }
}

class _DiscoverableRequestRow extends StatelessWidget {
  const _DiscoverableRequestRow({
    required this.request,
    this.onTap,
  });

  final ConstellationRequest request;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final tt = context.tt;
    final annotation = constellationHeldAnnotation(l10n, request);

    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(tt.cardRadius),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(tt.cardRadius),
        child: Padding(
          padding: tt.cardPadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                constellationRequestLabelText(l10n, request),
                style: theme.textTheme.bodyMedium,
              ),
              if (annotation != null) ...[
                SizedBox(height: tt.tightGap),
                TenturaStatusText(
                  annotation,
                  tone: TenturaTone.info,
                  maxLines: 2,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
