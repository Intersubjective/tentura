import 'dart:async';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon/ui/widget/beacon_lineage_parent_link.dart';
import 'package:tentura/features/beacon_lobby/ui/widget/beacon_lobby_entry_row.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_trailing_meta_layout.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/util/beacon_lobby_standing.dart';
import 'package:tentura/features/beacon_view/ui/util/beacon_request_modes.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_anchor_status.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_app_bar_title.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_helper_hud_actions.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_hud_action_button.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_hud_sections.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_my_invite_banner.dart';
import 'package:tentura/features/beacon_view/ui/dialog/beacon_view_offer_help_flow.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_app_bar_overflow.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_forward_overflow.dart';
import 'package:tentura/features/beacon_view/ui/widget/closed_request_banner.dart';
import 'package:tentura/features/beacon_view/ui/widget/closure_help_path_block.dart';
import 'package:tentura/features/beacon_view/ui/widget/declined_offer_notice.dart';
import 'package:tentura/features/beacon_view/ui/widget/request_access_reason_banner.dart';
import 'package:tentura/features/closure/domain/entity/closure_member.dart';
import 'package:tentura/features/closure/ui/widget/closure_result_card.dart';
import 'package:tentura/features/inbox/domain/entity/inbox_provenance.dart';
import 'package:tentura/features/inbox/domain/enum.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/snack_bar_clearance.dart';
import 'package:tentura/ui/widget/beacon_image_gallery.dart';
import 'package:tentura/ui/widget/tentura_selection_area.dart';
import 'package:tentura/ui/widget/url_link_annotations.dart';

/// Showcase face of the Request (#159, #104): for people who are not inside
/// yet. Content first (cover, title, who asks, how it reached you, the
/// pitch), with actions inline on wide screens and pinned on narrow screens.
/// No Now / Chat / People tabs: those come with the HUD once let in.
class BeaconShowcaseSurface extends StatelessWidget {
  const BeaconShowcaseSurface({
    required this.beaconViewCubit,
    required this.screenCubit,
    this.isPreview = false,
    this.showQuestionsEntry = true,
    this.titleInToolbar = false,
    this.lifecycleInAppBar = false,
    super.key,
  });

  final BeaconViewCubit beaconViewCubit;
  final ScreenCubit screenCubit;

  /// False beside the Questions pane, which replaces the card.
  final bool showQuestionsEntry;

  /// On a wide window the toolbar names the Request; the gist comes before
  /// the photos then, as in a member's Overview.
  final bool titleInToolbar;

  /// Lifecycle pill is in the top app bar (compact outsider view).
  final bool lifecycleInAppBar;

