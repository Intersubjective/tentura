import 'dart:async';
import 'dart:math' as math;

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/domain/entity/beacon_activity_event.dart';
import 'package:tentura/domain/entity/coordination_item.dart';
import 'package:tentura/features/beacon_threads/domain/entity/request_thread.dart';
import 'package:tentura/features/beacon_threads/domain/entity/room_composer_intent.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/beacon_hierarchy_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/beacon_hierarchy_state.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/thread_host_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/thread_host_state.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/threads_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/threads_state.dart';
import 'package:tentura/features/beacon_threads/ui/coordination_room_navigation.dart';
import 'package:tentura/features/beacon_threads/domain/use_case/beacon_threads_case.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/util/beacon_fact_actions.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_pinned_facts_sheet.dart';
import 'package:tentura/ui/beacon/beacon_room_lease.dart';
import 'package:tentura/features/beacon_view/ui/util/beacon_request_modes.dart';
import 'package:tentura/features/beacon_view/ui/util/beacon_plan_people.dart';
import 'package:tentura/features/beacon_view/ui/util/beacon_lobby_standing.dart';
import 'package:tentura/features/beacon_lobby/domain/entity/beacon_lobby.dart';
import 'package:tentura/features/beacon_lobby/ui/bloc/beacon_lobby_cubit.dart';
import 'package:tentura/features/beacon_lobby/ui/bloc/beacon_lobby_entry_cubit.dart';
import 'package:tentura/features/beacon_lobby/ui/widget/beacon_lobby_chat.dart';
import 'package:tentura/features/beacon_lobby/ui/widget/beacon_lobby_entry_row.dart';
import 'package:tentura/features/beacon_plan/domain/entity/beacon_plan.dart';
import 'package:tentura/features/beacon_plan/ui/bloc/plan_cubit.dart';
import 'package:tentura/features/beacon_plan/ui/widget/beacon_plan_surface.dart';
import 'package:tentura/features/beacon_plan/ui/widget/beacon_plan_page.dart';
import 'package:tentura/ui/beacon/beacon_room_navigation_scope.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/beacon/beacon_room_composer_leave.dart';
import 'package:tentura/ui/navigation/home_tab.dart';
import 'package:tentura/ui/widget/first_load_gate.dart';
import 'package:tentura/ui/widget/screen_load_error_panel.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_first_load_progress.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/auto_leading_with_fallback.dart';

import '../widget/beacon_unavailable_body.dart';
import '../widget/beacon_activity_sheet.dart';
import '../widget/beacon_anchor_status.dart';
import 'package:tentura/ui/widget/beacon_involved_people_face_pile.dart';

import '../widget/beacon_now_surface.dart';
import '../widget/beacon_people_surface.dart';
import '../widget/beacon_room_surface.dart';
import '../widget/beacon_showcase_surface.dart';
import '../widget/beacon_surface_tabs.dart';
import '../widget/beacon_view_app_bar_overflow.dart';
import '../widget/beacon_view_app_bar_title.dart';
import '../widget/beacon_view_loading_shell.dart';
import '../widget/beacon_view_status_bottom_sheet.dart';
import 'package:tentura/ui/beacon/beacon_surface.dart';

bool _beaconPeopleTabAttentionQueryTruthy(String? v) {
  if (v == null || v.isEmpty) return false;
  final s = v.toLowerCase();
  return s == '1' || s == 'true' || s == 'yes';
}

/// Expanded thread split when the list has rows — not gated on room navigation.
bool beaconViewUsesExpandedThreadSplit({
  required WindowClass windowClass,
  required bool showBeaconContent,
  required bool hasThreadRows,
}) => windowClass == WindowClass.expanded && showBeaconContent && hasThreadRows;

const _discussionMinWidth = 360.0;
const _detailMinWidth = 440.0;

/// Below this body width the Discussion is a tab. Wider than both pane
/// minimums, so at the threshold the Discussion is still the wider pane.
const _splitMinWidth = TenturaSpacing.cardPanesMinWidth;

/// The leading Discussion pane's width: all but the handle and the trailing
/// detail pane's minimum, unless the user chose less. Only called for widths
/// that can fit a split.
@visibleForTesting
double beaconViewDiscussionSplitPaneWidth({
  required double bodyWidth,
  double? preferredWidth,
}) {
  assert(
    bodyWidth >= _splitMinWidth,
    'Both pane minimums and the handle must fit before sizing a split.',
  );
  final widest = bodyWidth - TenturaSpacing.row - _detailMinWidth;
  return (preferredWidth ?? widest).clamp(_discussionMinWidth, widest);
}

/// The Discussion width chosen by the user for the rest of the session.
double? _sessionDiscussionPaneWidth;

/// Forgets the dragged width (tests start from the default).
@visibleForTesting
void resetBeaconSplitNowPaneWidth() => _sessionDiscussionPaneWidth = null;

/// The header inside the desktop Discussion pane (#169).
const beaconSplitChatHeaderKey = Key('beacon-split-chat-header');

class BeaconViewScreen extends StatefulWidget {
  const BeaconViewScreen({
    this.id = '',
    this.isDeepLink = false,
    this.viewTab,
    this.peopleTabAttention,
    this.entry,
    this.threadId,
    this.messageId,
    this.syncRoute = true,
    this.stepId,
    this.planPage,
    this.planRevision,
    this.focusFactId,
    super.key,
  });

  final String id;

  final bool isDeepLink;

  /// `now` | `threads` | `people` | `log`.
  final String? viewTab;

  /// With [viewTab]=`people`, truthy values pulse/highlight the People tab until interaction.
  final String? peopleTabAttention;

  /// Entry provenance ([kQueryBeaconEntry]).
  final String? entry;

  /// Expanded split / deep-link thread selection (`general` or item id).
  final String? threadId;

  /// Exact Chat message target from an Updates receipt.
  final String? messageId;

  /// False when embedded in a pane: surface changes must not replace the host
  /// route's path.
  final bool syncRoute;

  /// Plan step whose card opens once the plan loads (`tab=plan&step=`).
  final String? stepId;

  /// Page open over the plan (`tab=plan&page=history|edit`).
  final String? planPage;

  /// With `page=history`: the revision to open (`rev=`).
  final String? planRevision;

  /// Fact to focus on arrival (`focus_fact=`, the source of a copied fact):
  /// the pinned facts sheet opens with that fact's actions over it.
  final String? focusFactId;

  @override
  State<BeaconViewScreen> createState() => _BeaconViewScreenState();
}

class _BeaconViewScreenState extends State<BeaconViewScreen> {
  late BeaconSurface _selectedSurface;
  late bool _peopleTabAttentionActive;

  /// Thread row to scroll-to + flash after a Log row tap.
  String? _focusThreadId;
  String? _focusUserId;

  /// Remount People accordion folds on same-tab reselect.
  int _peopleFoldEpoch = 0;

  /// Remount Threads accordion folds on same-tab reselect.
  int _threadsFoldEpoch = 0;

  /// Part of Overview's scroll storage key: a new epoch opens Overview from
  /// its start (title activation, Overview reselect) and leaves the saved
  /// positions of the other surfaces alone.
  int _overviewEpoch = 0;

