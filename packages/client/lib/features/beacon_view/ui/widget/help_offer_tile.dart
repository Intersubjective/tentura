import 'package:flutter/material.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/help_offer_admission_action.dart';
import 'package:tentura/domain/entity/help_offer_end.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon/ui/widget/coordination_ui.dart';
import 'package:tentura/ui/presenter/beacon_people_labels.dart';
import 'package:tentura/features/people_tags/ui/widget/person_menu.dart';
import 'package:tentura/ui/widget/self_aware_profile_avatar.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/relative_time.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/util/withdraw_reason_label.dart';
import 'package:tentura/features/capability/ui/widget/forward_capability_chips.dart';
import 'package:tentura/ui/widget/self_user_highlight.dart';
import 'package:tentura/ui/widget/show_more_text.dart';
import 'package:tentura/ui/widget/url_link_annotations.dart';

import '../bloc/beacon_view_state.dart';

// TODO(contract): [HelpOfferState] inProgress / done when backend exposes lifecycle;
// for now only withdrawn is labeled in-row; active helpOffers have no status chip.
// TODO(contract): [HelpOfferType] wire keys vs product enum — map helpType strings when schema aligns.

enum HelpOfferTilePresentation { people, attentionPanel }

/// Compact helpOffer row: technical / minimal; capability help_type as read-only chips.
class HelpOfferTile extends StatelessWidget {
  static String formatTimestamp(
    DateTime when, {
    required DateTime now,
    required L10n l10n,
  }) => relativeOrDate(
    when: when,
    now: now,
    l10n: l10n,
    style: RelativeTimeStyle.ago,
    dayBasis: RelativeDayBasis.calendarWithElapsedCutoff,
  );

  const HelpOfferTile({
    required this.helpOffer,
    required this.beaconId,
    required this.beaconAuthor,
    required this.beaconAuthorId,
    this.isMine = false,
    this.onEdit,
    this.onEditRole,
    this.onWithdraw,
    this.isAuthorView = false,
    this.viewerIsAuthor = false,
    this.onAccept,
    this.onDecline,
    this.onReleaseCommitment,
    this.participant,
    this.showAuthorStar = false,
    this.preapproved = false,
    this.hasHelpOffer = true,
    this.showBackupHint = true,
    this.peopleTagsEnabled = kPeopleTagsEnabled,
    this.isOnline = false,
    this.presentation = HelpOfferTilePresentation.people,
    this.reviewCount = 0,
    this.moreOffersCount = 0,
    this.onReviewAll,
    this.onNextOffer,
    this.decisionNotice,
    this.showDisabledDecisions = false,
    this.showStandby = false,
    this.onKeepStandby,
    super.key,
  });

  /// Offers the person menu ("Add to tag…") on other people's cards; off with
  /// the feature gate.
  final bool peopleTagsEnabled;

  final TimelineHelpOffer helpOffer;
  final String beaconId;
  final Profile beaconAuthor;
  final String beaconAuthorId;
  final bool isMine;
  final VoidCallback? onEdit;
  final VoidCallback? onEditRole;
  final VoidCallback? onWithdraw;
  final bool isAuthorView;

  /// The viewer is the Request's author, not a steward. Provenance copy is
  /// viewer-relative (#496): only the author may read "Forwarded by you" /
  /// "You forwarded this request to them directly" off the author's edge.
  final bool viewerIsAuthor;
  final VoidCallback? onAccept;
  final VoidCallback? onDecline;
  final VoidCallback? onReleaseCommitment;
  final BeaconParticipant? participant;
  final bool showAuthorStar;
  final bool preapproved;
  final bool hasHelpOffer;

  /// Live presence dot on the avatar, also said to screen readers (#533).
  final bool isOnline;

  /// When false, the People "Backup offers" group shows the explainer once
  /// under the header instead of repeating it on every tile.
  final bool showBackupHint;

  final HelpOfferTilePresentation presentation;
  final int reviewCount;
  final int moreOffersCount;
  final VoidCallback? onReviewAll;
  final VoidCallback? onNextOffer;
  final String? decisionNotice;
  final bool showDisabledDecisions;
  final bool showStandby;
  final VoidCallback? onKeepStandby;