  /// The author previewing their own showcase: actions are inert.
  final bool isPreview;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<BeaconViewCubit, BeaconViewState>(
      bloc: beaconViewCubit,
      builder: (context, state) {
        final tt = context.tt;
        final beacon = state.beacon;
        final lineageParent = beacon.lineageParentBeaconId;
        final inlineActions = context.windowClass == WindowClass.expanded;
        final team = beaconShowcaseTeamFromState(state);
        final offerPending =
            !isPreview &&
            state.isRoomAdmissionBlocked &&
            !state.coordinationDeniesRoomAdmission;
        final actions = _ShowcaseBottomPanel(
          state: state,
          beaconViewCubit: beaconViewCubit,
          isPreview: isPreview,
          offerPending: offerPending,
          inline: inlineActions,
        );
        final scroll = SingleChildScrollView(
          padding: EdgeInsetsDirectional.fromSTEB(
            tt.screenHPadding,
            tt.rowGap,
            tt.screenHPadding,
            tt.sectionGap,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (lineageParent != null && lineageParent.isNotEmpty)
                BeaconLineageParentLink(parentBeaconId: lineageParent),
              ClosedRequestBanner(beacon: beacon),
              if (beacon.status == BeaconStatus.closed)
                ClosureHelpPathBlock(
                  beaconId: beacon.id,
                  admittedHelpers: state.admittedHelpersLoaded
                      ? state.admittedHelperRoster
                      : beacon.admittedHelperUsers,
                ),
              // #758: a helper who withdrew or was removed is no longer
              // a member, so a closed Request shows them the showcase;
              // their result card lives here. The card renders nothing
              // when the server has no result for them.
              if (beacon.status == BeaconStatus.closed &&
                  !state.isBeaconMine &&
                  state.viewerOfferedHelp)
                Padding(
                  padding: EdgeInsets.only(bottom: tt.cardGap),
                  child: ClosureResultCard(
                    beaconId: beacon.id,
                    viewerId: state.myProfile.id,
                    author: ClosureMember(
                      id: beacon.author.id,
                      displayName: beacon.author.shownName,
                    ),
                  ),
                ),
              BeaconDetailHeader(
                beacon: beacon,
                phaseStatus: beaconViewStatusSlots(
                  L10n.of(context)!,
                  state,
                ).presentation,
                titleInToolbar: titleInToolbar,
                lifecycleInAppBar: lifecycleInAppBar,
                showAuthor: true,
                onAuthorTap: isPreview
                    ? null
                    : () => screenCubit.showProfile(beacon.author.id),
              ),
              _ViaLine(
                provenance: state.forwardProvenance.withoutViewer(
                  state.myProfile.id,
                ),
              ),
              RequestAccessReasonBanner(
                beacon: beacon,
              ),
              if (beacon.description.trim().isNotEmpty) ...[
                SizedBox(height: tt.rowGap),
                BeaconHudEssenceSection(
                  beacon: beacon,
                  descriptionBody: BeaconShowcaseDescription(
                    text: beacon.description,
                  ),
                ),
              ],
              if (titleInToolbar && beacon.hasPicture) ...[
                SizedBox(height: tt.cardGap),
                BeaconImageGallery(beacon: beacon, collage: true),
              ],
              SizedBox(height: tt.rowGap),
              BeaconShowcaseTeamStrip(
                team: team,
                finished: beacon.status.isFinished,
                suppressEmptyCaption: false,
                onTap: team.isEmpty
                    ? null
                    : () => unawaited(
                        showBeaconShowcaseTeamSheet(
                          context,
                          team: team,
                          onOpenProfile: isPreview
                              ? null
                              : screenCubit.showProfile,
                          finished: beacon.status.isFinished,
                        ),
                      ),
              ),
              // Request Questions (#526, D1): ask the author before
              // offering help. Shown only when the server policy lets
              // this viewer read it (never to discovery-only readers).
              if (beacon.isRequest && !isPreview && showQuestionsEntry)
                BeaconLobbyEntryRow(
                  beaconId: beacon.id,
                  isAuthor: state.isBeaconMine,
                  standing: beaconLobbyStanding(state),
                  prominent: true,
                ),
              TenturaAnimatedHeight(
                child: switch (state.myDeclinedHelpOffer) {
                  final declined? => Padding(
                    padding: EdgeInsets.only(top: tt.cardGap),
                    child: DeclinedOfferNotice(
                      reason: declined.lastDeclineReason,
                      canOfferAgain:
                          beacon.status.isOpenFamily &&
                          beacon.allowsNewHelpOfferAsNonAuthor,
                    ),
                  ),
                  null => const SizedBox.shrink(),
                },
              ),
              if (inlineActions) ...[
                SizedBox(height: tt.sectionGap),
                actions,
              ],
            ],
          ),
        );
        if (inlineActions) return scroll;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: scroll),
            // Notice bars float above the pinned actions (#406, #605).
            SnackBarClearance(child: actions),
          ],
        );
      },
    );
  }
}

/// "↪ via Ivan: «you're good with carpentry»" — how the Request reached the
/// viewer, the social reason to care.
class _ViaLine extends StatelessWidget {
  const _ViaLine({required this.provenance});

  final InboxProvenance provenance;

  @override
  Widget build(BuildContext context) {
    if (provenance.senders.isEmpty) return const SizedBox.shrink();
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final first = provenance.senders.first.displayName.trim();
    if (first.isEmpty) return const SizedBox.shrink();
    final more = provenance.totalDistinctSenders - 1;
    final via = more > 0
        ? l10n.beaconShowcaseViaMore(first, more)
        : l10n.beaconShowcaseVia(first);
    final note = provenance.senders.first.notePreview.trim().isNotEmpty
        ? provenance.senders.first.notePreview.trim()
        : provenance.strongestNotePreview.trim();
    return Padding(
      padding: EdgeInsets.only(top: tt.tightGap),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.subdirectory_arrow_right, size: 16, color: tt.textMuted),
          SizedBox(width: tt.tightGap),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: via,
                    style: TenturaText.bodySmall(tt.textMuted),
                  ),
                  if (note.isNotEmpty)
                    TextSpan(
                      text: ': «$note»',
                      style: TenturaText.bodySmall(tt.text),
                    ),
                ],
              ),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