  /// Single pane: the full title in Overview; the toolbar repeats it only once
  /// it has scrolled away.
  final _overviewTitleKey = GlobalKey();
  bool _overviewTitleScrolledOff = false;

  bool _didApplyThreadsResolution = false;

  /// Latched on first successful non-empty [ThreadsState]; reset on beacon id change.
  bool _hadThreadRowsAtLeastOnce = false;

  /// Tracks the previous split state for surface reselection on resize edges.
  bool? _lastIsSplit;

  BeaconRoomLease? _roomLease;

  /// One-shot scroll targets when opening Chat from coordination / log focus.
  String? _roomScrollMessageId;
  String? _roomScrollCoordinationItemId;

  /// Guards legacy `?tab=log` from opening the Activity sheet twice.
  bool _didOpenActivitySheetForLogTab = false;

  /// Author previewing the showcase ("How others see it").
  bool _previewAsOutsider = false;

  /// The Request plan (#220) was asked to load once (the host's [PlanCubit]).
  bool _planLoadRequested = false;

  /// The deep-linked plan step ([BeaconViewScreen.stepId]) was opened once.
  bool _planStepHandled = false;

  /// Prevents PopScope re-entry while a confirmed leave is navigating (#1105).
  bool _leaveNavigationInFlight = false;

  /// A leave from an empty Plan surface is scheduled (#546).
  bool _leavePlanScheduled = false;

  /// The open plan page was opened from here (a browser history entry of
  /// ours), so closing it goes back rather than replacing the URL.
  bool _planPageOpenedHere = false;

