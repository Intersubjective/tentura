import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/enums.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/coordination/viewer_offer_accepted.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/domain/entity/beacon_people_lens.dart';
import 'package:tentura/domain/entity/beacon_people_row.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/commitment_stake_state.dart';
import 'package:tentura/domain/entity/help_offer_end.dart';
import 'package:tentura/features/beacon/ui/widget/coordination_ui.dart';
import 'package:tentura/features/beacon_view/domain/plan_assignable_people.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/dialog/decline_remaining_offers_flow.dart';
import 'package:tentura/features/beacon_view/ui/dialog/help_offer_admission_reason_dialog.dart';
import 'package:tentura/features/beacon_view/ui/dialog/help_offer_message_dialog.dart';
import 'package:tentura/features/beacon_view/ui/dialog/help_offer_role_label_dialog.dart';
import 'package:tentura/features/beacon_view/ui/util/beacon_accordion_sections.dart';
import 'package:tentura/features/beacon_view/ui/dialog/beacon_view_offer_help_flow.dart';
import 'package:tentura/features/beacon_view/ui/widget/help_offer_tile.dart';
import 'package:tentura/features/beacon_view/ui/widget/unified_forward_row.dart';
import 'package:tentura/features/forward/domain/entity/placeholder_forward.dart';
import 'package:tentura/features/forward/domain/use_case/forward_case.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tag_suggestion_event.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/people_tags/ui/widget/person_menu.dart';
import 'package:tentura/features/people_tags/ui/widget/tag_from_participants_button.dart';
import 'package:tentura/features/people_tags/ui/widget/tag_suggestion_card.dart';
import 'package:tentura/features/capability/ui/widget/forward_capability_chips.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_sheet.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_field_builder.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/accordion_expansion.dart';
import 'package:tentura/ui/widget/coordination_participant_lookup.dart';
import 'package:tentura/ui/widget/focus_flash_highlight.dart';
import 'package:tentura/ui/widget/offer_accepted_event_subcard.dart';
import 'package:tentura/ui/widget/self_aware_profile_avatar.dart';
import 'package:tentura/ui/widget/self_user_highlight.dart';

/// PageStorage / ExpansionTile id for the People-tab Forwards fold (exclusive by userId).
const _forwardsFoldId = 'forwards';

class BeaconPeopleTabBody extends StatefulWidget {
  const BeaconPeopleTabBody({
    required this.state,
    required this.beaconViewCubit,
    required this.l10n,
    this.focusUserId,
    this.peopleTabAttentionActive = false,
    this.peopleTagsEnabled = kPeopleTagsEnabled,
    super.key,
  });

  final BeaconViewState state;
  final BeaconViewCubit beaconViewCubit;
  final L10n l10n;

  /// When set, the matching participant card is scrolled into view and flashed.
  final String? focusUserId;

  /// Highlights all unanswered offers; scroll/focus only the first.
  final bool peopleTabAttentionActive;

  /// Shows the private people-tag entry points; off with the gate.
  final bool peopleTagsEnabled;

  @override
  State<BeaconPeopleTabBody> createState() => _BeaconPeopleTabBodyState();
}

class _BeaconPeopleTabBodyState extends State<BeaconPeopleTabBody> {
  static const _previewCount = 5;
  final _showAll = <String>{};