/// Description with a "Read more" fold once it runs past [collapsedLines].
class BeaconShowcaseDescription extends StatefulWidget {
  const BeaconShowcaseDescription({
    required this.text,
    this.collapsedLines = 6,
    super.key,
  });

  final String text;
  final int collapsedLines;

  @override
  State<BeaconShowcaseDescription> createState() =>
      _BeaconShowcaseDescriptionState();
}

class _BeaconShowcaseDescriptionState extends State<BeaconShowcaseDescription> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final text = widget.text.trim();
    if (text.isEmpty) return const SizedBox.shrink();
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final style = TenturaText.body(tt.text);
    final span = buildRoomMessageAnnotatedBodySpan(
      data: text,
      textStyle: style,
      annotations: buildUrlAnnotations(linkColor: tt.info),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: span,
          maxLines: widget.collapsedLines,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: constraints.maxWidth);
        final overflows = painter.didExceedMaxLines;
        painter.dispose();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TenturaSelectionArea(
              child: Text.rich(
                span,
                maxLines: _expanded ? null : widget.collapsedLines,
                overflow: _expanded ? null : TextOverflow.ellipsis,
              ),
            ),
            if (overflows || _expanded)
              TextButton(
                onPressed: () => setState(() => _expanded = !_expanded),
                child: Text(
                  _expanded
                      ? l10n.beaconShowcaseShowLess
                      : l10n.beaconShowcaseReadMore,
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Showcase actions: "In on it" strip, then the one big action and the
/// secondary row.
class _ShowcaseBottomPanel extends StatelessWidget {
  const _ShowcaseBottomPanel({
    required this.state,
    required this.beaconViewCubit,
    required this.isPreview,
    required this.offerPending,
    required this.inline,
  });

  final BeaconViewState state;
  final BeaconViewCubit beaconViewCubit;
  final bool isPreview;
  final bool offerPending;
  final bool inline;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final beacon = state.beacon;

    VoidCallback? live(VoidCallback? action) => isPreview ? null : action;

    final actions = isPreview
        ? _previewActions(l10n)
        : buildBeaconHelperHudActions(
            l10n: l10n,
            state: state,
            onOfferHelp: () => unawaited(
              beaconViewRunOfferHelpDialog(
                context,
                beaconViewCubit,
                l10n,
              ),
            ),
            onEditHelpOffer: () => unawaited(
              beaconViewRunOfferHelpDialog(
                context,
                beaconViewCubit,
                l10n,
                edit: true,
              ),
            ),
            onWatch: () => unawaited(beaconViewCubit.moveToWatching()),
            onStopWatching: () => unawaited(beaconViewCubit.stopWatching()),
          ).primary;
    final primary = actions.where((a) => a.filled).toList();
    final secondary = [
      ...actions.where((a) => !a.filled),
      if (!state.isBeaconMine && beacon.viewerCanForward)
        BeaconHudActionSpec(
          icon: Icons.send,
          label: l10n.labelForward,
          filled: false,
          onPressed: live(
            () => unawaited(
              beaconViewOpenForwardThenMaybeNudgeOfferHelp(
                context,
                beaconViewCubit,
                l10n,
              ),
            ),
          ),
        ),
    ];
    // Closed or cancelled: the team is past tense and an unanswered offer is
    // no longer "with the author" (#686).
    final finished = beacon.status.isFinished;
    final declined = beaconShowcaseDeclinedText(l10n, state);
    final offerQuote = offerPending
        ? beaconShowcaseOfferQuoteText(l10n, state)
        : null;
    // #527: Withdraw sits under the waiting offer, not only in More actions.
    final canWithdraw = !isPreview && beaconShowcaseShowsWithdraw(state);
    final offerNext = offerPending
        ? beaconShowcaseOfferNextText(l10n, state, canWithdraw: canWithdraw)
        : null;
    // In its final check a non-member has nothing to do here: Offer help and
    // Forward are gone, and this line says why (#733).
    final inFinalCheck =
        !isPreview &&
        beacon.status == BeaconStatus.reviewOpen &&
        primary.isEmpty;

    final wide = context.windowClass != WindowClass.compact;
    final ordinaryActions = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (primary.isNotEmpty) ...[
          SizedBox(height: tt.rowGap),
          for (final a in primary)
            Align(
              // Full width on a phone only; wider, the label sizes it.
              alignment: AlignmentDirectional.centerStart,
              child: SizedBox(
                width: wide ? null : double.infinity,
                child: BeaconHudActionButton(
                  icon: a.icon,
                  label: a.label,
                  onPressed: a.onPressed,
                  filled: true,
                ),
              ),
            ),
        ],
        if (secondary.isNotEmpty) ...[
          SizedBox(height: tt.tightGap),
          Row(
            children: [
              for (var i = 0; i < secondary.length; i++) ...[
                if (i > 0) SizedBox(width: tt.rowGap),
                Flexible(
                  fit: wide ? FlexFit.loose : FlexFit.tight,
                  child: TenturaTextAction(
                    icon: Icon(secondary[i].icon),
                    label: secondary[i].label,
                    onPressed: secondary[i].onPressed,
                    minInteractive: true,
                    flushStart: wide && i == 0,
                  ),
                ),
              ],
            ],
          ),
        ],
      ],
    );
    final content = Padding(
      padding: EdgeInsetsDirectional.symmetric(
        // Inline the panel is a card, inset like the cards above it; pinned
        // to the bottom it keeps the screen gutter.
        horizontal: inline ? tt.cardPadding.horizontal / 2 : tt.screenHPadding,
        vertical: tt.rowGap,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!isPreview && declined != null) ...[
            SizedBox(height: tt.tightGap),
            Text(
              declined,
              key: const Key('beaconShowcaseDeclined'),
              style: TenturaText.bodySmall(tt.textMuted),
            ),
          ],
          if (offerPending) ...[
            SizedBox(height: tt.tightGap),
            Text(
              beaconShowcaseOfferPendingText(l10n, state),
              key: const Key('beaconShowcaseOfferPending'),
              style: TenturaText.bodySmall(
                finished ? tt.textMuted : tt.info,
              ),
            ),
            // #527: what happens next stays on the page (the receipt
            // snack is gone in seconds).
            if (offerNext != null)
              Text(
                offerNext,
                key: const Key('beaconShowcaseOfferNext'),
                style: TenturaText.bodySmall(tt.textMuted),
              ),
            // #527: the helper's own words, so the page shows what they
            // offered while it waits.
            if (offerQuote != null) _OfferQuote(text: offerQuote),
            if (canWithdraw)
              TenturaTextAction(
                key: const Key('beaconShowcaseWithdrawOffer'),
                label: l10n.beaconShowcaseWithdrawOffer,
                flushStart: true,
                minInteractive: true,
                onPressed: () => unawaited(
                  beaconViewRunWithdrawHelpOfferDialog(
                    context,
                    beaconViewCubit,
                    l10n,
                  ),
                ),
              ),
          ],
          if (inFinalCheck) ...[
            SizedBox(height: tt.rowGap),
            Text(
              l10n.beaconShowcaseFinalCheckNotice,
              key: const Key('beaconShowcaseFinalCheckNotice'),
              style: TenturaText.bodySmall(tt.textMuted),
            ),
          ],
          if (isPreview)
            ordinaryActions
          else
            BeaconMyInviteBanner(
              key: ValueKey('BeaconMyInviteBanner.${beacon.id}'),
              beaconId: beacon.id,
              onAnswered: beaconViewCubit.refreshAfterInviteAnswer,
              whenNoInvite: ordinaryActions,
            ),
        ],
      ),
    );
    return inline
        ? TenturaTechCardStatic(padding: EdgeInsets.zero, child: content)
        : DecoratedBox(
            decoration: BoxDecoration(
              color: tt.card,
              border: Border(top: BorderSide(color: tt.borderSubtle)),
            ),
            child: SafeArea(top: false, child: content),
          );
  }

  /// What an outsider would be offered, shown inert to the previewing author.
  List<BeaconHudActionSpec> _previewActions(L10n l10n) => [
    if (state.beacon.allowsNewHelpOfferAsNonAuthor)
      BeaconHudActionSpec(
        icon: Icons.volunteer_activism_outlined,
        label: l10n.labelOfferHelp,
        onPressed: null,
        filled: true,
      ),
    BeaconHudActionSpec(
      icon: Icons.visibility_outlined,
      label: l10n.beaconHeaderWatch,
      onPressed: null,
      filled: false,
    ),
  ];
}