  static const double _contentGap = 10;
  static const double _rowGap = 12;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final tt = context.tt;
    final attention = presentation == HelpOfferTilePresentation.attentionPanel;
    final isWithdrawn = helpOffer.isWithdrawn;
    // A declined or ended offer is stored as withdrawn too (status 1). The
    // badge follows the end reason, which a non-author can still read from
    // stake and response after admission fields are stripped (#783). A later
    // active offer (a backup kept as standby, a re-offer) is not declined
    // (#708): that requires the row to still be withdrawn.
    final endKind = helpOffer.endKind;
    final isDeclinedByAuthor =
        isWithdrawn &&
        helpOffer.admissionAction == HelpOfferAdmissionAction.decline;
    final dateShown = isWithdrawn ? helpOffer.updatedAt : helpOffer.createdAt;
    final roomAccess = helpOffer.roomAccess ?? participant?.roomAccess;
    final isAdmitted = roomAccess == RoomAccessBits.admitted;
    final authorSeenAt =
        helpOffer.authorSeenAt != null &&
            !helpOffer.authorSeenAt!.isBefore(helpOffer.createdAt)
        ? helpOffer.authorSeenAt
        : null;
    final showBackupAuthorSeen =
        hasHelpOffer &&
        isMine &&
        !showAuthorStar &&
        !isWithdrawn &&
        !isAdmitted &&
        helpOffer.admissionAction == null;
    // #731: the room row carries the active offer's capabilities too; an
    // admitted helper keeps them when the offer row has none.
    final offeredSlugs = helpOfferTypeSlugs(helpOffer.helpType);
    final helpTypeSlugs = offeredSlugs.isNotEmpty || isWithdrawn
        ? offeredSlugs
        : helpOfferTypeSlugs(participant?.helpType);
    final showHelpTypeChips = helpTypeSlugs.isNotEmpty;
    final showForwardPathButton =
        !isWithdrawn && helpOffer.user.id != beaconAuthorId;
    final participantMeta = participant;
    final nextMove = participantMeta?.nextMoveText?.trim();
    // One timestamp format per card (UI review #205), and no "Updated" line
    // when it would repeat the header time.
    final participantUpdatedAt = participantMeta?.updatedAt.toLocal();
    final participantUpdated =
        participantUpdatedAt == null ||
            participantUpdatedAt
                    .difference(dateShown.toLocal())
                    .inMinutes
                    .abs() <
                1
        ? null
        : '${dateFormatDay(participantUpdatedAt, locale: l10n.localeName)} · '
              '${timeFormatHm(participantUpdatedAt, locale: l10n.localeName)}';
    final stakeParticipationLabel = helpOfferStakeParticipationLabel(
      l10n,
      helpOffer.stakeState,
    );

    final avatarWidget = SelfAwareAvatar.medium(
      profile: helpOffer.user,
      showAuthorStar: showAuthorStar,
      isOnline: isOnline,
      onTap: isMine
          ? null
          : () => context.read<ScreenCubit>().showProfile(helpOffer.user.id),
    );

    final hasPersonMenu =
        peopleTagsEnabled &&
        !isMine &&
        helpOffer.user.id != context.read<ProfileCubit>().state.profile.id;

