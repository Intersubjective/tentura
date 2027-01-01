import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/forward/domain/entity/forward_edge.dart';
import 'package:tentura/features/people_tags/ui/widget/person_menu.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/widget/coordination_participant_lookup.dart';

/// Who is in a Post's conversation and who has not opened it yet (M5): a
/// section of the «О посте» sheet, not a scrollable of its own.
class PostParticipantsList extends StatelessWidget {
  const PostParticipantsList({
    required this.viewerId,
    required this.participants,
    required this.forwardEdges,
    required this.onForwardsGraph,
    this.onInvite,
    this.peopleTagsEnabled = kPeopleTagsEnabled,
    super.key,
  });

  final String viewerId;
  final List<BeaconParticipant> participants;
  final List<ForwardEdge> forwardEdges;

  /// «Как пост дошёл до людей».
  final VoidCallback onForwardsGraph;

  /// «Позвать»; null when the viewer may not forward the Post.
  final VoidCallback? onInvite;

  /// Offers the person menu ("Add to tag…") on other people's rows; off with
  /// the feature gate.
  final bool peopleTagsEnabled;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final admitted = participants
        .where((p) => p.roomAccess == RoomAccessBits.admitted)
        .toList();
    final unopened = admitted.where(_hasNotOpened).toList();
    final inConversation = admitted.where((p) => !_hasNotOpened(p)).toList();
    final onInvite = this.onInvite;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TenturaSectionHeader(
          spacing: SectionSpacing.separated,
          label: l10n.labelBeaconTabPeople,
          inset: true,
          count: admitted.length,
          trailing: onInvite == null
              ? null
              : TextButton.icon(
                  onPressed: onInvite,
                  icon: const Icon(Icons.person_add),
                  label: Text(
                    l10n.postParticipantsInvite,
                    semanticsLabel: l10n.postParticipantsInviteSemantics,
                  ),
                ),
        ),
        if (unopened.isNotEmpty && inConversation.isNotEmpty)
          _Heading(l10n.postParticipantsInConversation(inConversation.length)),
        for (final p in inConversation) _row(context, p),
        if (unopened.isNotEmpty && inConversation.isNotEmpty)
          _Heading(l10n.postParticipantsUnopened(unopened.length)),
        for (final p in unopened) _row(context, p),
        ListTile(
          leading: const Icon(Icons.account_tree_outlined),
          title: Text(l10n.postParticipantsForwardsGraph),
          trailing: const Icon(Icons.chevron_right),
          onTap: onForwardsGraph,
        ),
      ],
    );
  }

  /// The author and the viewer are always in the conversation.
  bool _hasNotOpened(BeaconParticipant p) =>
      !p.opened &&
      p.role != BeaconParticipantRoleBits.author &&
      p.userId != viewerId;

  Widget _row(BuildContext context, BeaconParticipant p) {
    final isViewer = p.userId == viewerId;
    return _PersonRow(
      participant: p,
      profile: profileForParticipant(participants, p.userId),
      isViewer: isViewer,
      broughtByViewer: p.broughtById == viewerId,
      broughtByAuthor: participants.any(
        (other) =>
            other.userId == p.broughtById &&
            other.role == BeaconParticipantRoleBits.author,
      ),
      hasPersonMenu: peopleTagsEnabled && !isViewer,
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        tt.screenHPadding,
        tt.rowGap,
        tt.screenHPadding,
        tt.tightGap,
      ),
      child: Text(text, style: TenturaText.bodySmall(tt.textMuted)),
    );
  }
}

class _PersonRow extends StatelessWidget {
  const _PersonRow({
    required this.participant,
    required this.profile,
    required this.isViewer,
    required this.broughtByViewer,
    required this.broughtByAuthor,
    required this.hasPersonMenu,
  });

  final BeaconParticipant participant;
  final Profile profile;
  final bool isViewer;
  final bool broughtByViewer;

  /// The author sending their own Post is the ordinary way in: only someone
  /// else passing it on is worth a line.
  final bool broughtByAuthor;

  /// Offers the person menu ("Add to tag…"): not for the viewer, not with
  /// the feature off.
  final bool hasPersonMenu;

  String? _arrivalNote(L10n l10n) {
    if (isViewer || participant.role == BeaconParticipantRoleBits.author) {
      return null;
    }
    final forwarded =
        participant.broughtHow == BeaconParticipantBroughtHow.forward;
    if (forwarded && broughtByAuthor) return null;
    if (broughtByViewer) {
      return forwarded
          ? l10n.postParticipantViaYou
          : l10n.postParticipantInvitedByYou;
    }
    final name = participant.broughtByName?.trim();
    if (name == null || name.isEmpty) return null;
    return switch (participant.broughtHow) {
      BeaconParticipantBroughtHow.invite => l10n.postParticipantInvitedBy(name),
      BeaconParticipantBroughtHow.forward => l10n.postParticipantVia(name),
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final muted = TenturaText.bodySmall(tt.textMuted);
    final isAuthor = participant.role == BeaconParticipantRoleBits.author;
    final note = isAuthor
        ? l10n.postParticipantAuthor
        : _arrivalNote(l10n) ?? '';
    return PersonMenuGestures(
      enabled: hasPersonMenu,
      personId: participant.userId,
      child: TenturaListRow(
        leading: ExcludeSemantics(
          child: TenturaAvatar.medium(profile: profile),
        ),
        verticalPadding: tt.rowGap,
        title: Text(
          isViewer
              ? l10n.labelYou
              : participant.displayLabel(l10n.unknownPerson),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: note.isEmpty ? null : Text(note, style: muted),
        trailing: hasPersonMenu
            ? PersonMenuButton(personId: participant.userId)
            : null,
        onTap: () => GetIt.I<AppNavigator>().openProfile(participant.userId),
      ),
    );
  }
}