/// The line under the team for someone whose offer is waiting: with the
/// author, by name (#527), while the Request runs; once it is closed or
/// cancelled, that it ended before the offer was answered (or, for a backup
/// offer, needed).
String beaconShowcaseOfferPendingText(L10n l10n, BeaconViewState state) {
  final isBackup = state.myActiveHelpOffer?.offerKind == 1;
  final authorName = state.beacon.author.shownName.trim();
  return switch (state.beacon.status) {
    BeaconStatus.cancelled => l10n.beaconShowcaseOfferUnansweredCancelled,
    BeaconStatus.closed when isBackup =>
      l10n.beaconShowcaseBackupOfferUnneededClosed,
    BeaconStatus.closed => l10n.beaconShowcaseOfferUnansweredClosed,
    _ when isBackup && authorName.isNotEmpty =>
      l10n.beaconShowcaseBackupOfferSentTo(authorName),
    _ when isBackup => l10n.beaconShowcaseBackupOfferSent,
    _ when authorName.isNotEmpty => l10n.beaconShowcaseOfferSentTo(authorName),
    _ => l10n.beaconShowcaseOfferSent,
  };
}

/// #527: the muted line under [beaconShowcaseOfferPendingText] saying what
/// happens next, while the Request runs; null once it is closed or
/// cancelled. A backup offer may be needed rather than answered, as its
/// receipt says. Withdraw is mentioned only when the button is shown.
String? beaconShowcaseOfferNextText(
  L10n l10n,
  BeaconViewState state, {
  required bool canWithdraw,
}) {
  if (state.beacon.status.isFinished) return null;
  final isBackup = state.myActiveHelpOffer?.offerKind == 1;
  return switch ((isBackup, canWithdraw)) {
    (true, true) => l10n.beaconShowcaseBackupOfferNextWithdraw,
    (true, false) => l10n.beaconShowcaseBackupOfferNext,
    (false, true) => l10n.beaconShowcaseOfferNextWithdraw,
    (false, false) => l10n.beaconShowcaseOfferNext,
  };
}