    final message = ShowMoreText(
      helpOffer.message,
      trimLines: attention ? 4 : kMaxLines,
      style: TenturaText.body(
        attention ? tt.onAttentionContainer : theme.colorScheme.onSurface,
      ),
      colorClickableText: theme.colorScheme.primary,
      annotations: buildUrlAnnotations(linkColor: tt.info),
    );
    Widget surface({required Widget child}) => attention
        ? TenturaTechCard.attention(child: child)
        : TenturaTechCardStatic(
            isOwned: isMine && !isWithdrawn,
            showShadow: !isWithdrawn,
            surfaceOverride: isWithdrawn ? tt.bg : null,
            borderOverride: isWithdrawn ? tt.borderSubtle : null,
            child: child,
          );
    final card = surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (attention && reviewCount > 0) ...[
            Text(
              l10n.requestOfferToReviewEyebrow(reviewCount),
              style: TenturaText.eyebrow(tt.onAttentionContainer),
            ),
            SizedBox(height: tt.rowGap),
          ],
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              avatarWidget,
              const SizedBox(width: _contentGap),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, innerConstraints) {
                    Widget? trailingBadge({int? maxLines = 1}) {
                      final endedOrDeclined =
                          endKind == HelpOfferEndKind.participationEnded ||
                          endKind == HelpOfferEndKind.declined;
                      final label =
                          endedOrDeclined ||
                              endKind == HelpOfferEndKind.withdrew
                          ? helpOfferEndLabel(
                              l10n,
                              endKind,
                              HelpOfferEndLabelSurface.peopleBadge,
                            )
                          : stakeParticipationLabel;
                      if (label == null || label.isEmpty) return null;
                      return TenturaStatusText(
                        label,
                        tone: endKind == HelpOfferEndKind.declined
                            ? TenturaTone.danger
                            : TenturaTone.neutral,
                        maxLines: maxLines,
                      );
                    }

                    final hasTrailingBadge =
                        endKind != HelpOfferEndKind.none ||
                        stakeParticipationLabel != null;

                    final textColumn = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        BlocBuilder<ProfileCubit, ProfileState>(
                          buildWhen: (p, c) => p.profile.id != c.profile.id,
                          builder: (context, state) {
                            final titleSmall = theme.textTheme.titleSmall!;
                            final isSelf = SelfUserHighlight.profileIsSelf(
                              helpOffer.user,
                              state.profile.id,
                            );
                            final name = SelfUserHighlight.displayName(
                              l10n,
                              helpOffer.user,
                              state.profile.id,
                            );
                            return Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              // The dot is colour only (#533).
                              semanticsLabel: isOnline
                                  ? '$name, ${l10n.chatPresenceOnline}'
                                  : null,
                              style: isSelf
                                  ? SelfUserHighlight.nameStyle(
                                      theme,
                                      titleSmall,
                                      true,
                                    )
                                  : titleSmall.copyWith(
                                      color: theme.colorScheme.onSurface,
                                    ),
                            );
                          },
                        ),
                        SizedBox(height: tt.tightGap / 2),
                        if (participantMeta != null) ...[
                          Text(
                            '${beaconPeopleRoleLabel(l10n, participantMeta.role)} · ${beaconPeopleOfferStatusLine(
                              l10n,
                              status: participantMeta.status,
                              endKind: endKind,
                              coordinationResponse: helpOffer.coordinationResponse,
                              admissionAction: helpOffer.admissionAction,
                            )}',
                            style: TenturaText.status(
                              theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          SizedBox(height: tt.tightGap / 2),
                        ] else if (showAuthorStar) ...[
                          Text(
                            beaconPeopleRoleLabel(
                              l10n,
                              BeaconParticipantRoleBits.author,
                            ),
                            style: TenturaText.status(
                              theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          SizedBox(height: tt.tightGap / 2),
                        ],
                        // Relative like the My Work card that opens this
                        // tile; the exact stamp stays one hover away.
                        Tooltip(
                          message:
                              '${dateFormatDay(dateShown.toLocal(), locale: l10n.localeName)} · '
                              '${timeFormatHm(dateShown.toLocal(), locale: l10n.localeName)}',
                          child: TenturaMetaText(
                            '${formatTimestamp(dateShown, now: DateTime.now(), l10n: l10n)}'
                            '${helpOffer.isEdited ? ' · ${l10n.labelEdited}' : ''}',
                          ),
                        ),
                      ],
                    );

                    if (!hasTrailingBadge) return textColumn;

                    const minTextWidth = kMinInteractiveDimension * 3;
                    final sideBySide =
                        innerConstraints.maxWidth >=
                        minTextWidth + tt.rowGap + kMinInteractiveDimension * 4;
                    if (sideBySide) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: textColumn),
                          SizedBox(width: tt.rowGap),
                          trailingBadge()!,
                        ],
                      );
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        textColumn,
                        SizedBox(height: tt.tightGap),
                        trailingBadge(maxLines: null)!,
                      ],
                    );
                  },
                ),
              ),
              if (showForwardPathButton)
                IconButton(
                  icon: const Icon(TenturaIcons.graph),
                  tooltip: l10n.helpOffererForwardPathTooltip,
                  onPressed: () => context
                      .read<ScreenCubit>()
                      .showConstellationForwardTreeFor(
                        beaconId: beaconId,
                        helpOffererId: helpOffer.user.id,
                      ),
                ),
              if (hasPersonMenu) PersonMenuButton(personId: helpOffer.user.id),
            ],
          ),
          if (showHelpTypeChips) ...[
            const SizedBox(height: _rowGap),
            ForwardCapabilityChips(slugs: helpTypeSlugs),
          ],
          if (!showAuthorStar && helpOffer.roleLabel != null) ...[
            const SizedBox(height: _rowGap),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.helpOfferRoleLabelField,
                        style: TenturaText.status(
                          theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        helpOffer.roleLabel!.trim().isEmpty
                            ? l10n.helpOfferRoleLabelPlaceholder
                            : helpOffer.roleLabel!.trim(),
                        style: TenturaText.bodySmall(
                          theme.colorScheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
                if (onEditRole != null)
                  TenturaTextAction(
                    key: TestIds.key(
                      TestIds.helpOfferRoleLabelEdit(helpOffer.user.id),
                    ),
                    label: l10n.helpOfferRoleLabelEditAction,
                    onPressed: onEditRole,
                  ),
              ],
            ),
          ],
          if (isAuthorView &&
              viewerIsAuthor &&
              helpOffer.isDirectAuthorForward) ...[
            const SizedBox(height: _rowGap),
            _DirectForwardChip(label: l10n.helpOfferDirectForwardChip),
          ],
          if (preapproved) ...[
            SizedBox(height: tt.tightGap),
            TenturaStatusText(l10n.forwardPreapproved, maxLines: null),
          ],
          if (helpOffer.offerKind == 1 && !isWithdrawn) ...[
            const SizedBox(height: _rowGap),
            TenturaStatusText(l10n.helpOfferBackupBadge),
            if (showBackupHint) ...[
              SizedBox(height: tt.tightGap),
              Text(
                _backupHintText(
                  l10n: l10n,
                  isMine: isMine,
                  isAdmitted: isAdmitted,
                ),
                style: TenturaText.bodySmall(tt.textMuted),
              ),
            ],
            if (showBackupAuthorSeen) ...[
              SizedBox(height: tt.tightGap),
              _AuthorSeenRow(authorSeenAt: authorSeenAt),
            ],
            if (!attention &&
                isAuthorView &&
                onAccept == null &&
                !isAdmitted) ...[
              SizedBox(height: tt.tightGap),
              Text(
                l10n.helpOfferBackupAuthorNote,
                style: TenturaText.bodySmall(tt.textMuted),
              ),
            ],
          ],
          if (helpOffer.message.isNotEmpty) ...[
            if (!showHelpTypeChips) const SizedBox(height: _rowGap),
            if (showHelpTypeChips) const SizedBox(height: 6),
            if (attention)
              TenturaInsetBox.attention(child: message)
            else
              message,
          ],
          if (nextMove != null && nextMove.isNotEmpty) ...[
            const SizedBox(height: _rowGap),
            Text(
              nextMove,
              style: TenturaText.bodySmall(theme.colorScheme.onSurface),
            ),
          ],
          if (participantUpdated != null) ...[
            const SizedBox(height: 6),
            Text(
              l10n.beaconPeopleParticipantUpdated(participantUpdated),
              style: TenturaText.status(theme.colorScheme.onSurfaceVariant),
            ),
          ],
          if (attention ||
              ((!isWithdrawn || isDeclinedByAuthor) &&
                  !showAuthorStar &&
                  !(helpOffer.isBackup &&
                      !isAdmitted &&
                      !(isMine && helpOffer.admissionAction != null)))) ...[
            SizedBox(height: attention ? tt.rowGap : _rowGap),
            if (!attention) ...[
              const TenturaHairlineDivider(subtle: false),
              const SizedBox(height: 8),
            ],
            _AdmissionFooter(
              l10n: l10n,
              tt: tt,
              isAdmitted: isAdmitted,
              admissionAction: helpOffer.admissionAction,
              isDirectAuthorForward: helpOffer.isDirectAuthorForward,
              viewerIsAuthor: viewerIsAuthor,
              lastDeclineReason: helpOffer.lastDeclineReason,
              lastRemoveReason: helpOffer.lastRemoveReason,
              isAuthorView: isAuthorView,
              isMine: isMine,
              onAccept: onAccept,
              onDecline: onDecline,
              onReleaseCommitment: onReleaseCommitment,
              offerUserId: helpOffer.user.id,
              authorSeenAt: authorSeenAt,
              attention: attention,
              offererName: helpOffer.user.shownName,
              showDisabledDecisions: showDisabledDecisions,
              showStandby: showStandby,
              onKeepStandby: onKeepStandby,
            ),
          ],
          if (attention) ...[
            if (decisionNotice case final notice?)
              Text(
                notice,
                style: TenturaText.bodySmall(tt.onAttentionContainer),
              )
            else if (!showStandby &&
                (onAccept != null || showDisabledDecisions))
              Text(
                l10n.requestOfferAdmissionNote,
                style: TenturaText.bodySmall(tt.onAttentionContainer),
              ),
            if (onReviewAll != null || onNextOffer != null)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Wrap(
                  spacing: tt.rowGap,
                  children: [
                    if (onReviewAll != null)
                      TenturaTextAction(
                        label: l10n.requestOffersMoreReviewAll(moreOffersCount),
                        onPressed: onReviewAll,
                      ),
                    if (onNextOffer != null)
                      TenturaTextAction(
                        label: l10n.requestOfferNext,
                        onPressed: onNextOffer,
                      ),
                  ],
                ),
              ),
          ],
          if (isMine && !isWithdrawn && (onEdit != null || onWithdraw != null))
            Padding(
              padding: EdgeInsets.only(top: tt.tightGap),
              child: Row(
                children: [
                  if (onEdit != null)
                    TenturaTextAction(
                      label: l10n.helpOffersTabActionEdit,
                      onPressed: onEdit,
                    ),
                  if (onEdit != null && onWithdraw != null)
                    const SizedBox(width: 4),
                  if (onWithdraw != null)
                    TenturaTextAction(
                      label: l10n.helpOffersTabActionWithdraw,
                      onPressed: onWithdraw,
                      tone: TenturaTone.neutral,
                    ),
                ],
              ),
            ),
          if (isWithdrawn &&
              withdrawReasonLabel(l10n, helpOffer.withdrawReason) != null) ...[
            const SizedBox(height: 8),
            Text(
              withdrawReasonLabel(l10n, helpOffer.withdrawReason)!,
              style: TenturaText.bodySmall(tt.textMuted),
            ),
          ],
        ],
      ),
    );
    return PersonMenuGestures(
      enabled: hasPersonMenu,
      personId: helpOffer.user.id,
      child: card,
    );
  }
}

