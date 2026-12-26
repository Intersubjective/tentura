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
import 'network_person_row_menu_entries.dart';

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
    final metaStyle = TenturaText.meta(theme.colorScheme.onSurfaceVariant);
    Widget meta(String text) => Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: metaStyle,
    );
    final hasCounts =
        friendContext.activeForwardsToCount > 0 ||
        friendContext.coInvolvedBeaconsCount > 0;
    final suffix = interactionTimeSuffix;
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

    Widget contextLine() {
      if (profile.viewerExplicitlyTrustsSubject &&
          personVisibilityStateOf(profile) ==
              PersonVisibilityState.viewerOnly) {
        return TenturaStatusText(l10n.personReachViewerOnly);
      }
      if (trustLineOverride case final reason?) {
        return TenturaStatusText(reason, maxLines: null);
      }
      if (signal case final cue?) return meta(cue);
      if (privateLabels.isNotEmpty) {
        return CapabilityCueStrip(slugs: privateLabels);
      }
      if (hasCounts) {
        return _FriendContextCountsRow(
          friendContext: friendContext,
          interactionSuffix: suffix,
          style: metaStyle,
        );
      }
      final trust = _trustReciprocityLabel(l10n);
      return meta(
        suffix == null || suffix.isEmpty ? trust : '$trust · $suffix',
      );
    }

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

        final nameStyle = SelfUserHighlight.nameStyle(
          theme,
          TenturaText.titleSmall(theme.colorScheme.onSurface),
          isSelf,
        );

        final menuTrailing = hasMenu
            ? networkPersonRowMenuTrailing(context, profile: profile)
            : const <PopupMenuEntry<void>>[];

        return PersonMenuGestures(
          enabled: hasMenu,
          personId: profile.id,
          trailing: menuTrailing,
          child: TenturaListRow(
            selected: selected,
            inset: TenturaListRowInset.card,
            minHeight: tt.listRowHeight,
            verticalPadding: tt.cardGap,
            onTap: () =>
                screenCubit.showProfile(profile.id, entry: kProfileEntryPeople),
            leading: PresenceAvatar.medium(
              profile: profile,
              userId: profile.id,
            ),
            title: secondary.isEmpty
                ? Text(
                    primary,
                    style: nameStyle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  )
                : Text.rich(
                    TextSpan(
                      text: primary,
                      children: [
                        TextSpan(text: ' · $secondary', style: metaStyle),
                      ],
                    ),
                    style: nameStyle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
            subtitle: isSelf ? null : contextLine(),
            trailing: hasMenu
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (trailing case final action?) Flexible(child: action),
                      PersonMenuButton(
                        personId: profile.id,
                        trailing: menuTrailing,
                      ),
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
    required this.friendContext,
    required this.interactionSuffix,
    required this.style,
  });

  final FriendContext friendContext;
  final String? interactionSuffix;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final inbox = friendContext.activeForwardsToCount;
    final shared = friendContext.coInvolvedBeaconsCount;
    final suffix = interactionSuffix;

    Widget label(String text) => Text(
      text,
      style: style,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );

    Widget count(IconData icon, String tooltip, String text) => Flexible(
      child: Tooltip(
        message: tooltip,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: tt.inlineMetaIconSize, color: style.color),
            SizedBox(width: tt.tightGap),
            Flexible(child: label(text)),
          ],
        ),
      ),
    );

    return Row(
      children: [
        if (inbox > 0)
          count(
            Icons.send_outlined,
            l10n.friendContextInboxCount(inbox),
            l10n.friendContextInboxShort(inbox),
          ),
        if (shared > 0) ...[
          if (inbox > 0) SizedBox(width: tt.iconTextGap),
          count(
            Icons.radio_button_checked,
            l10n.friendContextSharedCount(shared),
            l10n.friendContextSharedShort(shared),
          ),
        ],
        if (suffix != null && suffix.isNotEmpty)
          Flexible(child: label(' · $suffix')),
      ],
    );
  }
}
