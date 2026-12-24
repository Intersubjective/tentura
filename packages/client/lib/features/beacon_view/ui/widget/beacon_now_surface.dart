import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/coordination_item.dart';
import 'package:tentura/domain/entity/help_offer_end.dart';
import 'package:tentura/features/beacon/ui/widget/beacon_lineage_parent_link.dart';
import 'package:tentura/features/beacon_lobby/ui/widget/beacon_lobby_entry_row.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/beacon_hierarchy_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/room_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/thread_host_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/beacon_hierarchy_state.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_child_requests_section.dart';
import 'package:tentura/features/beacon_threads/ui/widget/beacon_hierarchy_parent_link.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_operational_header_card.dart';
import 'package:tentura/features/beacon_view/ui/dialog/beacon_view_offer_help_flow.dart';
import '../dialog/help_offer_admission_reason_dialog.dart';
import 'help_offer_tile.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_app_bar_overflow.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_app_bar_title.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_forward_overflow.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_current_line_sheet.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_pinned_facts_sheet.dart';
import 'package:tentura/features/beacon_view/ui/widget/declined_offer_notice.dart';
import 'package:tentura/features/beacon_view/ui/presenter/beacon_hud_author_action.dart';
import 'package:tentura/features/beacon_plan/ui/bloc/plan_cubit.dart';
import 'package:tentura/features/beacon_plan/ui/util/plan_presenter.dart';
import 'package:tentura/features/beacon_plan/ui/widget/plan_boundary_ticker.dart';
import 'package:tentura/features/beacon_plan/ui/widget/plan_step_sheet.dart';
import 'package:tentura/features/beacon_view/ui/util/beacon_closure_readiness.dart';
import 'package:tentura/features/beacon_view/ui/util/beacon_lobby_standing.dart';
import 'package:tentura/features/beacon_view/ui/util/beacon_plan_people.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_hud_pinned_block.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_hud_plan_rows.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_hud_sections.dart';
import 'package:tentura/features/inbox/domain/enum.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/linear_pi_active.dart';

import 'package:tentura/ui/beacon/beacon_surface.dart';

/// NOW surface: operational header, state, actions, and child request cards.
class BeaconNowSurface extends StatefulWidget {
  const BeaconNowSurface({
    required this.beaconViewCubit,
    required this.screenCubit,
    required this.beaconState,
    required this.onSurfaceSelected,
    required this.onActivatePeopleTabAttention,
    required this.onFocusCoordinationItem,
    required this.onOpenGeneralThread,
    this.onPlanCantMakeChat,
    this.header,
    super.key,
  });

  final BeaconViewCubit beaconViewCubit;
  final ScreenCubit screenCubit;
  final BeaconViewState beaconState;
  final ValueChanged<BeaconSurface> onSurfaceSelected;
  final VoidCallback onActivatePeopleTabAttention;
  final void Function(CoordinationItem item) onFocusCoordinationItem;
  final VoidCallback onOpenGeneralThread;

  /// «Не успеваю → написать в обсуждении».
  final PlanCantMakeChatCallback? onPlanCantMakeChat;

  /// Single pane: the full Request header, scrolled away with Overview only
  /// so the tabs stay pinned under the toolbar.
  final BeaconDetailHeader? header;

  @override
  State<BeaconNowSurface> createState() => _BeaconNowSurfaceState();
}

class _BeaconNowSurfaceState extends State<BeaconNowSurface> {
  final _subrequestsKey = GlobalKey();
  TimelineHelpOffer? _reviewedOffer;

  BeaconViewCubit get beaconViewCubit => widget.beaconViewCubit;
  ScreenCubit get screenCubit => widget.screenCubit;
  ValueChanged<BeaconSurface> get onSurfaceSelected => widget.onSurfaceSelected;
  VoidCallback get onActivatePeopleTabAttention =>
      widget.onActivatePeopleTabAttention;
  void Function(CoordinationItem item) get onFocusCoordinationItem =>
      widget.onFocusCoordinationItem;
  VoidCallback get onOpenGeneralThread => widget.onOpenGeneralThread;

  @override
  void initState() {
    super.initState();
    _prefetchForwards();
  }