String _backupHintText({
  required L10n l10n,
  required bool isMine,
  required bool isAdmitted,
}) {
  if (isAdmitted) {
    return isMine
        ? l10n.helpOfferBackupHintAdmittedMine
        : l10n.helpOfferBackupHintAdmitted;
  }
  return isMine ? l10n.helpOfferBackupHintMine : l10n.helpOfferBackupHint;
}

class _DirectForwardChip extends StatelessWidget {
  const _DirectForwardChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tt = context.tt;
    // Hug the label: in the stretched card column a bare DecoratedBox
    // became a full-width highlight band.
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: theme.colorScheme.secondaryContainer,
          borderRadius: BorderRadius.circular(tt.buttonRadius),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: tt.tightGap,
            vertical: tt.tightGap / 2,
          ),
          child: Text(
            label,
            style: TenturaText.labelSmall(
              theme.colorScheme.onSecondaryContainer,
            ),
          ),
        ),
      ),
    );
  }
}

class _AuthorSeenRow extends StatelessWidget {
  const _AuthorSeenRow({required this.authorSeenAt});

  final DateTime? authorSeenAt;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final seenAt = authorSeenAt?.toLocal();
    final label = seenAt == null
        ? l10n.helpOfferAuthorNotSeenYet
        : l10n.helpOfferAuthorSeen;
    final row = Semantics(
      label: label,
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            seenAt == null ? Icons.done : Icons.done_all,
            size: 12,
            color: seenAt == null ? tt.textMuted : tt.info,
          ),
          SizedBox(width: tt.tightGap),
          Flexible(
            child: Text(label, style: TenturaText.bodySmall(tt.textMuted)),
          ),
        ],
      ),
    );
    if (seenAt == null) return row;
    return Tooltip(
      message: l10n.helpOfferAuthorSeenAtTooltip(
        '${dateFormatDay(seenAt, locale: l10n.localeName)} · '
        '${timeFormatHm(seenAt, locale: l10n.localeName)}',
      ),
      child: row,
    );
  }
}