  /// Loads the plan once the viewer is known to be inside the Request;
  /// outsiders (showcase, admission pending) never fetch it.
  void _maybeLoadPlan(PlanCubit? cubit, {required bool insider}) {
    if (cubit == null || !insider || _planLoadRequested) return;
    _planLoadRequested = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !cubit.isClosed) unawaited(cubit.load());
    });
  }

  bool _isShowcase(BeaconViewState state) =>
      state.beaconContentLoaded &&
      !state.beaconUnavailable &&
      beaconViewModeFor(
            state,
            previewAsOutsider: _previewAsOutsider && state.isBeaconMine,
          ) ==
          BeaconViewMode.showcase;

  void _setPreviewAsOutsider(bool value) {
    if (_previewAsOutsider == value) return;
    setState(() {
      _previewAsOutsider = value;
      if (value) _selectedSurface = BeaconSurface.now;
    });
  }

  int _browseStackDepth(StackRouter router) {
    try {
      return router.stack.length;
    } on Object {
      return 1;
    }
  }

  Future<void> _leaveBeaconView(BuildContext context) async {
    if (_leaveNavigationInFlight) return;

    final cubit = context.read<BeaconViewCubit>();
    final beaconId = cubit.state.beacon.id;
    if (!await confirmDiscardBeaconRoomComposerIfNeeded(context, beaconId)) {
      return;
    }
    if (!context.mounted) return;
    abandonBeaconRoomComposerDraft(context, beaconId);

    final router = context.router;
    final browseDepth = _browseStackDepth(router);
    final showcase = _isShowcase(cubit.state);
    final popScopeAllowsSystemPop =
        (showcase && !_previewAsOutsider) ||
        (!showcase && _selectedSurface == BeaconSurface.now && browseDepth > 1);

    // A child Request opened from its parent (#154): when the stack cannot
    // pop (e.g. after close/complete), return to the parent Request detail
    // instead of dropping to the home tab root list.
    final lineageParentId = cubit.state.beacon.lineageParentBeaconId;
    if (lineageParentId != null && lineageParentId.isNotEmpty) {
      final stackCanPop =
          router.canPop() || (router.parent<StackRouter>()?.canPop() ?? false);
      if (!stackCanPop) {
        _leaveNavigationInFlight = true;
        try {
          await router.root.replacePath('$kPathBeaconView/$lineageParentId');
        } finally {
          _leaveNavigationInFlight = false;
        }
        return;
      }
    }

    if (popScopeAllowsSystemPop) {
      _leaveNavigationInFlight = true;
      try {
        if (router.canPop() && await router.maybePop()) {
          return;
        }
        final parent = router.parent<StackRouter>();
        if (parent != null && parent.canPop() && await parent.maybePop()) {
          return;
        }
      } finally {
        _leaveNavigationInFlight = false;
      }
    }

    await leaveRequestDetailScreen(
      context,
      beaconId: beaconId,
      retargetOwnerHomeTab: widget.isDeepLink,
      discardAlreadyConfirmed: true,
    );
  }

  String _beaconViewPath({
    String? viewTab,
    String? threadId,
    BeaconPlanPage? planPage,
    int? planRevision,
  }) {
    final q = <String, String>{};
    if (viewTab != null && viewTab.isNotEmpty) {
      q[kQueryBeaconViewTab] = viewTab;
    }
    if (planPage != null) {
      q[kQueryPlanPage] = planPage.queryValue;
      if (planRevision != null) q[kQueryPlanRevision] = '$planRevision';
    }
    if (threadId != null && threadId.isNotEmpty) {
      q[kQueryThreadId] = threadId;
    }
    final entry = widget.entry?.trim();
    if (entry != null && entry.isNotEmpty) {
      q[kQueryBeaconEntry] = entry;
    }
    final base = '$kPathBeaconView/${widget.id}';
    if (q.isEmpty) return base;
    return '$base?${Uri(queryParameters: q).query}';
  }

  Future<void> _syncSurfaceQuery(
    BeaconSurface surface, {
    String? threadId,
  }) {
    if (!widget.syncRoute) return Future<void>.value();
    return _replaceBeaconPath(
      _beaconViewPath(
        viewTab: beaconSurfaceViewTab(surface),
        threadId: threadId,
      ),
    );
  }

  Future<void> _syncExpandedThreadQuery(String? threadId) {
    // BeaconViewRoute is a root browse-detail route. Replacing it through the
    // tab branch turns `beacon/view/:id` into an unmatched relative path, so
    // AutoRoute falls back to My Work while retaining the query parameters.
    return _syncSurfaceQuery(BeaconSurface.room, threadId: threadId);
  }

  /// Rewrites this Request's URL in place: same page, no new browser entry.
  /// `replacePath` cannot do it (from this screen's own router the absolute
  /// path does not resolve), so navigate the root router and report the
  /// URL change as a replace ([Router.neglect]).
  Future<void> _replaceBeaconPath(String path) {
    final root = context.router.root;
    // No [Router] (a bare widget host): no browser entry to protect.
    if (Router.maybeOf(context) == null) return root.navigatePath(path);
    late Future<void> done;
    Router.neglect(context, () => done = root.navigatePath(path));
    return done;
  }

  BeaconRoomLease _ensureRoomLease() =>
      _roomLease ??= BeaconRoomLease(host: context.read<ThreadHostCubit>());

  RequestThread? _generalThread(ThreadsState state) => state.general;

  bool _isLegacyThreadId(String? threadId) {
    final id = threadId?.trim();
    if (id == null || id.isEmpty) return false;
    return id != RequestThread.generalId;
  }

  Future<void> _applyThreadsResolution(ThreadsState threadsState) async {
    if (_didApplyThreadsResolution) return;
    _didApplyThreadsResolution = true;

    if (_isLegacyThreadId(widget.threadId)) return;

    final host = context.read<ThreadHostCubit>();
    if (host.state.openThreadId != null) return;

    final row = _generalThread(threadsState);
    if (row == null) return;

    // Split-pane [BeaconRoomSurface] owns the lease acquire; scroll once ready.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final host = context.read<ThreadHostCubit>();
      final messageId = widget.messageId?.trim();
      if (_ensureRoomLease().isReady &&
          messageId != null &&
          messageId.isNotEmpty) {
        host.roomCubit?.prepareThreadScroll(messageId: messageId);
      }
    });
    // The side pane keeps a Plan / People tab the URL asked for; the URL
    // names the chat thread only when the pane is on NOW.
    if (_selectedSurface == BeaconSurface.plan ||
        _selectedSurface == BeaconSurface.people) {
      return;
    }
    unawaited(_syncExpandedThreadQuery(RequestThread.generalId));
  }

  Future<void> _openGeneralDiscussion({
    required bool isSplit,
    String? messageId,
    String? coordinationItemId,
  }) async {
    final threadsState = context.read<ThreadsCubit>().state;
    final row = _generalThread(threadsState);
    if (row == null) return;

    if (!isSplit) {
      setState(() {
        _selectedSurface = BeaconSurface.room;
        _roomScrollMessageId = messageId;
        _roomScrollCoordinationItemId = coordinationItemId;
        _peopleTabAttentionActive = false;
        _focusThreadId = null;
        _focusUserId = null;
      });
      unawaited(_syncSurfaceQuery(BeaconSurface.room));
      return;
    }

    final scrollMessageId = messageId?.trim();
    final itemId = coordinationItemId?.trim();
    if ((scrollMessageId != null && scrollMessageId.isNotEmpty) ||
        (itemId != null && itemId.isNotEmpty)) {
      context.read<ThreadHostCubit>().roomCubit?.prepareThreadScroll(
        messageId: scrollMessageId,
        coordinationItemId: itemId,
      );
    }
    unawaited(_syncExpandedThreadQuery(RequestThread.generalId));
  }

  Future<void> _openGeneralThread({
    String? messageId,
    String? coordinationItemId,
  }) async {
    await _openGeneralDiscussion(
      isSplit: _lastIsSplit == true,
      messageId: messageId,
      coordinationItemId: coordinationItemId,
    );
  }

  void _onOpenCoordinationItemFromThread(CoordinationItem item) {
    if (planItemSuppressesItemDiscussion(item)) {
      context.read<ThreadHostCubit>().roomCubit?.prepareThreadScroll(
        messageId: item.threadAnchorMessageId,
        coordinationItemId: item.id,
      );
      return;
    }
    unawaited(
      _openGeneralThread(
        messageId: item.threadAnchorMessageId,
        coordinationItemId: item.id,
      ),
    );
  }

  void _refreshThreadsTab() {
    unawaited(context.read<ThreadsCubit>().fetch());
  }

  void _maybeOpenActivitySheetForLogTab() {
    if (widget.viewTab != 'log' || _didOpenActivitySheetForLogTab) return;
    _didOpenActivitySheetForLogTab = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_openActivitySheet());
    });
  }

  Future<void> _openActivitySheet() async {
    if (!mounted) return;
    final cubit = context.read<BeaconViewCubit>();
    await showBeaconActivitySheet(
      context,
      cubit: cubit,
      onTapCoordinationEvent: _onTapCoordinationLogEvent,
    );
  }

  void _scheduleSplitEdgeHandling({required bool isSplit}) {
    final previous = _lastIsSplit;
    _lastIsSplit = isSplit;

    void applyEdge() {
      if (!mounted) return;
      if (isSplit && _selectedSurface == BeaconSurface.room) {
        // Discussion stays visible; only the detail tab changes. Do not write
        // a competing ?tab=now URL while resolving the Discussion thread.
        _switchToSurface(BeaconSurface.now, syncQuery: false);
      } else if (previous == true && !isSplit) {
        _switchToSurface(BeaconSurface.room);
      }
    }

    if (previous == null &&
        !(isSplit && _selectedSurface == BeaconSurface.room)) {
      return;
    }
    if (previous != null && previous == isSplit) return;

    WidgetsBinding.instance.addPostFrameCallback((_) => applyEdge());
  }

  @override
  void initState() {
    super.initState();
    _selectedSurface = beaconViewSurfaceForTab(widget.viewTab);
    _peopleTabAttentionActive =
        _beaconPeopleTabAttentionQueryTruthy(widget.peopleTabAttention) &&
        _selectedSurface == BeaconSurface.people;
    if (widget.viewTab == 'log') {
      _maybeOpenActivitySheetForLogTab();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeFocusFact());
  }

  /// [BeaconViewScreen.focusFactId] already opened.
  String? _focusedFactId;

  /// Opens the pinned facts sheet with the focused fact's actions over it,
  /// once that fact has loaded.
  void _maybeFocusFact() {
    final factId = widget.focusFactId;
    if (!mounted || factId == null || factId == _focusedFactId) return;
    final cubit = context.read<BeaconViewCubit>();
    final fact = cubit.state.factCards.where((f) => f.id == factId).firstOrNull;
    if (fact == null) return;
    _focusedFactId = factId;
    unawaited(showBeaconPinnedFactsSheet(context, cubit: cubit));
    unawaited(
      showBeaconFactActions(
        context,
        cubit: cubit,
        fact: fact,
        copyArrival: GetIt.I<BeaconThreadsCase>().factArrival(factId),
      ),
    );
  }

  @override
  void dispose() {
    _roomLease?.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(BeaconViewScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) {
      _planLoadRequested = false;
      _didApplyThreadsResolution = false;
      _focusThreadId = null;
      _focusUserId = null;
      _hadThreadRowsAtLeastOnce = false;
      _lastIsSplit = null;
      _didOpenActivitySheetForLogTab = false;
      _previewAsOutsider = false;
    }
    if (oldWidget.stepId != widget.stepId || oldWidget.id != widget.id) {
      _planStepHandled = false;
    }
    if (oldWidget.planPage != null && widget.planPage == null) {
      _planPageOpenedHere = false;
    }
    if (oldWidget.viewTab != widget.viewTab) {
      _selectedSurface = beaconViewSurfaceForTab(widget.viewTab);
      if (widget.viewTab == 'log') {
        _maybeOpenActivitySheetForLogTab();
      }
    }
    // A screen already in the stack is reused when an origin walk arrives
    // with a new `focus_fact=`: focus that fact too.
    if (oldWidget.focusFactId != widget.focusFactId ||
        oldWidget.id != widget.id) {
      _focusedFactId = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => _maybeFocusFact());
    }
  }

  /// The page open over the plan, if the Plan tab is showing.
  BeaconPlanPage? get _activePlanPage => _selectedSurface == BeaconSurface.plan
      ? BeaconPlanPage.tryParse(widget.planPage)
      : null;

  /// Plan history / editor: a pushed URL (a browser history entry), so the
  /// back gesture closes the page instead of leaving the Request.
  void _openPlanPage(BeaconPlanPage page, {int? revision}) {
    _planPageOpenedHere = true;
    // The URL may lag the tab shown, so do not count on a `tab=` change.
    _switchToSurface(BeaconSurface.plan, syncQuery: false);
    // Root router: this screen's own router cannot resolve the absolute path.
    unawaited(
      context.router.root.navigatePath(
        _beaconViewPath(
          viewTab: kBeaconViewTabPlan,
          planPage: page,
          planRevision: revision,
        ),
      ),
    );
  }

  void _closePlanPage() {
    if (_planPageOpenedHere && context.router.canNavigateBack) {
      _planPageOpenedHere = false;
      context.router.back();
      return;
    }
    // Deep link or reload onto the page: nothing of ours to go back to.
    unawaited(
      _replaceBeaconPath(_beaconViewPath(viewTab: kBeaconViewTabPlan)),
    );
  }

  Widget _buildPlanPage(BeaconPlanPage page, BeaconViewState beaconState) =>
      BeaconPlanPageView(
        key: ValueKey('plan-page-${page.name}-${beaconState.beacon.id}'),
        page: page,
        beaconId: beaconState.beacon.id,
        admitted: beaconPlanAdmittedPeople(beaconState),
        revision: int.tryParse(widget.planRevision ?? ''),
        onClose: _closePlanPage,
      );

  /// The Home tab whose rail item this Request is under.
  HomeTab get _railTab => homeTabForBeaconViewEntry(widget.entry);

  void _switchToSurface(BeaconSurface surface, {bool syncQuery = true}) {
    if (_selectedSurface == surface) {
      if (syncQuery) unawaited(_syncSurfaceQuery(surface));
      return;
    }
    setState(() {
      if (_selectedSurface == BeaconSurface.people &&
          surface != BeaconSurface.people) {
        _peopleTabAttentionActive = false;
      }
      _selectedSurface = surface;
      _focusThreadId = null;
      _focusUserId = null;
    });
    if (syncQuery) {
      unawaited(_syncSurfaceQuery(surface));
    }
  }

  void _activatePeopleTabAttention() {
    setState(() {
      _selectedSurface = BeaconSurface.people;
      _peopleTabAttentionActive = true;
      _focusThreadId = null;
      _focusUserId = null;
    });
    unawaited(_syncSurfaceQuery(BeaconSurface.people));
  }

  /// «Не успеваю → написать в обсуждении» (#220): opens the discussion with
  /// the step quoted in the composer; sending that message records the
  /// «can't make it» with the person's words.
  void _startPlanCantMakeChat(PlanStep step, bool isSplit) {
    final plan = context.read<PlanCubit?>()?.state.plan;
    final intent = RoomComposerIntent(
      prefill: L10n.of(
        context,
      )!.planCantMakeChatPrefill(step.index, step.title),
      planCantMake: plan == null
          ? null
          : PlanCantMakeInChat(
              stepId: step.id,
              baseRevisionSeq: plan.revisionSeq,
            ),
    );
    context.read<ThreadHostCubit>().armComposerIntent(intent);
    if (isSplit) {
      unawaited(_openGeneralThread());
    } else {
      _focusDiscussionGeneral();
    }
  }

  void _focusDiscussionGeneral() {
    setState(() {
      _selectedSurface = BeaconSurface.room;
      _focusThreadId = RequestThread.generalId;
      _focusUserId = null;
      _peopleTabAttentionActive = false;
    });
    unawaited(_syncSurfaceQuery(BeaconSurface.room));
  }

  void _onTapCoordinationLogEvent(BeaconActivityEvent e) {
    final kind = e.coordinationKind;
    final itemId = e.coordinationItemId?.trim();

    if (kind == CoordinationItemKind.ask ||
        kind == CoordinationItemKind.promise ||
        kind == CoordinationItemKind.blocker) {
      _focusDiscussionGeneral();
      return;
    }

    if (kind == CoordinationItemKind.plan) {
      setState(() {
        _selectedSurface = BeaconSurface.room;
        _focusThreadId = null;
        _focusUserId = null;
        _peopleTabAttentionActive = false;
      });
      final messageId = e.sourceMessageId?.trim();
      unawaited(
        _openGeneralThread(
          messageId: messageId,
          coordinationItemId: itemId,
        ),
      );
      return;
    }

    final userId = (e.targetUserId ?? e.actorId)?.trim();
    if (userId != null && userId.isNotEmpty) {
      setState(() {
        _selectedSurface = BeaconSurface.people;
        _focusUserId = userId;
        _focusThreadId = null;
        _peopleTabAttentionActive = false;
      });
      unawaited(_syncSurfaceQuery(BeaconSurface.people));
    }
  }

  void _clearOperationalFocus() {
    if (_focusThreadId == null && _focusUserId == null) return;
    setState(() {
      _focusThreadId = null;
      _focusUserId = null;
    });
  }

  /// The viewer lost access: on readmission nothing of the old reading
  /// session (Overview offset, Chat anchor, unsent reply) comes back.
  void _forgetReadingSession(String beaconId) {
    context.read<ThreadHostCubit>().readingAnchor = null;
    abandonBeaconRoomComposerDraft(context, beaconId);
    setState(() => _overviewEpoch++);
  }

  /// Top-bar title activation: Overview, scrolled to its start.
  void _showOverviewStart() {
    setState(() => _overviewEpoch++);
    _switchToSurface(BeaconSurface.now);
  }

  void _onSurfaceReselected(BeaconSurface surface) {
    if (surface == BeaconSurface.people || surface == BeaconSurface.room) {
      _clearOperationalFocus();
    }
    setState(() {
      if (surface == BeaconSurface.now) {
        _overviewEpoch++;
      } else if (surface == BeaconSurface.people) {
        _peopleFoldEpoch++;
      } else if (surface == BeaconSurface.room) {
        // The folded room reopens by the first-unread / latest policy.
        context.read<ThreadHostCubit>().readingAnchor = null;
        _threadsFoldEpoch++;
        _refreshThreadsTab();
      }
    });
  }

  /// The surface actually shown for [_selectedSurface] (#546): the Plan
  /// surface needs a plan with a step (or one still loading, or a plan page
  /// being opened over it); otherwise the default surface stands in.
  BeaconSurface _shownSurface(PlanState? planState) {
    if (_selectedSurface != BeaconSurface.plan) return _selectedSurface;
    if (_planPageOpenedHere ||
        BeaconPlanPage.tryParse(widget.planPage) != null) {
      return BeaconSurface.plan;
    }
    if (planState != null &&
        beaconPlanSurfaceAvailable(
          plan: planState.plan,
          loading: planState.isLoading,
        )) {
      return BeaconSurface.plan;
    }
    return BeaconSurface.now;
  }

  /// A Plan surface without a plan (a `tab=plan` link, the last step
  /// removed): go to the default surface and say so in the URL (#546).
  void _leaveEmptyPlanSurface() {
    if (_leavePlanScheduled) return;
    _leavePlanScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _leavePlanScheduled = false;
      if (!mounted || _selectedSurface != BeaconSurface.plan) return;
      if (_shownSurface(context.read<PlanCubit?>()?.state) ==
          BeaconSurface.plan) {
        return;
      }
      _switchToSurface(BeaconSurface.now);
    });
  }

  Widget _buildTabRow({
    required bool isSplit,
    required TenturaTokens tt,
    required BeaconSurface shownSurface,
  }) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border(bottom: BorderSide(color: tt.borderSubtle)),
      ),
      // Give the localized tab labels the full pane width.
      child: BeaconSurfaceTabs(
        isSplit: isSplit,
        selectedSurface: shownSurface,
        onSurfaceSelected: _switchToSurface,
        onSurfaceReselected: _onSurfaceReselected,
        peopleTabAttentionActive: _peopleTabAttentionActive,
      ),
    );
  }

  Widget _buildSelectedSurface({
    required BeaconViewCubit beaconViewCubit,
    required ScreenCubit screenCubit,
    required BeaconViewState beaconState,
    required bool isSplit,
    required BeaconRoomLease roomLease,
    required BeaconSurface shownSurface,
    BeaconDetailHeader? overviewHeader,
  }) {
    final surface = isSplit && shownSurface == BeaconSurface.room
        ? BeaconSurface.now
        : shownSurface;

    switch (surface) {
      case BeaconSurface.now:
        return BeaconNowSurface(
          beaconViewCubit: beaconViewCubit,
          screenCubit: screenCubit,
          beaconState: beaconState,
          onSurfaceSelected: _switchToSurface,
          onActivatePeopleTabAttention: _activatePeopleTabAttention,
          onFocusCoordinationItem: (_) => _focusDiscussionGeneral(),
          onOpenGeneralThread: () => unawaited(_openGeneralThread()),
          onPlanCantMakeChat: (step) => _startPlanCantMakeChat(step, isSplit),
          header: overviewHeader,
        );
      case BeaconSurface.plan:
        return BeaconPlanSurface(
          key: ValueKey('plan-${beaconState.beacon.id}'),
          beaconId: beaconState.beacon.id,
          viewerId: beaconState.myProfile.id,
          admitted: beaconPlanAdmittedPeople(beaconState),
          // In the split the chat is always on screen; otherwise go there.
          onOpenDiscussion: isSplit ? null : _focusDiscussionGeneral,
          onCantMakeChat: (step) => _startPlanCantMakeChat(step, isSplit),
          initialStepId: _planStepHandled ? null : widget.stepId,
          onInitialStepHandled: () => _planStepHandled = true,
        );
      case BeaconSurface.room:
        return BeaconRoomSurface(
          key: ValueKey('room-$_threadsFoldEpoch'),
          host: beaconViewCubit,
          roomLease: roomLease,
          contextLoad: beaconState.contextLoad,
          legacyThreadId: widget.threadId,
          messageId: _roomScrollMessageId ?? widget.messageId,
          coordinationItemId: _roomScrollCoordinationItemId,
          onCoordinationSaved: _refreshThreadsTab,
          onOpenCoordinationItem: _onOpenCoordinationItemFromThread,
          closureHadNoFinalCheck: beaconState.closureState?.hadNoFinalCheck,
        );
      case BeaconSurface.people:
        return BeaconPeopleSurface(
          beaconViewCubit: beaconViewCubit,
          beaconState: beaconState,
          focusUserId: _focusUserId,
          peopleTabAttentionActive: _peopleTabAttentionActive,
          peopleFoldEpoch: _peopleFoldEpoch,
        );
    }
  }

  Widget _buildTabbedContent({
    required BeaconViewCubit beaconViewCubit,
    required ScreenCubit screenCubit,
    required BeaconViewState beaconState,
    required bool isSplit,
    required BeaconRoomLease roomLease,
  }) {
    final singlePaneRequest = !isSplit && beaconState.beacon.isRequest;
    final header = beaconState.beaconContentLoaded
        ? BeaconDetailHeader(
            key: singlePaneRequest ? _overviewTitleKey : null,
            beacon: beaconState.beacon,
            titleInToolbar: isSplit,
            singlePaneOverview: isSplit || singlePaneRequest,
            showAuthor:
                beaconState.beacon.isRequest && !beaconState.isBeaconMine,
            onAuthorTap: () =>
                screenCubit.showProfile(beaconState.beacon.author.id),
            phaseStatus: beaconViewStatusSlots(
              L10n.of(context)!,
              beaconState,
            ).presentation,
          )
        : null;

    Widget content(PlanState? planState) {
      final shownSurface = _shownSurface(planState);
      if (shownSurface != _selectedSurface) _leaveEmptyPlanSurface();
      final tabsAndBody = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildTabRow(
            isSplit: isSplit,
            tt: context.tt,
            shownSurface: shownSurface,
          ),
          Expanded(
            // The active body is remounted on a tab switch. Let its
            // scroll position save and restore by Request and tab.
            key: switch (shownSurface) {
              BeaconSurface.now => PageStorageKey(
                (beaconState.beacon.id, shownSurface, _overviewEpoch),
              ),
              BeaconSurface.people => PageStorageKey(
                (beaconState.beacon.id, shownSurface),
              ),
              BeaconSurface.plan || BeaconSurface.room => null,
            },
            child: _buildSelectedSurface(
              beaconViewCubit: beaconViewCubit,
              screenCubit: screenCubit,
              beaconState: beaconState,
              isSplit: isSplit,
              roomLease: roomLease,
              shownSurface: shownSurface,
              // The toolbar carries the title, the tabs stay pinned under it
              // and only Overview scrolls the header.
              overviewHeader: header,
            ),
          ),
        ],
      );
      return TenturaContentColumn(
        child: isSplit
            ? tabsAndBody
            : TenturaPageTitle.watchScroll(
                context,
                titleKey: _overviewTitleKey,
                onScrolledOff: (scrolled) {
                  if (_selectedSurface != BeaconSurface.now ||
                      scrolled == _overviewTitleScrolledOff) {
                    return;
                  }
                  setState(() => _overviewTitleScrolledOff = scrolled);
                },
                child: tabsAndBody,
              ),
      );
    }

    final planCubit = context.read<PlanCubit?>();
    if (planCubit == null) return content(null);
    // Rebuilt only when the plan comes or goes (#546), not on every tick.
    return BlocBuilder<PlanCubit, PlanState>(
      bloc: planCubit,
      buildWhen: (p, c) =>
          (p.plan?.isEmpty, p.isLoading) != (c.plan?.isEmpty, c.isLoading),
      builder: (context, planState) => content(planState),
    );
  }

  /// The Request of someone inside: Discussion beside the details.
  Widget _buildExpandedSplitBody({
    required BeaconViewState beaconState,
    required BeaconViewCubit beaconViewCubit,
    required ScreenCubit screenCubit,
    required L10n l10n,
    required BeaconRoomLease roomLease,
    required double bodyWidth,
  }) => _buildChatSplit(
    bodyWidth: bodyWidth,
    chat: BeaconRoomSurface(
      host: beaconViewCubit,
      paneHeader: _discussionHeader(beaconState, l10n),
      roomLease: roomLease,
      contextLoad: beaconState.contextLoad,
      legacyThreadId: widget.threadId,
      messageId: widget.messageId,
      onCoordinationSaved: _refreshThreadsTab,
      onOpenCoordinationItem: _onOpenCoordinationItemFromThread,
      closureHadNoFinalCheck: beaconState.closureState?.hadNoFinalCheck,
    ),
    // A plan page takes the plan's pane; the chat stays beside it.
    details: switch (_activePlanPage) {
      final page? => _buildPlanPage(page, beaconState),
      null => _buildTabbedContent(
        beaconViewCubit: beaconViewCubit,
        screenCubit: screenCubit,
        beaconState: beaconState,
        isSplit: true,
        roomLease: roomLease,
      ),
    },
  );

  /// The Request of someone who is not inside yet but may read its Questions:
  /// the Questions chat stands where the Discussion will be.
  Widget _buildQuestionsSplitBody({
    required BeaconViewState beaconState,
    required BeaconViewCubit beaconViewCubit,
    required ScreenCubit screenCubit,
    required L10n l10n,
    required double bodyWidth,
  }) => _buildChatSplit(
    bodyWidth: bodyWidth,
    chat: BeaconLobbyScope(
      key: ValueKey(beaconState.beacon.id),
      beaconId: beaconState.beacon.id,
      // The entry's access also follows the viewer's own acts on this page
      // (an offer, "Can't help"), which realtime does not report (#655).
      child: BlocListener<BeaconLobbyEntryCubit, BeaconLobbyAccess?>(
        listenWhen: (p, c) =>
            (p?.canPost, p?.isHelper, p?.takesOffers, p?.limitReason) !=
            (c?.canPost, c?.isHelper, c?.takesOffers, c?.limitReason),
        listener: (context, _) =>
            unawaited(context.read<BeaconLobbyCubit>().refresh()),
        child: BeaconChatPane(
          header: TenturaSectionHeader(
            spacing: SectionSpacing.separated,
            key: beaconSplitChatHeaderKey,
            label: l10n.beaconLobbyTitle,
            inset: true,
          ),
          child: const BeaconLobbyChat(),
        ),
      ),
    ),
    details: TenturaContentColumn(
      child: BeaconShowcaseSurface(
        beaconViewCubit: beaconViewCubit,
        screenCubit: screenCubit,
        showQuestionsEntry: false,
        titleInToolbar: true,
      ),
    ),
  );

  /// The leading chat and trailing details, in the centred frame a wide Post
  /// has too, and in separate focus groups.
  Widget _buildChatSplit({
    required double bodyWidth,
    required Widget chat,
    required Widget details,
  }) {
    final tt = context.tt;
    final panesWidth = math.min(bodyWidth, tt.chatPanesMaxWidth);
    double chatWidth({double? preferredWidth}) =>
        beaconViewDiscussionSplitPaneWidth(
          bodyWidth: panesWidth,
          preferredWidth: preferredWidth ?? _sessionDiscussionPaneWidth,
        );
    final width = chatWidth();
    final direction = Directionality.of(context);

    // Tab walks the chat pane (messages, then the composer) before the
    // Now pane, not row by row across both panes (#415).
    return TenturaContentColumn(
      maxWidth: panesWidth,
      child: FocusTraversalGroup(
        policy: OrderedTraversalPolicy(),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: width,
              child: FocusTraversalOrder(
                order: const NumericFocusOrder(1),
                child: FocusTraversalGroup(child: chat),
              ),
            ),
            TenturaVerticalResizeHandle(
              onDragDelta: (dx) {
                // Each move starts from the latest override, even when
                // several pointer updates land in the same frame.
                setState(() {
                  _sessionDiscussionPaneWidth = chatWidth(
                    preferredWidth:
                        chatWidth() +
                        (direction == TextDirection.ltr ? dx : -dx),
                  );
                });
              },
            ),
            Expanded(
              // The pane's own messenger: its bars ("Plan saved" and the
              // like) span this pane only and never cover the chat composer
              // beside it (#448). It wraps the whole switch so a bar shown
              // as a plan page closes outlives that page.
              child: FocusTraversalOrder(
                order: const NumericFocusOrder(2),
                child: FocusTraversalGroup(
                  child: PaneScaffoldMessenger(
                    child: Scaffold(
                      primary: false,
                      backgroundColor: tt.bg,
                      resizeToAvoidBottomInset: false,
                      body: details,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _discussionHeader(BeaconViewState state, L10n l10n) {
    final beacon = state.beacon;
    final onlyAuthor = state.isBeaconMine && beacon.admittedHelperCount == 0;
    void openPeople() => _switchToSurface(BeaconSurface.people);
    return TenturaSectionHeader(
      spacing: SectionSpacing.separated,
      key: beaconSplitChatHeaderKey,
      label: l10n.requestDiscussionPaneTitle,
      inset: true,
      subtitle: onlyAuthor ? l10n.requestDiscussionOnlyYou : null,
      subtitleContent: onlyAuthor
          ? null
          : MergeSemantics(
              child: Semantics(
                button: true,
                label: l10n.beaconHudPeopleRowSemantics,
                onTap: openPeople,
                child: BeaconInvolvedPeopleFacePile(
                  author: beacon.author,
                  involvedProfiles: beacon.admittedHelperUsers,
                  currentUserId: state.myProfile.id,
                  helperCount: beacon.admittedHelperCount,
                  onTap: openPeople,
                  showPresence: true,
                ),
              ),
            ),
    );
  }

  @override
  Widget build(BuildContext context) => BeaconPlanPageScope(
    open: _openPlanPage,
    child: Builder(builder: _buildScreen),
  );

  Widget _buildScreen(BuildContext context) {
    final screenCubit = context.read<ScreenCubit>();
    final beaconViewCubit = context.read<BeaconViewCubit>();
    final l10n = L10n.of(context)!;
    final roomLease = _ensureRoomLease();

    return MultiBlocListener(
      listeners: [
        BlocListener<BeaconViewCubit, BeaconViewState>(
          listenWhen: (p, c) => p.factCards != c.factCards,
          listener: (_, _) => _maybeFocusFact(),
        ),
        BlocListener<BeaconViewCubit, BeaconViewState>(
          listenWhen: (p, c) =>
              p.isInsideRequest &&
              !p.beaconUnavailable &&
              (!c.isInsideRequest || c.beaconUnavailable),
          listener: (context, state) => _forgetReadingSession(state.beacon.id),
        ),
        BlocListener<ThreadsCubit, ThreadsState>(
          listenWhen: (p, c) =>
              c.isSuccess && c.threads.isNotEmpty && !_hadThreadRowsAtLeastOnce,
          listener: (context, threadsState) {
            setState(() => _hadThreadRowsAtLeastOnce = true);
          },
        ),
      ],
      child: BlocBuilder<BeaconViewCubit, BeaconViewState>(
        bloc: beaconViewCubit,
        buildWhen: (p, c) =>
            c.isSuccess ||
            c.isLoading ||
            c.hasError ||
            p.beaconContentLoaded != c.beaconContentLoaded ||
            p.contextLoad != c.contextLoad ||
            p.beaconUnavailable != c.beaconUnavailable ||
            p.beacon != c.beacon ||
            p.helpOffers != c.helpOffers ||
            p.isRoomAdmissionBlocked != c.isRoomAdmissionBlocked ||
            p.coordinationDeniesRoomAdmission !=
                c.coordinationDeniesRoomAdmission,
        builder: (context, state) {
          return BlocBuilder<ThreadsCubit, ThreadsState>(
            buildWhen: (p, c) => p.status != c.status || p.threads != c.threads,
            builder: (context, threadsState) {
              return BlocBuilder<ThreadHostCubit, ThreadHostState>(
                buildWhen: (p, c) =>
                    p.openThreadId != c.openThreadId ||
                    p.switching != c.switching,
                builder: (context, hostState) {
                  final beaconPending =
                      state.retryingContext ||
                      (state.isLoading &&
                          !state.beaconContentLoaded &&
                          state.timeline.isEmpty &&
                          state.helpOffers.isEmpty);
                  final showInitialUnavailable = state.beaconUnavailable;
                  final initialError =
                      state.contextLoadError ??
                      (!showInitialUnavailable &&
                              state.timeline.isEmpty &&
                              state.helpOffers.isEmpty
                          ? state.loadError
                          : null);
                  final showBeaconContent =
                      state.beaconContentLoaded && !state.beaconUnavailable;

                  final layout = LayoutBuilder(
                    builder: (context, constraints) {
                      final windowClass = context.windowClass;
                      final bodyWidth =
                          constraints.maxWidth -
                          MediaQuery.paddingOf(context).horizontal;
                      final wideViewport =
                          windowClass == WindowClass.expanded &&
                          bodyWidth >= _splitMinWidth;
                      final showcase = _isShowcase(state);
                      final compactShowcase =
                          showcase && windowClass == WindowClass.compact;

                      Widget frame(
                        BeaconLobbyAccess? questions, {
                        required bool questionsPending,
                      }) {
                        final questionsSplit = questions?.canRead ?? false;
                        final isSplit =
                            !showcase &&
                            wideViewport &&
                            beaconViewUsesExpandedThreadSplit(
                              windowClass: windowClass,
                              showBeaconContent: showBeaconContent,
                              hasThreadRows: _hadThreadRowsAtLeastOnce,
                            );

                        _scheduleSplitEdgeHandling(isSplit: isSplit);

                        if (threadsState.isSuccess &&
                            isSplit &&
                            !_didApplyThreadsResolution) {
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (!mounted) return;
                            unawaited(
                              _applyThreadsResolution(threadsState),
                            );
                          });
                        }

                        // The split combines both menus in the toolbar.
                        Widget overflow() => beaconViewAppBarOverflow(
                          context: context,
                          state: state,
                          cubit: beaconViewCubit,
                          screenCubit: screenCubit,
                          l10n: l10n,
                          inRoomSurface:
                              isSplit ||
                              (!showcase &&
                                  _selectedSurface == BeaconSurface.room),
                          combineSplitPanes: isSplit,
                          onPreviewAsOthers: !showcase && state.isBeaconMine
                              ? () => _setPreviewAsOutsider(true)
                              : null,
                          roomCubit: context.read<ThreadHostCubit>().roomCubit,
                          onItemsTabRefresh: _refreshThreadsTab,
                          onActivityLog: () => unawaited(_openActivitySheet()),
                          onAuthorManageStatus: () async {
                            await beaconViewCubit.refreshClosureState();
                            if (!context.mounted) return;
                            await showBeaconViewUpdateStatusSheet(
                              context,
                              beaconViewCubit.state,
                              beaconViewCubit,
                              onOpenPeopleTab: () =>
                                  _switchToSurface(BeaconSurface.people),
                              onOpenGeneralThread: () =>
                                  unawaited(_openGeneralThread()),
                            );
                          },
                        );

                        var gateTheBody = false;

                        Widget body;
                        if (showInitialUnavailable) {
                          body = BeaconUnavailableBody(
                            load: state.load,
                            onRetry: () =>
                                unawaited(beaconViewCubit.retryInitialLoad()),
                            onGoBack: () =>
                                unawaited(_leaveBeaconView(context)),
                          );
                        } else if (initialError != null) {
                          // The same panel as every other screen whose load
                          // failed (#1110).
                          body = ScreenLoadErrorPanel(
                            details: describeScreenLoadError(
                              error: initialError,
                              l10n: l10n,
                            ),
                            onRetry: () =>
                                unawaited(beaconViewCubit.retryInitialLoad()),
                          );
                        } else {
                          final Widget content;
                          if (beaconPending) {
                            content = const SizedBox.shrink();
                          } else if (questionsSplit) {
                            content = _buildQuestionsSplitBody(
                              beaconState: state,
                              beaconViewCubit: beaconViewCubit,
                              screenCubit: screenCubit,
                              l10n: l10n,
                              bodyWidth: bodyWidth,
                            );
                          } else if (showcase) {
                            // Outsiders get no tab row: nothing to switch to
                            // until the author lets them in (#159, #104).
                            content = TenturaContentColumn(
                              child: BeaconShowcaseSurface(
                                beaconViewCubit: beaconViewCubit,
                                screenCubit: screenCubit,
                                isPreview: _previewAsOutsider,
                                titleInToolbar: wideViewport,
                                lifecycleInAppBar: !wideViewport,
                              ),
                            );
                          } else if (isSplit) {
                            content = _buildExpandedSplitBody(
                              beaconState: state,
                              beaconViewCubit: beaconViewCubit,
                              screenCubit: screenCubit,
                              l10n: l10n,
                              roomLease: roomLease,
                              bodyWidth: bodyWidth,
                            );
                          } else {
                            content = _buildTabbedContent(
                              beaconViewCubit: beaconViewCubit,
                              screenCubit: screenCubit,
                              beaconState: state,
                              isSplit: false,
                              roomLease: roomLease,
                            );
                          }
                          // The room is primary content wherever it is shown
                          // and opens; the gate keeps it mounted so it loads
                          // meanwhile. The gate wraps the scaffold below so the
                          // bar can read the same reveal as the body (#545).
                          gateTheBody = true;
                          body = content;
                        }

                        _maybeLoadPlan(
                          context.read<PlanCubit?>(),
                          insider:
                              showBeaconContent &&
                              !showcase &&
                              !state.isRoomAdmissionBlocked,
                        );

                        // Narrow windows: a plan page is a screen of its own,
                        // with its own top bar and back.
                        final planPage = _activePlanPage;
                        if (planPage != null &&
                            !isSplit &&
                            !showcase &&
                            showBeaconContent) {
                          return _buildPlanPage(planPage, state);
                        }

                        Widget screenFrame({
                          required Widget frameBody,
                          required bool phaseStatusVisible,
                        }) {
                          final loadingShell =
                              gateTheBody && !phaseStatusVisible;
                          final contentColumn = Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (showcase && _previewAsOutsider)
                                MaterialBanner(
                                  content: Text(l10n.beaconPreviewBanner),
                                  actions: [
                                    TextButton(
                                      onPressed: () =>
                                          _setPreviewAsOutsider(false),
                                      child: Text(l10n.beaconPreviewExit),
                                    ),
                                  ],
                                ),
                              if (state.showFollowDisclosure)
                                TenturaNotice.bar(
                                  message: l10n.followForwarderDisclosure(
                                    l10n.forwardReactionWatching,
                                  ),
                                  actionLabel: l10n.beaconViewBannerDismiss,
                                  onAction:
                                      beaconViewCubit.dismissFollowDisclosure,
                                ),
                              Expanded(child: frameBody),
                            ],
                          );

                          final browseDepth = _browseStackDepth(context.router);
                          final twoPanes = isSplit || questionsSplit;
                          // A wide toolbar has room for the title and status.
                          final wideTitle =
                              twoPanes || (showcase && wideViewport);

                          return BeaconRoomNavigationScope(
                            isRoomPresented:
                                !showcase &&
                                isBeaconRoomPresented(
                                  isSplit: isSplit,
                                  selectedSurface: _selectedSurface,
                                ),
                            roomLease: roomLease,
                            openGeneralAnchor: _openGeneralThread,
                            child: PopScope(
                              // Nested Request detail (e.g. child after Send) must
                              // stay poppable while a single open detail keeps the
                              // back sentinel so NOW/system leave runs the draft
                              // guard (#1105, #154).
                              canPop:
                                  (showcase && !_previewAsOutsider) ||
                                  (!showcase &&
                                      _selectedSurface == BeaconSurface.now &&
                                      browseDepth > 1),
                              onPopInvokedWithResult: (didPop, result) {
                                if (didPop) return;
                                if (_leaveNavigationInFlight) return;
                                // An open plan page handles the back itself.
                                if (_activePlanPage != null) return;
                                if (showcase) {
                                  _setPreviewAsOutsider(false);
                                  return;
                                }
                                if (_selectedSurface == BeaconSurface.room ||
                                    _selectedSurface == BeaconSurface.plan ||
                                    _selectedSurface == BeaconSurface.people) {
                                  _switchToSurface(BeaconSurface.now);
                                  return;
                                }
                                if (_selectedSurface == BeaconSurface.now) {
                                  unawaited(_leaveBeaconView(context));
                                }
                              },
                              child: Scaffold(
                                appBar: loadingShell
                                    ? beaconViewLoadingShellAppBar(
                                        context,
                                        onBack: () => unawaited(
                                          _leaveBeaconView(context),
                                        ),
                                        singleColumn:
                                            !wideViewport ||
                                            (showBeaconContent &&
                                                showcase &&
                                                !questionsSplit &&
                                                !questionsPending),
                                      )
                                    : TenturaTopBar.of(
                                        context,
                                        contentMaxWidth: twoPanes
                                            ? context.tt.chatPanesMaxWidth
                                            : null,
                                        leading: AutoLeadingWithFallback(
                                          fallbackPath: kPathMyWork,
                                          onPressed: () => unawaited(
                                            _leaveBeaconView(context),
                                          ),
                                        ),
                                        title:
                                            showBeaconContent &&
                                                (wideTitle ||
                                                    !showcase ||
                                                    compactShowcase)
                                            ? BeaconViewToolbarTitle(
                                                beacon: state.beacon,
                                                statusAfterTitle: wideTitle,
                                                status:
                                                    wideTitle ||
                                                        compactShowcase ||
                                                        _selectedSurface ==
                                                                BeaconSurface
                                                                    .now &&
                                                            state
                                                                .beacon
                                                                .isRequest &&
                                                            !_overviewTitleScrolledOff
                                                    ? beaconViewStatusSlots(
                                                        L10n.of(context)!,
                                                        state,
                                                      ).presentation
                                                    : null,
                                                onTap: showcase
                                                    ? null
                                                    : _showOverviewStart,
                                              )
                                            : const SizedBox.shrink(),
                                        actions: [
                                          if (showBeaconContent) overflow(),
                                        ],
                                        progress: TenturaTopBar.loadingBar(
                                          context,
                                          state.isLoading &&
                                              state.firstLoadDone,
                                        ),
                                      ),
                                body: SafeArea(
                                  // The resizing Scaffold has already subtracted
                                  // the keyboard from the body's view padding.
                                  maintainBottomViewPadding: true,
                                  child: contentColumn,
                                ),
                              ),
                            ),
                          );
                        }

                        if (!gateTheBody) {
                          return screenFrame(
                            frameBody: body,
                            phaseStatusVisible: true,
                          );
                        }

                        // Both pane headers reveal together with their content.
                        final roomExpected =
                            !showcase &&
                            !state.isRoomAdmissionBlocked &&
                            !_isLegacyThreadId(widget.threadId) &&
                            !(threadsState.isSuccess &&
                                _generalThread(threadsState) == null) &&
                            isBeaconRoomPresented(
                              isSplit: isSplit,
                              selectedSurface: _selectedSurface,
                            );
                        final room = context.read<ThreadHostCubit>().roomCubit;
                        final splitLayoutPending =
                            showBeaconContent &&
                            !showcase &&
                            wideViewport &&
                            !threadsState.isSuccess &&
                            !threadsState.hasError;
                        return StreamBuilder<void>(
                          stream: room?.stream,
                          builder: (context, _) =>
                              BlocBuilder<
                                BeaconHierarchyCubit,
                                BeaconHierarchyState
                              >(
                                builder: (context, hierarchy) {
                                  final hierarchyBlocks =
                                      requestHierarchyBlocksFirstLoad(
                                        showcase: showcase,
                                        isSplit: isSplit,
                                        nowSurfaceSelected:
                                            _selectedSurface ==
                                            BeaconSurface.now,
                                        hierarchyLoading: hierarchy.isLoading,
                                        hierarchyHasCapabilities:
                                            hierarchy.hasCapabilities,
                                        hierarchyCapabilitiesError:
                                            hierarchy.capabilitiesError,
                                      );
                                  return TenturaFirstLoadGate(
                                    progress: requestFirstLoadProgress(
                                      l10n: l10n,
                                      beacon: state,
                                      roomExpected: roomExpected,
                                      roomFirstLoadDone:
                                          room?.state.firstLoadDone ??
                                          !roomExpected,
                                      hierarchyBlocks: hierarchyBlocks,
                                    ),
                                    // Timeout may reveal other partial data,
                                    // but child/forward reads must finish first.
                                    revealOnTimeout:
                                        !hierarchy.isLoading &&
                                        !state.forwardsLoading,
                                    ready:
                                        state.firstLoadDone &&
                                        (room?.state.firstLoadDone ??
                                            !roomExpected) &&
                                        !splitLayoutPending &&
                                        !questionsPending &&
                                        (showcase ||
                                            (!isSplit &&
                                                _selectedSurface !=
                                                    BeaconSurface.now) ||
                                            (!hierarchy.isLoading &&
                                                (hierarchy.hasCapabilities ||
                                                    hierarchy
                                                            .capabilitiesError !=
                                                        null))),
                                    onRetry: () => unawaited(
                                      beaconViewCubit.retryInitialLoad(),
                                    ),
                                    frameBuilder: (_, revealed, gated) =>
                                        screenFrame(
                                          frameBody: gated,
                                          phaseStatusVisible: revealed,
                                        ),
                                    child: body,
                                  );
                                },
                              ),
                        );
                      }

                      // Someone who is not inside yet has no Discussion; on
                      // a wide screen Questions takes its place when the
                      // server lets them read it.
                      return showcase &&
                              wideViewport &&
                              !_previewAsOutsider &&
                              state.beacon.isRequest
                          ? BeaconLobbyAccessScope(
                              beaconId: state.beacon.id,
                              standing: beaconLobbyStanding(state),
                              builder: (_, access, {required pending}) =>
                                  frame(access, questionsPending: pending),
                            )
                          : frame(null, questionsPending: false);
                    },
                  );
                  return HomeRailFrame(
                    selectedTab: _railTab,
                    child: layout,
                  );
                },
              );
            },
          );
        },
      ),
    );
  }
}