  @override
  void didUpdateWidget(BeaconPeopleTabBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state.beacon.id != widget.state.beacon.id) _showAll.clear();
  }

  Widget _section({
    required String id,
    required String label,
    required List<Widget> rows,
    int? count,
    bool attention = false,
    bool revealAll = false,
    Widget? trailing,
    Widget? beforeRows,
    Widget? afterRows,
    Widget Function(Widget)? wrapRows,
    ValueChanged<bool>? onExpansionChanged,
  }) {
    final tt = context.tt;
    final truncated =
        rows.length > _previewCount && !revealAll && !_showAll.contains(id);
    final rowCount = truncated ? _previewCount : rows.length;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < rowCount; i++) ...[
          if (i > 0) SizedBox(height: tt.rowGap),
          rows[i],
        ],
        if (truncated)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TenturaTextAction(
              label: widget.l10n.requestShowAll,
              minInteractive: true,
              onPressed: () => setState(() => _showAll.add(id)),
            ),
          ),
      ],
    );
    return AccordionExpansionGroup(
      key: ValueKey(id),
      accordionMode: false,
      child: AccordionExpansionTile(
        id: id,
        framed: false,
        initiallyExpanded: true,
        onExpansionChanged: onExpansionChanged,
        title: TenturaSectionHeader(
          label: label,
          count: count,
          attentionCount: attention,
          uppercase: false,
          trailing: trailing,
        ),
        children: [
          ?beforeRows,
          if (rowCount > 0) wrapRows?.call(content) ?? content,
          ?afterRows,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final l10n = widget.l10n;
    final beaconViewCubit = widget.beaconViewCubit;
    final peopleTagsEnabled = widget.peopleTagsEnabled;
    final peopleTabAttentionActive = widget.peopleTabAttentionActive;
    final focusUserId = widget.focusUserId;
    final theme = Theme.of(context);
    final tt = context.tt;
    final beacon = state.beacon;
    final focusUid = focusUserId?.trim();
    final hasFocus = focusUid != null && focusUid.isNotEmpty;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    String? firstUnansweredUserId;
    if (peopleTabAttentionActive) {
      for (final c in state.helpOffers) {
        if (!c.isWithdrawn && c.coordinationResponse == null) {
          firstUnansweredUserId = c.user.id;
          break;
        }
      }
    }

    bool isUnansweredOffer(String userId) {
      for (final c in state.helpOffers) {
        if (c.user.id == userId &&
            !c.isWithdrawn &&
            c.coordinationResponse == null) {
          return true;
        }
      }
      return false;
    }

    Widget focusWrap(String userId, Widget child) {
      final attentionTarget =
          peopleTabAttentionActive && isUnansweredOffer(userId);
      if (!hasFocus && !attentionTarget) return child;

      final isFirstAttentionTarget =
          attentionTarget && userId == firstUnansweredUserId;
      final wrapped = FocusFlashHighlight(
        active: hasFocus ? userId == focusUid : attentionTarget,
        autoScroll:
            (hasFocus && userId == focusUid) ||
            (attentionTarget && isFirstAttentionTarget),
        animateFlash: hasFocus && !reduceMotion,
        staticHighlight: attentionTarget,
        child: child,
      );

      if (!attentionTarget) return wrapped;

      final unansweredCount = state.unansweredHelpOffersCount;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            liveRegion: true,
            label: l10n.beaconHudNeedsResponse,
            child: Padding(
              padding: EdgeInsets.only(bottom: context.tt.tightGap * 2),
              child: Row(
                children: [
                  Icon(
                    Icons.notifications_active_outlined,
                    size: theme.textTheme.labelMedium?.fontSize ?? 14,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      l10n.beaconHudNeedsResponse,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (unansweredCount > 0)
                    Text(
                      '$unansweredCount',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                ],
              ),
            ),
          ),
          wrapped,
        ],
      );
    }

    final helpOfferInputs = state.helpOffers
        .where(
          (c) =>
              c.offerKind == 0 ||
              c.roomAccess == RoomAccessBits.admitted ||
              c.coordinationResponse != null,
        )
        .map(
          (c) => BeaconPeopleHelpOfferInput(
            userId: c.user.id,
            profile: c.user,
            isWithdrawn: c.isWithdrawn,
            roomAccess: c.roomAccess,
            coordinationResponse: c.coordinationResponse,
            admissionAction: c.admissionAction,
            lastDeclineReason: c.lastDeclineReason,
            lastRemoveReason: c.lastRemoveReason,
            stakeState: c.stakeState,
            withdrawReason: c.withdrawReason,
          ),
        )
        .toList(growable: false);

    final isObserver = beacon.accessLevel == BeaconAccessLevel.observer;

    // #731: what a helper offered (Transport, Support…) stays on their card
    // for every viewer, after the author accepts them too.
    String? offeredHelpType(String userId) {
      for (final c in state.helpOffers) {
        if (c.user.id == userId && !c.isWithdrawn) return c.helpType;
      }
      for (final p in state.roomParticipants) {
        if (p.userId == userId) return p.helpType;
      }
      return null;
    }

    // B077: the helper whose offer was accepted sees it here too, as the same
    // dismissible event sub-card as on their Requests tab, by the same rule
    // (isViewerOfferAccepted).
    final myAcceptedOffer = state.isAuthorOrSteward
        ? null
        : state.helpOffers
              .where(
                (c) =>
                    c.user.id == state.myProfile.id &&
                    isViewerOfferAccepted(
                      hasActiveOffer: !c.isWithdrawn,
                      viewerAccessReasons: beacon.accessReasons,
                    ),
              )
              .firstOrNull;
    final offerAcceptedEvent = myAcceptedOffer == null
        ? null
        : OfferAcceptedEventSubcard(
            beaconId: beacon.id,
            viewerId: state.myProfile.id,
            author: beacon.author,
            // #507: name the one who accepted (a steward may have).
            acceptorId: myAcceptedOffer.coordinationResponseAuthorId,
            acceptor:
                planAssignablePeople(
                      author: beacon.author,
                      admittedHelpers: state.admittedHelperRoster,
                      roomParticipants: state.roomParticipants,
                    )
                    .where(
                      (p) =>
                          p.id == myAcceptedOffer.coordinationResponseAuthorId,
                    )
                    .firstOrNull,
            // As on the Requests tab: when the author responded, not when
            // the offer was last edited.
            acceptedAt:
                myAcceptedOffer.coordinationResponseAt ??
                myAcceptedOffer.updatedAt,
            requestTitle: beacon.title,
            padding: EdgeInsets.only(bottom: context.tt.rowGap),
          );

    // #533: the team's presence (BeaconViewCubit watches it on every
    // layout) on the rows, so a phone, which has no header pile, shows who
    // is here right now.
    final presence = isObserver ? null : _presenceOf(context);
    final presenceTeam = {
      if (beacon.author.id.isNotEmpty) beacon.author.id,
      for (final p in beacon.admittedHelperUsers) p.id,
    }..remove(state.myProfile.id);

    Widget withPresence(String userId, Widget Function(bool) build) {
      if (presence == null || !presenceTeam.contains(userId)) {
        return build(false);
      }
      return BlocSelector<PresenceCubit, Map<String, UserPresenceStatus>, bool>(
        bloc: presence,
        selector: (statuses) => statuses[userId] == UserPresenceStatus.online,
        builder: (_, online) => build(online),
      );
    }

    final author = beacon.author;
    final authorCard = withPresence(
      author.id,
      (online) => TenturaTechCard(
        onTap: () => context.read<ScreenCubit>().showProfile(author.id),
        child: TenturaListRow(
          inset: TenturaListRowInset.none,
          leading: SelfAwareAvatar.medium(
            profile: author,
            showAuthorStar: true,
            isOnline: online,
          ),
          title: Text(
            state.isBeaconMine
                ? '${l10n.labelYou} · ${l10n.beaconPeopleRoleAuthor}'
                : author.shownName,
            style: TenturaText.titleSmall(tt.text),
          ),
        ),
      ),
    );

    if (isObserver) {
      final observerRows = activeHelpersFromAdmittedRoster(
        beacon: beacon,
        admittedHelpers: state.admittedHelperRoster,
      ).where((row) => !row.isAuthor).toList();
      // A pending offerer is an observer; they still see their own offer.
      final myOffer = state.helpOffers
          .where((c) => !c.isWithdrawn && c.user.id == state.myProfile.id)
          .firstOrNull;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?offerAcceptedEvent,
          if (myOffer != null)
            HelpOfferTile(
              helpOffer: state.offerOnForwardTrail(myOffer),
              beaconId: beacon.id,
              beaconAuthor: author,
              beaconAuthorId: author.id,
              isMine: true,
            ),
          if (observerRows.isNotEmpty)
            _section(
              id: BeaconPeopleAccordionSection.activeHelpers,
              label: l10n.requestHelpersSection,
              count: observerRows.length,
              revealAll:
                  focusUid != null &&
                  observerRows
                      .skip(_previewCount)
                      .any((row) => row.userId == focusUid),
              rows: [
                for (final row in observerRows)
                  focusWrap(
                    row.userId,
                    _ObserverActiveHelperTile(
                      peopleTagsEnabled: peopleTagsEnabled,
                      row: row,
                      viewerId: state.myProfile.id,
                      helpType: offeredHelpType(row.userId),
                      onOpenProfile: () =>
                          context.read<ScreenCubit>().showProfile(row.userId),
                    ),
                  ),
              ],
            ),
          SizedBox(height: tt.rowGap),
          authorCard,
        ],
      );
    }

    final sections = classifyBeaconPeopleSections(
      beacon: beacon,
      helpOffers: helpOfferInputs,
      roomParticipants: state.roomParticipants,
      viewerUserId: state.myProfile.id,
      admittedHelpers: state.admittedHelperRoster,
    );

    // A person belongs to their highest-priority section, never to two rows.
    final assignedUserIds = {
      for (final row in sections.activeHelpers) row.userId,
      for (final row in sections.notFitting) row.userId,
      for (final row in sections.participationEnded) row.userId,
      for (final row in sections.willingToHelp) row.userId,
    };
    final backupOffers = state.helpOffers
        .where(
          (c) =>
              !c.isWithdrawn &&
              c.offerKind == 1 &&
              assignedUserIds.add(c.user.id),
        )
        .toList(growable: false);
    // Forwards is the viewer's trail, not a people category (#396, #496):
    // the spread of a request is history, so a recipient keeps their row
    // after offering help, being admitted, withdrawing or declining; the row
    // shows that state. People sections above stay exclusive among
    // themselves.
    final viewerId = state.myProfile.id;
    final forwardEdges = state.peopleForwardTrail;
    final preapprovedRecipientIds = {
      for (final edge in forwardEdges)
        if (edge.sender.id == beacon.author.id && edge.hasPreapproval)
          edge.recipient.id,
    };
    final preapprovedMemberIds = {
      for (final row in sections.activeHelpers)
        if (preapprovedRecipientIds.contains(row.userId)) row.userId,
    };
    final withdrawn = state.helpOffers
        .where(
          (c) =>
              c.endKind == HelpOfferEndKind.withdrew &&
              assignedUserIds.add(c.user.id),
        )
        .toList(growable: false);
    // Forwards names the offer's end. A later live offer wins: re-offering
    // is not still "withdrew" (#396).
    final liveOfferUserIds = {
      for (final c in state.helpOffers)
        if (c.endKind == HelpOfferEndKind.none) c.user.id,
    };
    final participationEndedForwardIds = <String>{};
    final declinedForwardIds = <String>{};
    final withdrewForwardIds = <String>{};
    for (final c in state.helpOffers) {
      if (liveOfferUserIds.contains(c.user.id)) continue;
      switch (c.endKind) {
        case HelpOfferEndKind.participationEnded:
          participationEndedForwardIds.add(c.user.id);
        case HelpOfferEndKind.declined:
          declinedForwardIds.add(c.user.id);
        case HelpOfferEndKind.withdrew:
          withdrewForwardIds.add(c.user.id);
        case HelpOfferEndKind.none:
          break;
      }
    }

    bool isDirectAuthorForward(String userId) {
      for (final c in state.helpOffers) {
        if (c.user.id == userId && !c.isWithdrawn) {
          return state.offerOnForwardTrail(c).isDirectAuthorForward;
        }
      }
      return false;
    }

    List<BeaconPeopleRow> sortDirectForwardUp(List<BeaconPeopleRow> rows) {
      if (rows.length < 2) return rows;
      return [...rows]..sort((a, b) {
        final aDirect = isDirectAuthorForward(a.userId);
        final bDirect = isDirectAuthorForward(b.userId);
        if (aDirect == bDirect) return 0;
        return aDirect ? -1 : 1;
      });
    }

    final postOriginRows = state.isBeaconMine
        ? [
            for (final p in state.roomParticipants)
              if (p.role == BeaconParticipantRoleBits.addressee &&
                  p.roomAccess == RoomAccessBits.admitted)
                BeaconPeopleRow(
                  userId: p.userId,
                  profile: profileForBeaconParticipant(p),
                  participant: p,
                ),
          ]
        : const <BeaconPeopleRow>[];

    final pendingOffers = sortDirectForwardUp(sections.willingToHelp);
    final helperRows = [
      for (final row in sections.activeHelpers)
        if (!row.isAuthor) row,
    ];
    final showWithdrawn = withdrawn.isNotEmpty;
    final requestedSectionId = peopleTabAccordionSectionId(
      sections: sections,
      focusUserId: focusUserId,
      showWithdrawn: showWithdrawn,
      viewerIsAuthor: state.isAuthorOrSteward,
    );

    /// The offer this People row should render. A live offer wins. An ended
    /// or declined offer is deactivated (`isWithdrawn`) and is still the row
    /// (#783): dropping it would paint an empty card labelled as withdrawn.
    TimelineHelpOffer? liveHelpOfferForRow(BeaconPeopleRow row) {
      TimelineHelpOffer? closed;
      for (final c in state.helpOffers) {
        if (c.user.id != row.userId) continue;
        final kind = c.endKind;
        if (kind == HelpOfferEndKind.none) return c;
        closed ??= c;
      }
      return closed;
    }

    HelpOfferTile peopleTileWith(
      BeaconPeopleRow row, {
      required bool isOnline,
    }) {
      final shown = liveHelpOfferForRow(row);
      // Accept / Decline / End participation apply to an open offer. An
      // ended or declined row still renders that offer so the badge can
      // name what happened.
      final hasHelpOffer =
          shown != null && shown.endKind == HelpOfferEndKind.none;
      final c =
          shown ??
          TimelineHelpOffer(
            user: row.profile,
            message: '',
            createdAt: beacon.createdAt,
            updatedAt: beacon.createdAt,
          );
      final isMine = row.userId == state.myProfile.id;
      final canManageOffer =
          beacon.status.isOpenFamily &&
          !row.isAuthor &&
          !isMine &&
          state.isAuthorOrSteward &&
          hasHelpOffer;
      // Ending participation stays possible in Wrapping up (#489); admitting
      // new offers does not.
      final canEndParticipation =
          hasHelpOffer &&
          beacon.canEndParticipationOf(
            targetIsAuthor: row.isAuthor,
            targetIsViewer: isMine,
            viewerIsAuthorOrSteward: state.isAuthorOrSteward,
          );
      return HelpOfferTile(
        peopleTagsEnabled: peopleTagsEnabled,
        helpOffer: state.offerOnForwardTrail(c),
        beaconId: beacon.id,
        beaconAuthor: beacon.author,
        beaconAuthorId: beacon.author.id,
        isMine: isMine,
        isAuthorView: state.isAuthorOrSteward && !isMine,
        viewerIsAuthor: state.isBeaconMine,
        participant: row.participant,
        preapproved: preapprovedMemberIds.contains(row.userId),
        showAuthorStar: row.isAuthor,
        hasHelpOffer: hasHelpOffer,
        isOnline: isOnline,
        onAccept: canManageOffer
            ? () => unawaited(
                beaconViewCubit.acceptHelpOffer(offerUserId: row.userId),
              )
            : null,
        onDecline: canManageOffer
            ? () async {
                final reason = await HelpOfferAdmissionReasonDialog.showDecline(
                  context,
                );
                if (reason != null && context.mounted) {
                  await beaconViewCubit.declineHelpOffer(
                    offerUserId: row.userId,
                    reason: reason,
                  );
                }
              }
            : null,
        onReleaseCommitment:
            canEndParticipation &&
                c.stakeState == CommitmentStakeState.acknowledged
            ? () async {
                final reason = await HelpOfferAdmissionReasonDialog.show(
                  context,
                  title: l10n.helpOfferReleaseDialogTitle,
                  hintText: l10n.helpOfferReleaseDialogHint,
                );
                if (reason != null && context.mounted) {
                  await beaconViewCubit.releaseCommitment(
                    offerUserId: row.userId,
                    reason: reason,
                  );
                }
              }
            : null,
        // Edit and Withdraw act on the viewer's own help offer; a row without
        // one (the author's own card) has nothing to edit or withdraw.
        onEdit: isMine && hasHelpOffer
            ? () async {
                await beaconViewRunOfferHelpDialog(
                  context,
                  beaconViewCubit,
                  l10n,
                  edit: true,
                );
              }
            : null,
        onEditRole:
            !row.isAuthor &&
                !c.isWithdrawn &&
                (isMine || state.isAuthorOrSteward) &&
                state.helpOffers.any((ho) => ho.user.id == row.userId)
            ? () async {
                final next = await HelpOfferRoleLabelDialog.show(
                  context,
                  initialText: c.roleLabel ?? '',
                );
                if (next != null && context.mounted) {
                  await beaconViewCubit.setRoleLabel(
                    offerUserId: row.userId,
                    roleLabel: next,
                  );
                }
              }
            : null,
        onWithdraw:
            isMine && hasHelpOffer && beacon.allowsWithdrawWhileHelpOffered
            ? () async {
                final outcome = await HelpOfferMessageDialog.show(
                  context,
                  title: l10n.dialogWithdrawHelpOfferTitle,
                  hintText: l10n.hintWithdrawReason,
                  allowEmptyMessage: true,
                  requireWithdrawReason: true,
                );
                if (outcome?.withdrawReasonWire != null && context.mounted) {
                  await beaconViewCubit.withdraw(
                    message: outcome!.message,
                    withdrawReason: outcome.withdrawReasonWire!,
                  );
                }
              }
            : null,
      );
    }

    Widget peopleTile(BeaconPeopleRow row) => withPresence(
      row.userId,
      (online) => peopleTileWith(row, isOnline: online),
    );

    Widget peopleSectionFold({
      required String sectionId,
      required String title,
      required List<BeaconPeopleRow> rows,
      required bool initiallyExpanded,
    }) {
      if (rows.isEmpty) return const SizedBox.shrink();
      return AccordionExpansionTile(
        framed: false,
        id: sectionId,
        initiallyExpanded: initiallyExpanded,
        title: Text(
          '$title (${activeHelperCount(rows)})',
          style: theme.textTheme.titleSmall,
        ),
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i != 0) const SizedBox(height: 12),
            focusWrap(rows[i].userId, peopleTile(rows[i])),
          ],
        ],
      );
    }

    final sectionHeaderStyle = theme.textTheme.titleSmall;
    final placeholderForwards = state.pendingPlaceholderForwards;
    final forwardRows = <Widget>[
      for (final row in placeholderForwards)
        _PlaceholderForwardRow(
          row: row,
          beaconId: beacon.id,
          beaconTitle: beacon.title,
          canManage: row.senderId == viewerId,
          key: switch (row) {
            OfferedPlaceholderForward(:final confirmation?) => ValueKey(
              confirmation,
            ),
            _ => null,
          },
        ),
      for (final e in forwardEdges)
        if (e.sender.id == viewerId)
          UnifiedForwardRow.outgoing(
            showSender: false,
            edge: e,
            onRevokePreapproval: state.isBeaconMine && e.canRevokePreapproval
                ? () => unawaited(
                    beaconViewCubit.revokeForwardPreapproval(e.id),
                  )
                : null,
            viewerUserId: viewerId,
            helpOffered: state.involvementHelpOfferedIds,
            watching: state.involvementWatchingIds,
            onward: state.involvementOnwardForwarderIds,
            withdrawn: withdrewForwardIds,
            participationEnded: participationEndedForwardIds,
            declined: declinedForwardIds,
            reasonSlugs:
                state.forwardReasonSlugs['${e.sender.id}__${e.recipient.id}'] ??
                const [],
          )
        else
          UnifiedForwardRow.inbound(
            sender: e.sender,
            note: e.note,
            preapproved: e.hasPreapproval,
            viewerUserId: viewerId,
            reasonSlugs:
                state.forwardReasonSlugs['${e.sender.id}__${e.recipient.id}'] ??
                const [],
          ),
    ];

    Widget retryNotice(String message, Future<void> Function() retry) =>
        TenturaNotice(
          message: message,
          actionLabel: l10n.myWorkRetry,
          onAction: () => unawaited(retry()),
        );

    final forwardNotice = switch (state.forwardsLoad) {
      ForwardsLoad.failed || ForwardsLoad.lastGood => retryNotice(
        l10n.requestForwardsReadFailed,
        beaconViewCubit.loadForwards,
      ),
      ForwardsLoad.loading => Center(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: tt.rowGap),
          child: const TenturaCircularProgress(adaptive: true),
        ),
      ),
      ForwardsLoad.loaded when forwardRows.isEmpty => Text(
        l10n.beaconForwardsEmpty,
        style: TenturaText.bodyMedium(tt.textMuted),
      ),
      _ => null,
    };
    final offerFailure = state.offersRead.error;
    final membershipFailure = state.membershipRead.error;
    final showPendingFooter =
        state.isAuthorOrSteward &&
        beacon.status.isOpenFamily &&
        (pendingOffers.isNotEmpty || state.canDeclineRemainingOffers);
    bool focusBeyondPreview(List<BeaconPeopleRow> rows) =>
        hasFocus &&
        rows.skip(_previewCount).any((row) => row.userId == focusUid);
    final historyFolds = AccordionExpansionGroup(
      initialExpandedId: requestedSectionId,
      requestedExpandedId: requestedSectionId,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          peopleSectionFold(
            sectionId: BeaconPeopleAccordionSection.notFitting,
            title: l10n.beaconPeopleLensNotFittingHeading,
            rows: sections.notFitting,
            initiallyExpanded: false,
          ),
          if (sections.notFitting.isNotEmpty &&
              sections.participationEnded.isNotEmpty)
            SizedBox(height: tt.rowGap),
          peopleSectionFold(
            sectionId: BeaconPeopleAccordionSection.participationEnded,
            title: l10n.beaconPeopleLensParticipationEndedHeading,
            rows: sections.participationEnded,
            initiallyExpanded: false,
          ),
          if (backupOffers.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              '${l10n.helpOffersBackupGroupTitle} (${backupOffers.length})',
              style: sectionHeaderStyle,
            ),
            SizedBox(height: tt.tightGap),
            Text(
              l10n.helpOffersBackupGroupHint,
              style: TenturaText.bodySmall(tt.textMuted),
            ),
            const SizedBox(height: 8),
            for (var k = 0; k < backupOffers.length; k++) ...[
              if (k != 0) const SizedBox(height: 12),
              focusWrap(
                backupOffers[k].user.id,
                HelpOfferTile(
                  peopleTagsEnabled: peopleTagsEnabled,
                  helpOffer: state.offerOnForwardTrail(
                    backupOffers[k],
                  ),
                  beaconId: beacon.id,
                  beaconAuthor: beacon.author,
                  beaconAuthorId: beacon.author.id,
                  isMine: backupOffers[k].user.id == state.myProfile.id,
                  isAuthorView: state.isAuthorOrSteward,
                  viewerIsAuthor: state.isBeaconMine,
                  showBackupHint: false,
                  onEditRole:
                      !backupOffers[k].isWithdrawn &&
                          (backupOffers[k].user.id == state.myProfile.id ||
                              state.isAuthorOrSteward)
                      ? () async {
                          final offer = backupOffers[k];
                          final next = await HelpOfferRoleLabelDialog.show(
                            context,
                            initialText: offer.roleLabel ?? '',
                          );
                          if (next != null && context.mounted) {
                            await beaconViewCubit.setRoleLabel(
                              offerUserId: offer.user.id,
                              roleLabel: next,
                            );
                          }
                        }
                      : null,
                ),
              ),
            ],
          ],
          if (showWithdrawn) ...[
            const SizedBox(height: 8),
            AccordionExpansionTile(
              framed: false,
              id: BeaconPeopleAccordionSection.withdrawn,
              title: Text(l10n.beaconShowWithdrawn(withdrawn.length)),
              children: [
                for (var j = 0; j < withdrawn.length; j++) ...[
                  if (j != 0) const SizedBox(height: 12),
                  HelpOfferTile(
                    peopleTagsEnabled: peopleTagsEnabled,
                    helpOffer: state.offerOnForwardTrail(
                      withdrawn[j],
                    ),
                    beaconId: beacon.id,
                    beaconAuthor: beacon.author,
                    beaconAuthorId: beacon.author.id,
                    isMine: withdrawn[j].user.id == state.myProfile.id,
                    isAuthorView: state.isAuthorOrSteward,
                    viewerIsAuthor: state.isBeaconMine,
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );

    final acceptedHelperIds = !peopleTagsEnabled
        ? const <String>[]
        : [
            for (final row in sections.activeHelpers)
              if (row.userId != state.myProfile.id)
                ?PeopleTagSuggestionPlacements.acceptedHelpCandidate(
                  viewerIsAuthor: state.isBeaconMine,
                  helperId: row.userId,
                  taggedIds: GetIt.I<PeopleTagsCase>().taggedIds,
                ),
          ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ?offerAcceptedEvent,
        if (peopleTagsEnabled)
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Flexible(
                child: TagFromParticipantsButton(
                  beaconId: beacon.id,
                  isRequest: beacon.isRequest,
                  viewerIsMember: state.isInsideRequest,
                ),
              ),
            ],
          ),
        if (pendingOffers.isNotEmpty ||
            offerFailure != null ||
            showPendingFooter)
          _section(
            id: BeaconPeopleAccordionSection.willingToHelp,
            label: state.isAuthorOrSteward
                ? l10n.requestOffersToReviewSection
                : l10n.beaconPeopleLensWillingToHelpHeading,
            count: offerFailure != null && !state.offersRead.hasValue
                ? null
                : pendingOffers.length,
            attention: state.isAuthorOrSteward && pendingOffers.isNotEmpty,
            revealAll: focusBeyondPreview(pendingOffers),
            rows: [
              for (final row in pendingOffers)
                focusWrap(row.userId, peopleTile(row)),
            ],
            beforeRows: offerFailure == null
                ? null
                : retryNotice(
                    l10n.requestOffersReadFailed,
                    beaconViewCubit.retryPeopleOffers,
                  ),
            afterRows: showPendingFooter
                ? _PendingOffersFooter(
                    canDeclineRemaining: state.canDeclineRemainingOffers,
                    onDeclineRemaining: () => unawaited(
                      beaconViewOfferDeclineRemainingOffers(
                        context,
                        beaconViewCubit,
                      ),
                    ),
                  )
                : null,
          ),
        if (helperRows.isNotEmpty || membershipFailure != null)
          _section(
            id: BeaconPeopleAccordionSection.activeHelpers,
            label: l10n.requestHelpersSection,
            count: membershipFailure != null && !state.membershipRead.hasValue
                ? null
                : helperRows.length,
            revealAll: focusBeyondPreview(helperRows),
            rows: [
              for (final row in helperRows)
                focusWrap(row.userId, peopleTile(row)),
            ],
            beforeRows: membershipFailure == null
                ? null
                : retryNotice(
                    l10n.requestHelpersReadFailed,
                    beaconViewCubit.retryPeopleMembership,
                  ),
          ),
        _section(
          id: _forwardsFoldId,
          label: l10n.labelForwards,
          count: state.forwardsLoaded ? state.forwardRowCount : null,
          trailing: IconButton(
            icon: const Icon(TenturaIcons.graph),
            tooltip: l10n.requestShowInField,
            onPressed: () => context.read<ScreenCubit>().showForwardsGraphFor(
              beacon.id,
              kind: beacon.kind,
            ),
          ),
          beforeRows: forwardNotice,
          rows: state.forwardsLoaded ? forwardRows : const [],
          onExpansionChanged: (open) {
            if (open && state.forwardsLoad == ForwardsLoad.idle) {
              unawaited(beaconViewCubit.loadForwards());
            }
          },
          wrapRows:
              placeholderForwards.any(
                (row) =>
                    row.senderId == viewerId &&
                    row is! OfferedPlaceholderForward,
              )
              ? (content) => PhantomFieldBuilder(builder: (_, _) => content)
              : null,
        ),
        SizedBox(height: tt.rowGap),
        authorCard,
        // The author is offered each helper they accepted, once per helper.
        for (final helperId in acceptedHelperIds)
          TagSuggestionCard(
            event: PeopleTagSuggestionEvent.acceptedHelp(
              '${beacon.id}:$helperId',
            ),
            personIds: [helperId],
            names: sections.activeHelpers
                .firstWhere((row) => row.userId == helperId)
                .profile
                .shownName,
          ),
        if (postOriginRows.isNotEmpty) ...[
          Text(
            l10n.postOriginPeopleSection(postOriginRows.length),
            style: sectionHeaderStyle,
          ),
          SizedBox(height: tt.tightGap),
          for (final row in postOriginRows) ...[
            _ObserverActiveHelperTile(
              peopleTagsEnabled: peopleTagsEnabled,
              row: row,
              viewerId: viewerId,
              onOpenProfile: () =>
                  context.read<ScreenCubit>().showProfile(row.userId),
            ),
            const SizedBox(height: 12),
          ],
        ],
        historyFolds,
      ],
    );
  }
}