class _AdmissionFooter extends StatelessWidget {
  const _AdmissionFooter({
    required this.l10n,
    required this.tt,
    required this.isAdmitted,
    required this.admissionAction,
    required this.isDirectAuthorForward,
    required this.viewerIsAuthor,
    required this.lastDeclineReason,
    required this.lastRemoveReason,
    required this.isAuthorView,
    required this.isMine,
    required this.onAccept,
    required this.onDecline,
    required this.offerUserId,
    required this.offererName,
    required this.attention,
    required this.showDisabledDecisions,
    required this.showStandby,
    required this.onKeepStandby,
    this.authorSeenAt,
    this.onReleaseCommitment,
  });

  final L10n l10n;
  final TenturaTokens tt;
  final bool isAdmitted;
  final HelpOfferAdmissionAction? admissionAction;

  /// Live author -> helper forward edge: the same trail the Forwards block
  /// reads (#496). The admission line may only claim a direct forward when
  /// this is true.
  final bool isDirectAuthorForward;
  final bool viewerIsAuthor;
  final DateTime? authorSeenAt;
  final String? lastDeclineReason;
  final String? lastRemoveReason;
  final bool isAuthorView;
  final bool isMine;
  final VoidCallback? onAccept;
  final VoidCallback? onDecline;
  final VoidCallback? onReleaseCommitment;
  final String offerUserId;
  final String offererName;
  final bool attention;
  final bool showDisabledDecisions;
  final bool showStandby;
  final VoidCallback? onKeepStandby;

