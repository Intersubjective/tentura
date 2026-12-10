import 'package:flutter/material.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/friend_context.dart';
import 'package:tentura/domain/entity/person_visibility_state.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/people_tags/ui/widget/person_menu.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/presence_avatar.dart';
import 'package:tentura/ui/widget/self_user_highlight.dart';

import 'capability_cue_strip.dart';

/// Network/Friends surface card for a peer.
///
/// Tapping the row opens the peer's profile; trailing controls act separately.
/// Signal-strength order: closeAck > commitRole > forwardReason > privateLabel.
class NetworkPersonCard extends StatelessWidget {
  const NetworkPersonCard({
    required this.profile,
    this.friendContext = FriendContext.empty,
    this.trailing,
    this.privateLabels = const [],
    this.forwardedForSlugs = const [],
    this.commitRoleSlugs = const [],
    this.closeAckSlugs = const [],
    this.trustLineOverride,
    this.interactionTimeSuffix,
    this.peopleTagsEnabled = kPeopleTagsEnabled,
    super.key,
  });

  final Profile profile;

  final FriendContext friendContext;

  /// Optional trailing widget (e.g. a Forward button).
  final Widget? trailing;

  /// Private-label slugs this viewer has set for [profile] (Phase 1+).
  final List<String> privateLabels;

  /// Forward-reason slugs (aggregated by count) — "Often forwarded for" (Phase 2+).
  final List<String> forwardedForSlugs;

  /// Commit-role slugs — "Committed" (Phase 3+).
  final List<String> commitRoleSlugs;

  /// Close-acknowledgement slugs — strongest signal (Phase 4+).
  final List<String> closeAckSlugs;

  /// When set, replaces the default trust reciprocity line (People «New» rows).
  final String? trustLineOverride;

  /// Relative last-interaction age appended as « · …» on the context or trust line.
  final String? interactionTimeSuffix;

  /// Offers the person menu ("Add to tag…"); off with the feature gate.
  final bool peopleTagsEnabled;

  String _trustReciprocityLabel(L10n l10n) {
    if (profile.isMutualFriend) return l10n.trustSentenceMutual;
    if (profile.isFriend) return l10n.trustSentenceOneWayOut;
    if (profile.subjectExplicitlyTrustsViewer) {
      return l10n.trustSentenceOneWayIn;
    }
    return l10n.trustSentenceNone;
  }

  @override
  Widget build(BuildContext context) {
    final screenCubit = context.read<ScreenCubit>();
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final tt = context.tt;
    final selected = TenturaListDetailSelection.of(context) == profile.id;
    final metaStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final hasCounts =
        friendContext.activeForwardsToCount > 0 ||
        friendContext.coInvolvedBeaconsCount > 0;
    final base = trustLineOverride ?? _trustReciprocityLabel(l10n);
    final suffix = interactionTimeSuffix;
    final trustLine = suffix != null && suffix.isNotEmpty && !hasCounts
        ? '$base · $suffix'
        : base;
    final secondary = profile.canonicalSecondaryLabel;
    final signal = switch (true) {
      true when closeAckSlugs.isNotEmpty => l10n.capabilityCueAcknowledged(
        closeAckSlugs.join(' · '),
      ),
      true when commitRoleSlugs.isNotEmpty => l10n.capabilityCueHelpOffered(
        commitRoleSlugs.join(' · '),
      ),
      true when forwardedForSlugs.isNotEmpty => l10n.capabilityCueForwardedFor(
        forwardedForSlugs.join(' · '),
      ),
      _ => null,
    };

    return BlocBuilder<ProfileCubit, ProfileState>(
      buildWhen: (previous, current) =>
          previous.profile.id != current.profile.id,
      builder: (context, state) {
        final viewerId = state.profile.id;
        final isSelf = SelfUserHighlight.profileIsSelf(profile, viewerId);
        final hasMenu = peopleTagsEnabled && !isSelf;
        final primary = isSelf
            ? SelfUserHighlight.displayName(l10n, profile, viewerId)
            : (profile.shownName.isEmpty ? l10n.noName : profile.shownName);

        return PersonMenuGestures(
          enabled: hasMenu,
          personId: profile.id,
          child: TenturaListRow(
            selected: selected,
            // The People pane already supplies the screen gutter.
            inset: TenturaListRowInset.none,
            verticalPadding: tt.cardGap,
            crossAxisAlignment: CrossAxisAlignment.start,
            onTap: () =>
                screenCubit.showProfile(profile.id, entry: kProfileEntryPeople),
            leading: PresenceAvatar.medium(
              profile: profile,
              userId: profile.id,
            ),
            title: Text(
              primary,
              style: SelfUserHighlight.nameStyle(
                theme,
                theme.textTheme.bodyLarge,
                isSelf,
              ),
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (secondary.isNotEmpty)
                  Text(
                    secondary,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: metaStyle,
                  ),
                if (!isSelf) ...[
                  Text(
                    trustLine,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: metaStyle,
                  ),
                  if (profile.viewerExplicitlyTrustsSubject &&
                      personVisibilityStateOf(profile) ==
                          PersonVisibilityState.viewerOnly)
                    TenturaStatusText(
                      l10n.personReachViewerOnly,
                      maxLines: null,
                    ),
                ],
              ],
            ),
            supporting: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (signal != null)
                  Text(
                    signal,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: metaStyle,
                  )
                else if (privateLabels.isNotEmpty)
                  CapabilityCueStrip(slugs: privateLabels),
                _FriendContextCountsRow(
                  l10n: l10n,
                  theme: theme,
                  context: friendContext,
                  interactionSuffix: suffix,
                ),
              ],
            ),
            trailing: hasMenu
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (trailing case final action?) Flexible(child: action),
                      PersonMenuButton(personId: profile.id),
                    ],
                  )
                : trailing,
          ),
        );
      },
    );
  }
}

class _FriendContextCountsRow extends StatelessWidget {
  const _FriendContextCountsRow({
    required this.l10n,
    required this.theme,
    required this.context,
    this.interactionSuffix,
  });

  final L10n l10n;
  final ThemeData theme;
  final FriendContext context;
  final String? interactionSuffix;

  @override
  Widget build(BuildContext context) {
    final inbox = this.context.activeForwardsToCount;
    final shared = this.context.coInvolvedBeaconsCount;
    if (inbox <= 0 && shared <= 0) return const SizedBox.shrink();

    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final suffix = interactionSuffix;

    return Padding(
      padding: EdgeInsets.only(top: context.tt.tightGap * 2),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (inbox > 0)
            Tooltip(
              message: L10n.of(context)!.friendContextInboxCount(inbox),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.send_outlined,
                    size: 12,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    L10n.of(context)!.friendContextInboxShort(inbox),
                    style: style,
                  ),
                ],
              ),
            ),
          if (shared > 0) ...[
            if (inbox > 0) const SizedBox(width: 10),
            Tooltip(
              message: L10n.of(context)!.friendContextSharedCount(shared),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.radio_button_checked,
                    size: 12,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    L10n.of(context)!.friendContextSharedShort(shared),
                    style: style,
                  ),
                ],
              ),
            ),
          ],
          if (suffix != null && suffix.isNotEmpty)
            Text(' · $suffix', style: style),
        ],
      ),
    );
  }
}