  @override
  void didUpdateWidget(BeaconNowSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.beaconViewCubit != widget.beaconViewCubit) {
      _reviewedOffer = null;
    }
    if (!oldWidget.beaconState.canPrefetchOverviewForwards ||
        oldWidget.beaconViewCubit != beaconViewCubit) {
      _prefetchForwards();
    }
  }

  void _prefetchForwards() {
    if (!widget.beaconState.canPrefetchOverviewForwards) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(beaconViewCubit.prefetchForwards());
    });
  }

  void _scrollTo(GlobalKey key) {
    final ctx = key.currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  VoidCallback? _editStepAction(BuildContext context, BeaconViewState state) =>
      state.canCoordinateInBeaconRoom
      ? () => unawaited(
          showBeaconCurrentLineSheet(
            context,
            beaconId: state.beacon.id,
            initialText: state.beaconRoomCue?.currentLine ?? '',
            baseRevision: state.beaconRoomCue?.currentLineRevision ?? 0,
            onSaved: (saved) => unawaited(
              beaconViewCubit.refreshBeaconRoomCue(
                savedCurrentLine: saved.currentLine,
                savedRevision: saved.currentLineRevision,
              ),
            ),
            // Someone changed it meanwhile: show theirs at once.
            onStale: (newer) => unawaited(
              beaconViewCubit.refreshBeaconRoomCue(
                savedCurrentLine: newer.currentLine,
                savedRevision: newer.currentRevision,
              ),
            ),
          ),
        )
      : null;

  /// Builds the pinned block with the plan when the viewer is inside the
  /// Request and the plan is on; the ticker moves it by the clock.
  Widget _withPlan(
    BuildContext context,
    BeaconViewState state,
    Widget Function(BeaconHudPlanData? plan) build,
  ) {
    final planCubit = context.read<PlanCubit?>();
    if (planCubit == null || state.isRoomAdmissionBlocked) {
      return build(null);
    }
    return BlocBuilder<PlanCubit, PlanState>(
      bloc: planCubit,
      builder: (context, planState) {
        final plan = planState.plan;
        if (plan == null) return build(null);
        final people = PlanPeople(
          admitted: beaconPlanAdmittedPeople(state),
          names: plan.names,
        );
        return PlanBoundaryTicker(
          plan: plan,
          builder: (context, now) => build(
            BeaconHudPlanData(
              plan: plan,
              viewerId: planState.viewerId,
              now: now,
              people: people,
              busyStepIds: planState.busyStepIds,
              onToggleDone: plan.tickable
                  ? (id) => unawaited(planCubit.toggleDone(id))
                  : null,
              onAck: () => unawaited(planCubit.ack()),
              onCantMake: plan.tickable
                  ? (step) => unawaited(
                      showPlanCantMakeSheet(
                        context,
                        cubit: planCubit,
                        step: step,
                        people: people,
                        onOpenDiscussion: onOpenGeneralThread,
                        onCantMakeChat: widget.onPlanCantMakeChat,
                      ),
                    )
                  : null,
              onOpenStep: (id) => unawaited(
                showPlanStepSheet(
                  context,
                  cubit: planCubit,
                  stepId: id,
                  people: people,
                  onOpenDiscussion: onOpenGeneralThread,
                  onCantMakeChat: widget.onPlanCantMakeChat,
                ),
              ),
              onOpenPlan: () => onSurfaceSelected(BeaconSurface.plan),
            ),
          ),
        );
      },
    );
  }

  Future<void> _runOfferHelpFlow(BuildContext context, L10n l10n) async {
    await beaconViewRunOfferHelpDialog(
      context,
      beaconViewCubit,
      l10n,
    );
  }

  Future<void> _declineReviewedOffer(
    BuildContext context,
    String userId,
  ) async {
    final reason = await HelpOfferAdmissionReasonDialog.showDecline(context);
    if (!mounted || reason == null) return;
    await beaconViewCubit.declineHelpOffer(
      offerUserId: userId,
      reason: reason,
      fromOverview: true,
    );
  }

  Widget _offerReadRetry(L10n l10n, String message) => TenturaNotice.card(
    message: message,
    actionLabel: l10n.myWorkRetry,
    onAction: () => unawaited(beaconViewCubit.retryInitialLoad()),
  );

  Widget? _offerReviewPanel(
    BuildContext context,
    BeaconViewState state,
    L10n l10n,
  ) {
    if (!state.canReviewOffersOnOverview ||
        (!state.beacon.status.isOpenFamily && _reviewedOffer == null)) {
      return null;
    }
    switch (state.offerReviewPhase) {
      case BeaconContextPhase.unresolved:
        return const TenturaTechCard(child: LinearPiActive());
      case BeaconContextPhase.failed:
        return _offerReadRetry(l10n, l10n.requestOffersReadFailed);
      case BeaconContextPhase.loaded || BeaconContextPhase.lastGood:
        break;
    }

    final pending =
        [
          for (final offer in state.helpOffers)
            if (state.primaryHelpOfferDecision(offer) != null) offer,
        ]..sort((a, b) {
          final byAge = a.createdAt.compareTo(b.createdAt);
          return byAge == 0 ? a.user.id.compareTo(b.user.id) : byAge;
        });
    final retry = state.backupOfferAttentionFailed
        ? _offerReadRetry(l10n, l10n.requestBackupOfferAttentionFailed)
        : null;
    final previous = _reviewedOffer;
    final reviewed = previous == null
        ? null
        : state.helpOffers
              .where((offer) => offer.user.id == previous.user.id)
              .firstOrNull;
    final current = previous == null
        ? pending.firstOrNull ??
              state.helpOffers
                  .where(state.isBackupOfferAwaitingReviewStatus)
                  .firstOrNull
        : reviewed?.backupDecisionPending == false
        ? pending.firstOrNull ?? reviewed
        : reviewed;
    final displayed = current ?? previous;
    if (displayed == null) return retry;
    final primary = current == null
        ? null
        : state.primaryHelpOfferDecision(current);
    final standby = primary == HelpOfferReviewAction.keepStandby;
    final busy = state.offerDecisionInFlight != null;
    final mayDecide = !busy && primary != null;
    final others = pending.length - (primary == null ? 0 : 1);
    final userId = displayed.user.id;
    final awaitingReviewStatus =
        current != null && state.isBackupOfferAwaitingReviewStatus(current);
    // Don't pin a read-only fallback as a reviewed offer if Retry ends up
    // finding no receipt for it.
    if (!awaitingReviewStatus || previous != null) _reviewedOffer = displayed;
    final tile = HelpOfferTile(
      key: ValueKey(userId),
      presentation: HelpOfferTilePresentation.attentionPanel,
      helpOffer: state.offerOnForwardTrail(displayed),
      beaconId: state.beacon.id,
      beaconAuthor: state.beacon.author,
      beaconAuthorId: state.beacon.author.id,
      isAuthorView: true,
      viewerIsAuthor: state.isBeaconMine,
      peopleTagsEnabled: false,
      showBackupHint: false,
      reviewCount: pending.length,
      moreOffersCount: others,
      showDisabledDecisions: !mayDecide && !awaitingReviewStatus,
      showStandby: standby,
      decisionNotice: !state.beacon.status.isOpenFamily
          ? l10n.requestOfferDecisionClosed
          : displayed.endKind == HelpOfferEndKind.withdrew || current == null
          ? l10n.requestOfferNoLongerAvailable
          : primary == null && !awaitingReviewStatus
          ? l10n.requestOfferAlreadyDecided
          : null,
      onAccept: mayDecide && !standby
          ? () => unawaited(
              beaconViewCubit.acceptHelpOffer(
                offerUserId: userId,
                fromOverview: true,
              ),
            )
          : null,
      onDecline: mayDecide
          ? () => unawaited(_declineReviewedOffer(context, userId))
          : null,
      onKeepStandby: mayDecide && standby
          ? () => unawaited(
              beaconViewCubit.keepHelpOfferOnStandby(offerUserId: userId),
            )
          : null,
      onReviewAll: others > 0
          ? () => onSurfaceSelected(BeaconSurface.people)
          : null,
      onNextOffer: !busy && primary == null && others > 0
          ? () => setState(() => _reviewedOffer = null)
          : null,
    );
    return retry == null
        ? tile
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: context.tt.cardGap,
            children: [retry, tile],
          );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final tt = context.tt;

    return BlocBuilder<BeaconViewCubit, BeaconViewState>(
      bloc: beaconViewCubit,
      buildWhen: (p, c) =>
          p.beacon != c.beacon ||
          p.beacon.status != c.beacon.status ||
          p.timeline != c.timeline ||
          p.roomActivityEvents != c.roomActivityEvents ||
          p.helpOffers != c.helpOffers ||
          p.offersRead != c.offersRead ||
          p.membershipRead != c.membershipRead ||
          p.offerDecisionInFlight != c.offerDecisionInFlight ||
          p.pendingBackupOfferers != c.pendingBackupOfferers ||
          p.backupOfferAttentionFailed != c.backupOfferAttentionFailed ||
          p.isHelpOffered != c.isHelpOffered ||
          p.isLoading != c.isLoading ||
          p.forwardProvenance != c.forwardProvenance ||
          p.inboxStatus != c.inboxStatus ||
          p.viewerForwardEdges != c.viewerForwardEdges ||
          p.forwardsLoad != c.forwardsLoad ||
          p.myForwards != c.myForwards ||
          p.overviewForwardCount != c.overviewForwardCount ||
          p.forwardsLoaded != c.forwardsLoaded ||
          p.closureRead != c.closureRead ||
          p.displayStatus != c.displayStatus ||
          p.factCards != c.factCards ||
          p.pinnedFactsSeenAt != c.pinnedFactsSeenAt ||
          p.roomParticipants.length != c.roomParticipants.length ||
          (p.roomParticipants
                  .map(
                    (e) =>
                        '${e.userId}|${e.userTitle}|${e.nextMoveText}|${e.status}|${e.nextMoveStatus}|${e.roomAccess}|${e.role}',
                  )
                  .join() !=
              c.roomParticipants
                  .map(
                    (e) =>
                        '${e.userId}|${e.userTitle}|${e.nextMoveText}|${e.status}|${e.nextMoveStatus}|${e.roomAccess}|${e.role}',
                  )
                  .join()) ||
          p.beaconRoomCue?.lastRoomMeaningfulChange !=
              c.beaconRoomCue?.lastRoomMeaningfulChange ||
          p.beaconRoomCue?.currentLine != c.beaconRoomCue?.currentLine ||
          p.latestUpdateReaders != c.latestUpdateReaders ||
          p.beaconRoomCue?.openBlockerTitle !=
              c.beaconRoomCue?.openBlockerTitle ||
          p.unansweredHelpOffersCount != c.unansweredHelpOffersCount ||
          p.needCoordinationHelpOffersCount !=
              c.needCoordinationHelpOffersCount ||
          p.closureState != c.closureState ||
          p.beaconContextLoaded != c.beaconContextLoaded ||
          p.isRoomAdmissionBlocked != c.isRoomAdmissionBlocked ||
          p.beacon.isRequest != c.beacon.isRequest ||
          p.coordinationDeniesRoomAdmission !=
              c.coordinationDeniesRoomAdmission,
      builder: (context, state) {
        final admitted = !state.isRoomAdmissionBlocked;
        final reviewPanel = _offerReviewPanel(context, state, l10n);

        final onForward = state.beacon.viewerCanForward
            ? () => unawaited(
                beaconViewOpenForwardThenMaybeNudgeOfferHelp(
                  context,
                  beaconViewCubit,
                  l10n,
                ),
              )
            : null;
        final close =
            closeHardGate(state) && closeReviewWindowExpectationKnown(state)
            ? () => unawaited(
                beaconViewRunAuthorCloseSheet(
                  context: context,
                  cubit: beaconViewCubit,
                  onOpenPeopleTab: () =>
                      onSurfaceSelected(BeaconSurface.people),
                  onOpenGeneralThread: onOpenGeneralThread,
                ),
              )
            : null;
        final authorHudAction = state.isBeaconMine
            ? (BeaconHudAuthorAction action) => unawaited(
                beaconViewHandleAuthorHudAction(
                  context: context,
                  cubit: beaconViewCubit,
                  l10n: l10n,
                  action: action,
                  onOpenPeopleTab: () =>
                      onSurfaceSelected(BeaconSurface.people),
                  onActivatePeopleAttention: onActivatePeopleTabAttention,
                  onFocusCoordinationItem: onFocusCoordinationItem,
                  onOpenItemsTab: () => onSurfaceSelected(BeaconSurface.room),
                  onOpenGeneralThread: onOpenGeneralThread,
                ),
              )
            : null;

        final operationalCard = SliverToBoxAdapter(
          child: ColoredBox(
            color: scheme.surface,
            child: BeaconOperationalHeaderCard(
              state: state,
              showHudRows: false,
              offerReviewInOverview: reviewPanel != null,
              onAuthorTap: () =>
                  screenCubit.showProfile(state.beacon.author.id),
              onAuthorHudAction: authorHudAction,
              onOfferHelp: state.canOfferHelp
                  ? () => _runOfferHelpFlow(context, l10n)
                  : null,
              onLeavePostChat: state.isPostOriginParticipant
                  ? () => unawaited(beaconViewCubit.leavePostChat())
                  : null,
              onEditHelpOffer:
                  !state.isBeaconMine &&
                      state.isRoomAdmissionBlocked &&
                      !state.coordinationDeniesRoomAdmission
                  ? () => unawaited(
                      beaconViewRunOfferHelpDialog(
                        context,
                        beaconViewCubit,
                        l10n,
                        edit: true,
                      ),
                    )
                  : null,
              onWatch:
                  !state.isBeaconMine &&
                      !state.isHelpOffered &&
                      state.inboxStatus == InboxItemStatus.needsMe
                  ? () => unawaited(beaconViewCubit.moveToWatching())
                  : null,
              onStopWatching:
                  !state.isBeaconMine &&
                      !state.isHelpOffered &&
                      state.inboxStatus == InboxItemStatus.watching
                  ? () => unawaited(beaconViewCubit.stopWatching())
                  : null,
              onSwitchToPeopleTab: () => onSurfaceSelected(
                BeaconSurface.people,
              ),
              onOpenClosureReview:
                  !state.isBeaconMine &&
                      state.beacon.status == BeaconStatus.reviewOpen &&
                      state.closureState != null &&
                      !state.needsFinalCheckRetry
                  ? () => unawaited(
                      beaconViewOpenClosureReview(
                        context.router,
                        beaconViewCubit,
                      ),
                    )
                  : null,
              onEditNowLine: _editStepAction(context, state),
              onOpenPinnedFacts: () => unawaited(
                showBeaconPinnedFactsSheet(
                  context,
                  cubit: beaconViewCubit,
                ),
              ),
              onCloseRequest: close,
            ),
          ),
        );

        final singlePaneRequest = widget.header?.singlePaneOverview ?? false;
        final actionsFirst = singlePaneRequest || state.canOfferHelp;
        final description = state.beacon.description.trim().isEmpty
            ? null
            : SliverPadding(
                padding: EdgeInsets.symmetric(
                  horizontal: tt.screenHPadding,
                ).copyWith(top: tt.cardGap, bottom: tt.sectionGap),
                sliver: SliverToBoxAdapter(
                  child: BeaconHudEssenceSection(beacon: state.beacon),
                ),
              );

        return CustomScrollView(
          physics: const ClampingScrollPhysics(),
          slivers: [
            ?widget.header?.asSliver(context),
            if (reviewPanel != null)
              SliverPadding(
                padding: EdgeInsetsDirectional.fromSTEB(
                  tt.screenHPadding,
                  tt.cardGap,
                  tt.screenHPadding,
                  tt.cardGap,
                ),
                sliver: SliverToBoxAdapter(child: reviewPanel),
              ),
            if (actionsFirst) operationalCard,
            // With the identity header above this surface, the HUD must be
            // reachable even when the remaining viewport is shorter than it.
            SliverToBoxAdapter(
              child: BlocBuilder<BeaconHierarchyCubit, BeaconHierarchyState>(
                buildWhen: (p, c) =>
                    p.active.items.length != c.active.items.length,
                builder: (context, hierarchyState) =>
                    _withPlan(context, state, (plan) {
                      final host = context.watch<ThreadHostCubit?>();
                      final room = host?.roomCubit;
                      Widget pinned(int batonAsks) => BeaconHudPinnedBlock(
                        state: state,
                        plan: plan,
                        batonAsks: admitted && state.beacon.status.isOpenFamily
                            ? batonAsks
                            : 0,
                        subrequestCount: admitted
                            ? hierarchyState.active.items.length
                            : 0,
                        onEditStep: _editStepAction(context, state),
                        offerReviewInOverview: reviewPanel != null,
                        onReviewAuthorOffers: authorHudAction == null
                            ? null
                            : () => authorHudAction(
                                BeaconHudAuthorAction.reviewOffers,
                              ),
                        onOpenTeam: () =>
                            onSurfaceSelected(BeaconSurface.people),
                        onOpenSubrequests: () => _scrollTo(_subrequestsKey),
                        onOpenFacts: () => unawaited(
                          showBeaconPinnedFactsSheet(
                            context,
                            cubit: beaconViewCubit,
                          ),
                        ),
                        onForward: onForward,
                        onRetryFinalCheck: () =>
                            unawaited(beaconViewCubit.refreshClosureState()),
                      );
                      return room == null
                          ? pinned(host?.outstandingBatonAsks ?? 0)
                          : BlocSelector<RoomCubit, RoomState, int>(
                              bloc: room,
                              selector: (state) => state.outstandingBatonAsks,
                              builder: (_, count) => pinned(count),
                            );
                    }),
              ),
            ),
            BlocBuilder<BeaconHierarchyCubit, BeaconHierarchyState>(
              buildWhen: (p, c) => p.parentReference != c.parentReference,
              builder: (context, hierarchyState) {
                final reference = hierarchyState.parentReference;
                if (reference == null) {
                  return const SliverToBoxAdapter(
                    child: SizedBox.shrink(),
                  );
                }
                return SliverToBoxAdapter(
                  child: ColoredBox(
                    color: scheme.surface,
                    child: BeaconHierarchyParentLink(
                      reference: reference,
                    ),
                  ),
                );
              },
            ),
            if (state.beacon.lineageParentBeaconId != null &&
                state.beacon.lineageParentBeaconId!.isNotEmpty)
              SliverToBoxAdapter(
                child: ColoredBox(
                  color: scheme.surface,
                  child: BeaconLineageParentLink(
                    parentBeaconId: state.beacon.lineageParentBeaconId!,
                  ),
                ),
              ),
            SliverPadding(
              padding: EdgeInsets.symmetric(
                horizontal: tt.screenHPadding,
              ),
              sliver: SliverToBoxAdapter(
                child: BeaconHudOutcomeSection(beacon: state.beacon),
              ),
            ),
            // Request Questions: the row shows itself only when the
            // server policy lets this viewer read Questions.
            if (state.beacon.isRequest)
              SliverPadding(
                padding: EdgeInsets.symmetric(
                  horizontal: tt.screenHPadding,
                ),
                sliver: SliverToBoxAdapter(
                  child: Material(
                    color: scheme.surface,
                    child: BeaconLobbyEntryRow(
                      beaconId: state.beacon.id,
                      isAuthor: state.isBeaconMine,
                      standing: beaconLobbyStanding(state),
                    ),
                  ),
                ),
              ),
            if (!actionsFirst) operationalCard,
            if (state.myDeclinedHelpOffer case final declined?)
              SliverPadding(
                padding: EdgeInsets.symmetric(
                  horizontal: tt.screenHPadding,
                ).copyWith(top: tt.cardGap),
                sliver: SliverToBoxAdapter(
                  child: DeclinedOfferNotice(
                    reason: declined.lastDeclineReason,
                    canOfferAgain:
                        state.beacon.status.isOpenFamily &&
                        state.beacon.allowsNewHelpOfferAsNonAuthor,
                  ),
                ),
              ),
            if (singlePaneRequest) ...[
              if (widget.header?.gallery case final photos?)
                SliverPadding(
                  padding: EdgeInsets.symmetric(
                    horizontal: tt.screenHPadding,
                    vertical: tt.rowGap,
                  ),
                  sliver: SliverToBoxAdapter(child: photos),
                ),
              ?description,
            ],
            if (admitted) ...[
              SliverPadding(
                // A section of its own: on the column edge with the pinned
                // facts card and the Forward action above it, not on the HUD
                // rows' text line (which left it 32 dp in from everything).
                padding: EdgeInsets.symmetric(
                  horizontal: tt.screenHPadding,
                ),
                sliver: SliverToBoxAdapter(
                  child: KeyedSubtree(
                    key: _subrequestsKey,
                    child: BeaconChildRequestsSection(beaconState: state),
                  ),
                ),
              ),
            ],
            if (!singlePaneRequest) ?description,
            const SliverFillRemaining(
              hasScrollBody: false,
              child: SizedBox.shrink(),
            ),
          ],
        );
      },
    );
  }
}