  @override
  Widget build(BuildContext context) {
    final reason = switch (admissionAction) {
      HelpOfferAdmissionAction.decline => lastDeclineReason?.trim(),
      HelpOfferAdmissionAction.remove => lastRemoveReason?.trim(),
      _ => null,
    };

    // A steward's own offer is their own card first (#496): the management
    // footer would describe the author's forward to "them".
    if (isAuthorView && !isMine) {
      return _AuthorAdmissionFooter(
        l10n: l10n,
        tt: tt,
        isAdmitted: isAdmitted,
        admissionAction: admissionAction,
        isDirectAuthorForward: isDirectAuthorForward,
        viewerIsAuthor: viewerIsAuthor,
        reason: reason,
        onAccept: onAccept,
        onDecline: onDecline,
        onReleaseCommitment: onReleaseCommitment,
        offerUserId: offerUserId,
        offererName: offererName,
        attention: attention,
        showDisabledDecisions: showDisabledDecisions,
        showStandby: showStandby,
        onKeepStandby: onKeepStandby,
      );
    }

    if (isMine) {
      return _CommitterAdmissionFooter(
        l10n: l10n,
        tt: tt,
        isAdmitted: isAdmitted,
        admissionAction: admissionAction,
        isDirectAuthorForward: isDirectAuthorForward,
        reason: reason,
        authorSeenAt: authorSeenAt,
      );
    }

    return Text(
      isAdmitted
          ? (admissionAction == HelpOfferAdmissionAction.autoAdmit
                ? l10n.helpOfferAdmittedAutomaticallyLabel
                : l10n.helpOfferCanReadChat)
          : l10n.helpOffersTabNoAuthorLabelYet,
      style: TenturaText.bodySmall(tt.textMuted),
    );
  }
}

class _AuthorAdmissionFooter extends StatelessWidget {
  const _AuthorAdmissionFooter({
    required this.l10n,
    required this.tt,
    required this.isAdmitted,
    required this.admissionAction,
    required this.isDirectAuthorForward,
    required this.viewerIsAuthor,
    required this.reason,
    required this.onAccept,
    required this.onDecline,
    required this.offerUserId,
    required this.offererName,
    required this.attention,
    required this.showDisabledDecisions,
    required this.showStandby,
    required this.onKeepStandby,
    this.onReleaseCommitment,
  });