/// #527: the viewer's own offer, two lines at most; when it is longer, a tap
/// shows all of it and another tap folds it again.
class _OfferQuote extends StatefulWidget {
  const _OfferQuote({required this.text});

  final String text;

  @override
  State<_OfferQuote> createState() => _OfferQuoteState();
}

class _OfferQuoteState extends State<_OfferQuote> {
  static const _foldedLines = 2;

  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final style = TenturaText.bodySmall(
      context.tt.textMuted,
    ).copyWith(fontStyle: FontStyle.italic);
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(
            text: widget.text,
            style: DefaultTextStyle.of(context).style.merge(style),
          ),
          maxLines: _foldedLines,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: constraints.maxWidth);
        final overflows = painter.didExceedMaxLines;
        painter.dispose();
        final quote = Text(
          widget.text,
          key: const Key('beaconShowcaseOfferPendingMessage'),
          maxLines: _expanded ? null : _foldedLines,
          overflow: _expanded ? null : TextOverflow.ellipsis,
          style: style,
        );
        if (!overflows) return quote;
        // Unfolded, a very long offer scrolls inside a short box so the
        // bottom panel stays compact on a phone.
        return InkWell(
          key: const Key('beaconShowcaseOfferPendingMessageToggle'),
          onTap: () => setState(() => _expanded = !_expanded),
          child: _expanded
              ? ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height / 5,
                  ),
                  child: SingleChildScrollView(child: quote),
                )
              : quote,
        );
      },
    );
  }
}

/// #527: the viewer's own offer text, quoted, under the waiting line; null
/// when the offer has no text.
String? beaconShowcaseOfferQuoteText(L10n l10n, BeaconViewState state) {
  final text = state.myActiveHelpOffer?.message.trim() ?? '';
  return text.isEmpty ? null : l10n.beaconShowcaseOfferQuote(text);
}

/// #725: the viewer said they can't make it (their inbox row for this
/// Request is declined), so the page says so above Offer help, which still
/// lets them change their mind. Null when there is nothing to say: the
/// author, an active offer of theirs, or a finished Request. In its final
/// check there is no Offer help, so the line keeps only the fact (#733).
String? beaconShowcaseDeclinedText(L10n l10n, BeaconViewState state) {
  if (state.inboxStatus != InboxItemStatus.rejected) return null;
  if (state.isBeaconMine || state.myActiveHelpOffer != null) return null;
  final status = state.beacon.status;
  if (status.isFinished) return null;
  if (status == BeaconStatus.reviewOpen) {
    return l10n.beaconShowcaseDeclinedFinalCheck;
  }
  return l10n.beaconShowcaseDeclined;
}

