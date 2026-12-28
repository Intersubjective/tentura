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

/// Where the gist of a Request stands in Overview: [first] for someone
/// deciding whether to help, [afterResult] once it is over, [afterStep] for a
/// helper, [last] for its author.
enum _GistPlace { first, afterResult, afterStep, last }

class _BeaconNowSurfaceState extends State<BeaconNowSurface> {
  final _subrequestsKey = GlobalKey();
  TimelineHelpOffer? _reviewedOffer;

  /// Where the gist stands. Chosen when the Request has loaded and kept for
  /// the visit, so that offering help does not move the text the viewer is
  /// reading.
  _GistPlace? _gistPlace;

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
      _gistPlace = null;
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

  /// Offers, membership, the next step and the reach are still being read.
  bool _isSettling(BeaconViewState state) =>
      state.load == BeaconViewLoad.contentRead ||
      state.forwardsLoading ||
      (state.canPrefetchOverviewForwards &&
          state.forwardsLoad == ForwardsLoad.idle);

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
          p.load != c.load ||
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
          child: TenturaAnimatedHeight(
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
              ),
            ),
          ),
        );

        final singlePaneRequest = widget.header?.singlePaneOverview ?? false;
        final finished =
            state.beacon.status.isFinished ||
            state.beacon.status == BeaconStatus.deleted;
        final gutter = EdgeInsets.symmetric(horizontal: tt.screenHPadding);
        // The slot stays while it is empty: a block that comes or goes during
        // the visit moves the rest smoothly.
        Widget block(Widget? child, {Key? key}) => SliverToBoxAdapter(
          key: key,
          child: TenturaAnimatedHeight(
            child: child == null
                ? const SizedBox.shrink()
                : Padding(
                    padding: gutter.copyWith(top: tt.cardGap),
                    child: child,
                  ),
          ),
        );
        final gist = state.beacon.description.trim().isEmpty
            ? null
            : BeaconHudEssenceSection(beacon: state.beacon);

        // What stands above depends on reads that arrive together later: until
        // then nothing is shown under them that they would push down.
        final settling = _gistPlace == null && _isSettling(state);
        final gistPlace =
            _gistPlace ??
            (state.canOfferHelp
                ? _GistPlace.first
                : finished
                ? _GistPlace.afterResult
                : state.isBeaconMine
                ? _GistPlace.last
                : _GistPlace.afterStep);
        if (!settling) _gistPlace = gistPlace;

        // The order follows what the viewer came for: someone deciding
        // whether to help reads the gist first, the author the offer that
        // waits for them, a helper their duty and the next step, and a
        // finished Request starts with its result.
        return CustomScrollView(
          physics: const ClampingScrollPhysics(),
          slivers: [
            ?widget.header?.asSliver(context),
            // A new slot once the reads are in: the offer comes with the rest,
            // it does not grow above it.
            block(
              settling ? null : reviewPanel,
              key: ValueKey((_GistPlace, settling)),
            ),
            block(
              finished ? BeaconHudOutcomeSection(beacon: state.beacon) : null,
            ),
            if (gistPlace == _GistPlace.first) block(gist),
            if (settling)
              block(
                const TenturaTechCard(child: LinearPiActive()),
                key: const ValueKey('overview-settling'),
              )
            else ...[
              operationalCard,
              if (gistPlace == _GistPlace.afterResult) block(gist),
              // With the identity header above this surface, the HUD must be
              // reachable even when the remaining viewport is shorter than it.
              SliverToBoxAdapter(
                child: TenturaAnimatedHeight(
                  child:
                      BlocBuilder<BeaconHierarchyCubit, BeaconHierarchyState>(
                        buildWhen: (p, c) =>
                            p.active.items.length != c.active.items.length,
                        builder: (context, hierarchyState) => _withPlan(
                          context,
                          state,
                          (plan) {
                            final host = context.watch<ThreadHostCubit?>();
                            final room = host?.roomCubit;
                            Widget pinned(int batonAsks) =>
                                BeaconHudPinnedBlock(
                                  state: state,
                                  plan: plan,
                                  gist: gistPlace == _GistPlace.afterStep
                                      ? gist
                                      : null,
                                  batonAsks:
                                      admitted &&
                                          state.beacon.status.isOpenFamily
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
                                  onOpenSubrequests: () =>
                                      _scrollTo(_subrequestsKey),
                                  onOpenFacts: (fact) => unawaited(
                                    showBeaconPinnedFactsSheet(
                                      context,
                                      cubit: beaconViewCubit,
                                      initialFactId: fact.id,
                                    ),
                                  ),
                                  onForward: onForward,
                                  onRetryFinalCheck: () => unawaited(
                                    beaconViewCubit.refreshClosureState(),
                                  ),
                                );
                            return room == null
                                ? pinned(host?.outstandingBatonAsks ?? 0)
                                : BlocSelector<RoomCubit, RoomState, int>(
                                    bloc: room,
                                    selector: (state) =>
                                        state.outstandingBatonAsks,
                                    builder: (_, count) => pinned(count),
                                  );
                          },
                        ),
                      ),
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
              block(
                switch (state.myDeclinedHelpOffer) {
                  final declined? => DeclinedOfferNotice(
                    reason: declined.lastDeclineReason,
                    canOfferAgain:
                        state.beacon.status.isOpenFamily &&
                        state.beacon.allowsNewHelpOfferAsNonAuthor,
                  ),
                  null => null,
                },
              ),
              if (singlePaneRequest)
                if (widget.header?.gallery case final photos?) block(photos),
              if (gistPlace == _GistPlace.last) block(gist),
              // Request Questions: the row shows itself only when the
              // server policy lets this viewer read Questions.
              if (state.beacon.isRequest)
                block(
                  Material(
                    color: scheme.surface,
                    child: BeaconLobbyEntryRow(
                      beaconId: state.beacon.id,
                      isAuthor: state.isBeaconMine,
                      standing: beaconLobbyStanding(state),
                    ),
                  ),
                ),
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
            ],
            SliverToBoxAdapter(child: SizedBox(height: tt.sectionGap)),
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