  final L10n l10n;
  final TenturaTokens tt;
  final bool isAdmitted;
  final HelpOfferAdmissionAction? admissionAction;
  final bool isDirectAuthorForward;
  final bool viewerIsAuthor;
  final String? reason;
  final VoidCallback? onAccept;
  final VoidCallback? onDecline;
  final VoidCallback? onReleaseCommitment;
  final String offerUserId;
  final String offererName;
  final bool attention;
  final bool showDisabledDecisions;
  final bool showStandby;
  final VoidCallback? onKeepStandby;

  Widget _decisionControl({
    required String identifier,
    required String label,
    required VoidCallback? onPressed,
    required Widget child,
  }) => Semantics(
    identifier: identifier,
    button: true,
    enabled: onPressed != null,
    focusable: onPressed != null,
    label: attention ? '$label: $offererName' : label,
    onTap: onPressed,
    excludeSemantics: true,
    child: child,
  );

  @override
  Widget build(BuildContext context) {
    if (isAdmitted) {
      final isAutomatic =
          admissionAction == null ||
          admissionAction == HelpOfferAdmissionAction.autoAdmit;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isAutomatic
                      ? l10n.helpOfferAdmittedAutomaticallyLabel
                      : l10n.helpOfferAdmittedLabel,
                  style: TenturaText.bodySmall(tt.textMuted),
                ),
                if (isAutomatic) ...[
                  SizedBox(height: tt.tightGap),
                  // Same trail as the Forwards block (#496): never claim a
                  // direct forward the trail does not show, and say whose
                  // forward it was to a steward, whose Forwards differ.
                  Text(
                    switch ((isDirectAuthorForward, viewerIsAuthor)) {
                      (true, true) => l10n.helpOfferAdmittedAutomaticallyHint,
                      (true, false) =>
                        l10n.helpOfferAuthorForwardedDirectlyHint,
                      (false, _) => l10n.helpOfferJoinedViaNetworkHint,
                    },
                    style: TenturaText.bodySmall(tt.textMuted),
                  ),
                ] else ...[
                  SizedBox(height: tt.tightGap),
                  Text(
                    l10n.helpOfferCanReadChat,
                    style: TenturaText.bodySmall(tt.textMuted),
                  ),
                ],
              ],
            ),
          ),
          if (onReleaseCommitment != null) ...[
            SizedBox(width: tt.rowGap),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (onReleaseCommitment != null)
                  TenturaTextAction(
                    key: TestIds.key(TestIds.helpOfferRelease(offerUserId)),
                    semanticsIdentifier: TestIds.helpOfferRelease(offerUserId),
                    label: l10n.helpOfferReleaseCommitment,
                    onPressed: onReleaseCommitment,
                    tone: TenturaTone.neutral,
                  ),
              ],
            ),
          ],
        ],
      );
    }

    final contextText = switch (admissionAction) {
      HelpOfferAdmissionAction.decline
          when reason != null && reason!.isNotEmpty =>
        l10n.helpOfferPreviousDeclineContext(reason!),
      HelpOfferAdmissionAction.remove
          when reason != null && reason!.isNotEmpty =>
        l10n.helpOfferPreviousRemoveContext(reason!),
      _ => null,
    };
    final acceptId = TestIds.helpOfferAccept(offerUserId);
    final declineId = TestIds.helpOfferDecline(offerUserId);
    final acceptLabel = l10n.helpOfferAdmissionAccept;
    final declineLabel = l10n.helpOfferAdmissionDecline;
    final showAccept =
        !showStandby && (onAccept != null || showDisabledDecisions);
    final showDecline = onDecline != null || showDisabledDecisions;
    final decisions = [
      if (showAccept)
        _decisionControl(
          identifier: acceptId,
          label: acceptLabel,
          onPressed: onAccept,
          child: attention
              ? FilledButton(
                  key: TestIds.key(acceptId),
                  onPressed: onAccept,
                  style: TenturaButtonStyles.attention(context),
                  child: Text(acceptLabel),
                )
              : FilledButton.tonalIcon(
                  key: TestIds.key(acceptId),
                  onPressed: onAccept,
                  icon: const Icon(Icons.check),
                  label: Text(acceptLabel),
                ),
        ),
      if (showStandby)
        OutlinedButton(
          onPressed: onKeepStandby,
          child: Text(l10n.helpOfferKeepStandby),
        ),
      if (!attention && showAccept && showDecline) SizedBox(width: tt.rowGap),
      if (showDecline)
        _decisionControl(
          identifier: declineId,
          label: declineLabel,
          onPressed: onDecline,
          child: attention
              ? OutlinedButton(
                  key: TestIds.key(declineId),
                  onPressed: onDecline,
                  child: Text(declineLabel),
                )
              : TextButton(
                  key: TestIds.key(declineId),
                  onPressed: onDecline,
                  style: TextButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error,
                  ),
                  child: Text(declineLabel),
                ),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (contextText != null) ...[
          Text(contextText, style: TenturaText.bodySmall(tt.textMuted)),
          SizedBox(height: tt.tightGap),
        ],
        if (attention)
          Wrap(spacing: tt.rowGap, runSpacing: tt.tightGap, children: decisions)
        else
          Row(children: decisions),
      ],
    );
  }
}