class _PlaceholderForwardRow extends StatelessWidget {
  const _PlaceholderForwardRow({
    required this.row,
    required this.beaconId,
    required this.beaconTitle,
    required this.canManage,
    super.key,
  });

  final PlaceholderForward row;
  final String beaconId;
  final String beaconTitle;
  final bool canManage;

  @override
  Widget build(BuildContext context) {
    final row = this.row;
    final l10n = L10n.of(context)!;
    final status = switch (row) {
      PendingPlaceholderForward() => l10n.placeholderForwardPending,
      LapsedPlaceholderForward() => l10n.placeholderForwardLapsed,
      OfferedPlaceholderForward() => l10n.placeholderForwardOffered,
    };
    final label = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          switch (row) {
            OfferedPlaceholderForward() ||
            LapsedPlaceholderForward(isAccount: true) => row.displayName,
            _ => l10n.placeholderForwardName(row.displayName),
          },
        ),
        TenturaStatusText(status, maxLines: null),
      ],
    );
    if (!canManage) return label;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          child: InkWell(
            onTap: () => unawaited(
              showPhantomContextSheet(
                context,
                id: row.phantomId,
                displayName: row.displayName,
                status: status,
                linked: row is OfferedPlaceholderForward,
              ),
            ),
            child: label,
          ),
        ),
        if (row case OfferedPlaceholderForward(:final confirmation?))
          _ForwardNowAction(
            offer: (
              offerId: confirmation.id,
              mergeId: confirmation.mergeId,
              requestId: beaconId,
              requestTitle: beaconTitle,
              name: row.displayName,
              recipientId: null,
            ),
            l10n: l10n,
          ),
      ],
    );
  }
}