/// "IN ON IT (IV)(OL)(+2)" with a caption naming the people the viewer
/// knows.
class BeaconShowcaseTeamStrip extends StatelessWidget {
  const BeaconShowcaseTeamStrip({
    required this.team,
    this.onTap,
    this.maxFaces = 5,
    this.finished = false,
    this.suppressEmptyCaption = false,
    super.key,
  });

  final BeaconShowcaseTeam team;
  final VoidCallback? onTap;
  final int maxFaces;

  /// The Request is closed or cancelled: the strip speaks in the past tense.
  final bool finished;

  /// Hides «Nobody yet…» when the viewer already has a pending offer (#1113).
  final bool suppressEmptyCaption;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final faces = team.visible.take(maxFaces).toList();
    final extra = team.total - faces.length;
    final caption = beaconShowcaseTeamCaption(
      l10n,
      team,
      finished: finished,
      suppressEmptyInvite: suppressEmptyCaption,
    );

    return TenturaListRow(
      inset: TenturaListRowInset.none,
      onTap: onTap,
      title: Text(
        finished
            ? l10n.beaconShowcaseTeamLabelClosed
            : l10n.beaconShowcaseTeamLabel,
        style: TenturaText.titleSmall(tt.text),
      ),
      subtitle: caption.isEmpty
          ? null
          : Text(
              caption,
              style: TenturaText.bodySmall(
                team.acquaintances.isNotEmpty ? tt.text : tt.textMuted,
              ),
            ),
      trailing: team.isEmpty
          ? null
          : TenturaAvatarStack(
              profiles: faces,
              max: maxFaces,
              overflowCount: extra,
            ),
    );
  }
}

/// Caption under the strip: known people by name first, else a head count,
/// else an invitation to be first — in the past tense once [finished].
String beaconShowcaseTeamCaption(
  L10n l10n,
  BeaconShowcaseTeam team, {
  bool finished = false,
  bool suppressEmptyInvite = false,
}) {
  if (team.isEmpty) {
    if (!finished && suppressEmptyInvite) return '';
    return finished
        ? l10n.beaconShowcaseTeamEmptyClosed
        : l10n.requestHelpersBeFirst;
  }
  final known = team.acquaintances;
  if (known.isEmpty) {
    return finished
        ? l10n.beaconShowcaseTeamNoAcquaintancesClosed(team.total)
        : l10n.beaconShowcaseTeamNoAcquaintances(team.total);
  }
  const named = 2;
  final names = known.take(named).map((p) => p.shownName).join(', ');
  final rest = known.length - named;
  return rest > 0
      ? l10n.beaconShowcaseAcquaintancesMore(names, rest)
      : l10n.beaconShowcaseAcquaintances(names);
}

/// The full team list behind the strip: acquaintances first and marked.
Future<void> showBeaconShowcaseTeamSheet(
  BuildContext context, {
  required BeaconShowcaseTeam team,
  ValueChanged<String>? onOpenProfile,
  bool finished = false,
}) {
  final l10n = L10n.of(context)!;
  final known = {for (final p in team.acquaintances) p.id};
  return showTenturaAdaptiveSheet<void>(
    context: context,
    builder: (ctx) {
      final tt = ctx.tt;
      return SafeArea(
        child: TenturaSheetBody(
          padding: EdgeInsets.only(bottom: tt.rowGap),
          header: TenturaSheetHeader(
            title: finished
                ? l10n.beaconShowcaseTeamSheetTitleClosed
                : l10n.beaconShowcaseTeamSheetTitle,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final p in team.visible)
                ListTile(
                  leading: TenturaAvatar(
                    profile: p,
                    sizeBucket: TenturaAvatarSize.small,
                  ),
                  title: Text(p.shownName),
                  subtitle: known.contains(p.id)
                      ? Text(l10n.beaconShowcaseAcquaintanceTag)
                      : null,
                  onTap: onOpenProfile == null
                      ? null
                      : () {
                          Navigator.of(ctx).pop();
                          onOpenProfile(p.id);
                        },
                ),
              if (team.hiddenCount > 0)
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: tt.screenHPadding,
                    vertical: tt.rowGap,
                  ),
                  child: Text(
                    l10n.beaconShowcaseTeamHidden(team.hiddenCount),
                    style: TenturaText.bodySmall(tt.textMuted),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}