class _CommitterAdmissionFooter extends StatelessWidget {
  const _CommitterAdmissionFooter({
    required this.l10n,
    required this.tt,
    required this.isAdmitted,
    required this.admissionAction,
    required this.isDirectAuthorForward,
    required this.reason,
    this.authorSeenAt,
  });

  final L10n l10n;
  final TenturaTokens tt;
  final bool isAdmitted;
  final HelpOfferAdmissionAction? admissionAction;
  final bool isDirectAuthorForward;
  final String? reason;
  final DateTime? authorSeenAt;

  @override
  Widget build(BuildContext context) {
    if (!isAdmitted && admissionAction == null) {
      return _AuthorSeenRow(authorSeenAt: authorSeenAt);
    }
    final text = switch (admissionAction) {
      HelpOfferAdmissionAction.decline
          when reason != null && reason!.isNotEmpty =>
        l10n.helpOfferDeclinedWithReason(reason!),
      HelpOfferAdmissionAction.remove
          when reason != null && reason!.isNotEmpty =>
        l10n.helpOfferRemovedWithReason(reason!),
      // The admission itself; "Can read this discussion" is the line under
      // it (#362).
      _ =>
        isAdmitted
            ? (admissionAction == HelpOfferAdmissionAction.autoAdmit
                  ? l10n.helpOfferAdmittedAutomaticallyLabel
                  : l10n.helpOfferAdmittedLabel)
            : l10n.helpOffersTabNoAuthorLabelYet,
    };
    final color = switch (admissionAction) {
      HelpOfferAdmissionAction.decline ||
      HelpOfferAdmissionAction.remove => tt.danger,
      _ => tt.textMuted,
    };
    if (isAdmitted && admissionAction == HelpOfferAdmissionAction.autoAdmit) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            text,
            style: TenturaText.bodySmall(color),
          ),
          SizedBox(height: tt.tightGap),
          // The helper's own card speaks to the helper (#496): "You
          // forwarded this request to them" is the author's line.
          Text(
            isDirectAuthorForward
                ? l10n.helpOfferAuthorSentToYouDirectlyHint
                : l10n.helpOfferYouJoinedViaNetworkHint,
            style: TenturaText.bodySmall(tt.textMuted),
          ),
          SizedBox(height: tt.tightGap),
          Text(
            l10n.helpOfferCanReadChat,
            style: TenturaText.bodySmall(tt.textMuted),
          ),
        ],
      );
    }
    if (isAdmitted) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            text,
            style: TenturaText.bodySmall(color),
          ),
          SizedBox(height: tt.tightGap),
          Text(
            l10n.helpOfferCanReadChat,
            style: TenturaText.bodySmall(tt.textMuted),
          ),
        ],
      );
    }
    return Text(
      text,
      style: TenturaText.bodySmall(color),
    );
  }
}