class _ForwardNowAction extends StatefulWidget {
  const _ForwardNowAction({required this.offer, required this.l10n});

  final LinkedPersonForwardOffer offer;
  final L10n l10n;

  @override
  State<_ForwardNowAction> createState() => _ForwardNowActionState();
}

class _ForwardNowActionState extends State<_ForwardNowAction> {
  bool _sending = false;

  Future<void> _forward() async {
    if (_sending) return;
    setState(() => _sending = true);
    try {
      await GetIt.I<ForwardCase>().forwardOfferedRequest(widget.offer);
    } on Exception catch (error, stackTrace) {
      if (mounted) {
        showSnackBar(
          context,
          text: widget.l10n.errorGenericAction,
          isError: true,
          error: error,
          stackTrace: stackTrace,
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) => TenturaTextAction(
    label: widget.l10n.linkedPersonForwardNow,
    flushStart: true,
    minInteractive: true,
    onPressed: _sending ? null : _forward,
  );
}

PresenceCubit? _presenceOf(BuildContext context) {
  try {
    return context.read<PresenceCubit>();
  } on ProviderNotFoundException {
    return null;
  }
}

/// Read-only Active helper row for observers (no offer actions / forward path).
class _ObserverActiveHelperTile extends StatelessWidget {
  const _ObserverActiveHelperTile({
    required this.peopleTagsEnabled,
    required this.row,
    required this.viewerId,
    required this.onOpenProfile,
    this.helpType,
  });

  final bool peopleTagsEnabled;
  final BeaconPeopleRow row;
  final String viewerId;
  final VoidCallback onOpenProfile;

  /// The helper's offered capabilities (`help_type` wire), shown as chips.
  final String? helpType;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final name = SelfUserHighlight.displayName(l10n, row.profile, viewerId);
    final nameStyle = SelfUserHighlight.nameStyle(
      theme,
      theme.textTheme.titleSmall,
      SelfUserHighlight.profileIsSelf(row.profile, viewerId),
    );

    final hasPersonMenu =
        peopleTagsEnabled &&
        !SelfUserHighlight.profileIsSelf(row.profile, viewerId);
    final slugs = row.isAuthor
        ? const <String>[]
        : helpOfferTypeSlugs(helpType);
    return PersonMenuGestures(
      enabled: hasPersonMenu,
      personId: row.userId,
      child: TenturaListRow(
        selected: TenturaListDetailSelection.of(context) == row.userId,
        verticalPadding: context.tt.cardPadding.top,
        onTap: onOpenProfile,
        leading: SelfAwareAvatar.medium(
          profile: row.profile,
          showAuthorStar: row.isAuthor,
        ),
        title: Text(
          name,
          style: nameStyle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        supporting: slugs.isEmpty
            ? null
            : Padding(
                padding: EdgeInsets.only(top: context.tt.tightGap),
                child: ForwardCapabilityChips(slugs: slugs),
              ),
        trailing: hasPersonMenu ? PersonMenuButton(personId: row.userId) : null,
      ),
    );
  }
}

/// Under the offers waiting for the author (#268): one line on the shared
/// discussion (accepting someone never opens a private chat) and, after
/// «Enough help», «Decline remaining offers».
class _PendingOffersFooter extends StatelessWidget {
  const _PendingOffersFooter({
    required this.canDeclineRemaining,
    required this.onDeclineRemaining,
  });

  final bool canDeclineRemaining;
  final VoidCallback onDeclineRemaining;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    return Padding(
      padding: EdgeInsets.only(top: tt.tightGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.helpOfferAcceptSharedChatHint,
            style: TenturaText.bodySmall(tt.textMuted),
          ),
          if (canDeclineRemaining)
            TenturaTextAction(
              label: l10n.declineRemainingOffersAction,
              tone: TenturaTone.danger,
              flushStart: true,
              onPressed: onDeclineRemaining,
            ),
        ],
      ),
    );
  }
}
