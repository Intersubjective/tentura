import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/attention_case.dart';
import 'package:tentura/domain/attention/attention_dismissible_membership.dart';
import 'package:tentura/domain/attention/entity/attention_clear.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/attention/entity/feedback_prompt.dart';
import 'package:tentura/domain/attention/for_you_stream_entries.dart';
import 'package:tentura/domain/attention/request_card_room_attention.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_room_hints_repository.dart';
import 'package:tentura/domain/entity/author_invite.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/attention/attention_actor_ids.dart';
import 'package:tentura/domain/contacts/contact_name_overlay.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/inbox/ui/bloc/inbox_cubit.dart';
import 'package:tentura/features/statement/ui/bloc/feedback_prompt_cubit.dart';
import 'package:tentura/features/statement/ui/bloc/statement_activity_cubit.dart';
import 'package:tentura/features/statement/ui/widget/feedback_picker_sheet.dart';
import 'package:tentura/features/statement/ui/widget/managed_statement_card.dart';
import 'package:tentura/features/statement/ui/widget/statement_activity_sheet.dart';
import 'package:tentura/features/updates/domain/entity/prompt_projection.dart';
import 'package:tentura/domain/attention/plan_receipt_event_type.dart';
import 'package:tentura/features/updates/updates_receipt_display_copy.dart';
import 'package:tentura/features/updates/ui/bloc/updates_feed_cubit.dart';
import 'package:tentura/features/updates/ui/widget/invite_accepted_receipt_card.dart';
import 'package:tentura/features/updates/ui/widget/updates_day_groups.dart';
import 'package:tentura/features/updates/ui/widget/updates_feed_day_header.dart';
import 'package:tentura/features/updates/ui/widget/updates_feed_pane.dart';
import 'package:tentura/features/updates/ui/widget/updates_feed_tile.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/updates/ui/widget/updates_refresh_error_banner.dart';
import 'package:tentura/features/attention/ui/widget/request_attention_timeline_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/widget/first_load_gate.dart';
import 'package:tentura/ui/widget/undo_snack_bar.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../../domain/entity/inbox_item.dart';
import '../bloc/activity_feedback_host.dart';
import '../bloc/activity_offers_cubit.dart';
import '../bloc/activity_quiet_cubit.dart';
import '../../domain/entity/inbox_provenance.dart';
import 'inbox_card_actions.dart';
import 'linked_person_forward_card.dart';
import 'activity_forward_outcome_copy.dart';
import 'activity_invite_card.dart';
import 'rejection_dialog.dart';
import 'post_attention_row.dart';
import 'request_attention_card.dart';
import 'request_attention_card_mapper.dart';
import 'tombstone_row.dart';
import 'activity_filter_pane.dart';
import 'activity_for_you_header_count.dart';
import 'for_you_empty_state.dart';

/// Activity redesign body: pinned offers, then activity-surface stream (§5).
class ActivityStreamView extends StatefulWidget {
  const ActivityStreamView({
    this.scrollController,
    this.pageTitleKey,
    this.titleTrailing,
    this.summary,
    this.statements,
    this.feedback,
    this.quiet,
    super.key,
  });

  final ScrollController? scrollController;
  final GlobalKey? pageTitleKey;
  final Widget? titleTrailing;

  /// Told [activitySummary], for the filters beside the stream.
  final ValueNotifier<String?>? summary;

  /// Gives receipts about statements their content. Without it they are left
  /// out, like any whose content the server refuses.
  final StatementActivityCubit? statements;

  /// Answers feedback cards. Without it they are left out.
  final FeedbackPromptCubit? feedback;

  /// The group of quiet forwards at the end. Without it there is none.
  final ActivityQuietCubit? quiet;

  /// One bounded offer card height (UNIT 15); scroll past → held-back live arrivals.
  static const scrolledAwayThreshold = 180.0;

  static const demotionMotionDuration = Duration(milliseconds: 225);

  @override
  State<ActivityStreamView> createState() => _ActivityStreamViewState();
}

class _ActivityStreamViewState extends State<ActivityStreamView>
    with WidgetsBindingObserver {
  late final ScrollController _scrollController;
  var _ownsScrollController = false;
  final _offerSnapshot = <String, InboxItem>{};
  final _exitingOffers = <String, InboxItem>{};
  final _enteringForwardBeacons = <String>{};

  /// Post arrivals the viewer has removed, by Post, while the feed may still
  /// hold them.
  final _removedArrivals = <String, AttentionReceipt>{};
  final _forwardRowKeys = <String, GlobalKey>{};

  /// Where the keyboard focus goes when a statement disappears under it.
  final _headingFocus = FocusNode(debugLabel: 'Activity heading');
  final _rowFocus = <String, FocusNode>{};

  /// The stream as last built, from the top.
  List<AttentionReceipt> _shownReceipts = const [];

  /// The rows below the open statement, as of when its card was last there.
  List<String> _belowOpened = const [];

  var _statementState = const StatementActivityState();
  StreamSubscription<StatementActivityState>? _statementSub;

  var _feedbackState = const FeedbackPromptState();
  StreamSubscription<FeedbackPromptState>? _feedbackSub;

  var _quietState = const ActivityQuietState();
  StreamSubscription<ActivityQuietState>? _quietSub;

  /// Where a card that was put away can still be brought back.
  ScaffoldMessengerState? _undoMessenger;

  var _lastScrolledAway = false;
  StreamSubscription<String>? _demotedSub;

  /// The stream knows its counts as it is built, too late for what stands
  /// beside it in the same frame.
  void _tellSummary(String? summary) {
    if (widget.summary == null || widget.summary!.value == summary) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.summary?.value = summary;
    });
  }

  @override
  void initState() {
    super.initState();
    if (widget.scrollController != null) {
      _scrollController = widget.scrollController!;
    } else {
      _scrollController = ScrollController();
      _ownsScrollController = true;
    }
    WidgetsBinding.instance.addObserver(this);
    if (widget.statements case final statements?) {
      _statementState = statements.state;
      _statementSub = statements.stream.listen(_onStatements);
    }
    if (widget.feedback case final feedback?) {
      _feedbackState = feedback.state;
      _feedbackSub = feedback.stream.listen(_onFeedback);
    }
    if (widget.quiet case final quiet?) {
      _quietState = quiet.state;
      _quietSub = quiet.stream.listen(_onQuiet);
    }
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _demotedSub = context.read<ActivityOffersCubit>().demotedBeaconIds.listen(
        _onDemotedBeacon,
      );
      _syncScrollAwayFromOffset();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      setState(() {});
    }
  }

  FocusNode _rowFocusNode(String receiptId) => _rowFocus.putIfAbsent(
    receiptId,
    // Only marks the row: the focus itself goes to a control inside it.
    () => FocusNode(debugLabel: 'Activity row', skipTraversal: true),
  );

  /// The rows below the one of [notice]; empty when it has none.
  List<String> _rowsBelow(StatementNotice notice) => [
    for (final receipt
        in _shownReceipts
            .skipWhile((receipt) => receipt.statementNotice != notice)
            .skip(1))
      receipt.id,
  ];

  /// Focuses the first of [rows] that is still there, or else the heading.
  void _focusFirstOf(List<String> rows) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Activity may be loading again, for another account.
      final node = [
        for (final id in rows) ?_rowFocus[id],
        _headingFocus,
      ].where((node) => node.context?.mounted ?? false).firstOrNull;
      if (!mounted || node == null) return;
      FocusTraversalPolicy.defaultTraversalRequestFocusCallback(
        node.traversalDescendants.firstOrNull ?? node,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      );
    });
  }

  /// Runs before the rows of lost cards are rebuilt away.
  void _onStatements(StatementActivityState current) {
    final previous = _statementState;
    for (final receipt in _shownReceipts) {
      final notice = receipt.statementNotice;
      if (notice == null) continue;
      if (notice == previous.opened?.notice) _belowOpened = _rowsBelow(notice);
      if (!current.cards.containsKey(notice) &&
          (_rowFocus[receipt.id]?.hasFocus ?? false)) {
        _focusFirstOf(_rowsBelow(notice));
      }
    }
    setState(() => _statementState = current);
    if (previous.opened == null && current.opened != null) {
      unawaited(_showOpenedStatement());
    }
    if (current.isRefused && !previous.isRefused) {
      showSnackBar(
        context,
        text: L10n.of(context)!.profileStatementUnavailable,
        isError: true,
      );
      widget.statements?.refusalShown();
    }
  }

  Future<void> _showOpenedStatement() async {
    final statements = widget.statements;
    if (statements == null) return;
    _belowOpened = const [];
    await showStatementActivitySheet(context, statements);
    if (statements.state.opened != null) {
      // A person closed it, and the sheet has given the focus back.
      statements.closeOpened();
    } else {
      _focusFirstOf(_belowOpened);
    }
  }

  void _onFeedback(FeedbackPromptState current) {
    final feedback = widget.feedback;
    if (feedback == null) return;
    final previous = _feedbackState;
    setState(() => _feedbackState = current);
    if (previous.picker == null && current.picker != null) {
      unawaited(
        // Whoever closed it, nothing is open any more.
        showFeedbackPicker(
          context,
          feedback,
        ).then((_) => feedback.closePicker()),
      );
    }
    if (current.putAway != previous.putAway) {
      if (current.putAway case final putAway?) {
        _offerUndo(feedback, putAway);
      } else {
        _withdrawUndo();
      }
    }
    if (current.notice case final notice? when notice != previous.notice) {
      final l10n = L10n.of(context)!;
      showSnackBar(
        context,
        text: switch (notice) {
          FeedbackPromptNotice.unavailable => l10n.feedbackUnavailable,
          FeedbackPromptNotice.failed => l10n.statementsActionFailed,
          FeedbackPromptNotice.notUndone => l10n.inboxDismissAllUndoFailed,
        },
        isError: true,
      );
      feedback.noticeShown();
    }
  }

  void _onQuiet(ActivityQuietState current) {
    final previous = _quietState;
    setState(() => _quietState = current);
    // Its end may be on screen without any scrolling.
    if (current.isExpanded &&
        (!previous.isExpanded ||
            current.forwards.length > previous.forwards.length)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadMoreWhenNeeded();
      });
    }
  }

  void _offerUndo(FeedbackPromptCubit feedback, FeedbackPutAway putAway) {
    final l10n = L10n.of(context)!;
    // Not that of the picker, which is about to go.
    final messenger = ScaffoldMessenger.of(context);
    final bar = showUndoSnackBar(
      context,
      messenger: messenger,
      text: switch (putAway.choice) {
        FeedbackChoice.later => l10n.feedbackPaused,
        FeedbackChoice.dismiss => l10n.feedbackDismissed,
      },
      onUndo: () => unawaited(feedback.undo(putAway)),
    );
    if (bar == null) return;
    _undoMessenger = messenger;
    unawaited(
      bar.closed.then((_) {
        // Another card may have been put away since.
        if (feedback.state.putAway == putAway) _undoMessenger = null;
      }),
    );
  }

  void _withdrawUndo() {
    final messenger = _undoMessenger;
    _undoMessenger = null;
    if (messenger != null && messenger.mounted) messenger.clearSnackBars();
  }

  void _syncScrollAwayFromOffset() {
    if (!_scrollController.hasClients) return;
    final scrolledAway =
        _scrollController.offset > ActivityStreamView.scrolledAwayThreshold;
    _lastScrolledAway = scrolledAway;
    context.read<ActivityOffersCubit>().setScrolledAway(scrolledAway);
  }

  void _onScroll() {
    _loadMoreWhenNeeded();
    if (!_scrollController.hasClients) return;
    final scrolledAway =
        _scrollController.offset > ActivityStreamView.scrolledAwayThreshold;
    if (scrolledAway == _lastScrolledAway) return;
    _lastScrolledAway = scrolledAway;
    context.read<ActivityOffersCubit>().setScrolledAway(scrolledAway);
  }

  void _rememberOffers(ActivityOffersState offersState) {
    for (final item in offersState.items) {
      _offerSnapshot[item.beaconId] = item;
    }
  }

  VoidCallback _takeOutArrival(AttentionReceipt receipt) {
    final beaconId = receipt.beaconId ?? '';
    setState(() => _removedArrivals[beaconId] = receipt);
    return () {
      if (mounted) setState(() => _removedArrivals.remove(beaconId));
    };
  }

  /// Whether [receipt] still tells of the arrival the viewer removed, and not
  /// of something newer about that Post.
  bool _isRemovedArrival(AttentionReceipt receipt) {
    final removed = _removedArrivals[receipt.beaconId]?.latestPreviewEvent;
    return removed != null && removed.id == receipt.latestPreviewEvent?.id;
  }

  /// Once the feed no longer holds an arrival, it may bring it back.
  void _forgetGoneArrivals(UpdatesFeedState streamState) {
    if (_removedArrivals.isEmpty) return;
    final held = streamState.items.where(_isRemovedArrival);
    final heldIds = {for (final receipt in held) receipt.beaconId};
    _removedArrivals.removeWhere((beaconId, _) => !heldIds.contains(beaconId));
  }

  void _onDemotedBeacon(String beaconId) {
    final item = _offerSnapshot[beaconId];
    if (item != null) {
      setState(() => _exitingOffers[beaconId] = item);
      final animate = !MediaQuery.disableAnimationsOf(context);
      if (!animate) {
        _finishPinnedExit(beaconId);
      }
    }
    unawaited(_refreshStreamAfterDemotion(beaconId));
  }

  Future<void> _refreshStreamAfterDemotion(String beaconId) async {
    final streamCubit = context.read<UpdatesFeedCubit>();
    await streamCubit.refresh();
    if (!mounted) return;
    await _resolveDemotedForwardPlacement(beaconId);
  }

  void _finishPinnedExit(String beaconId) {
    if (!_exitingOffers.containsKey(beaconId)) return;
    setState(() => _exitingOffers.remove(beaconId));
  }

  void _finishForwardReveal(String beaconId) {
    if (!_enteringForwardBeacons.contains(beaconId)) return;
    setState(() => _enteringForwardBeacons.remove(beaconId));
  }

  AttentionReceipt? _forwardReceiptForBeacon(
    UpdatesFeedState streamState,
    String beaconId,
  ) {
    for (final receipt in streamState.items) {
      if (receipt.itemKind != AttentionItemKind.forward) continue;
      if (receipt.beaconId == beaconId) return receipt;
    }
    return null;
  }

  bool _isForwardRowInViewport(String beaconId) {
    final key = _forwardRowKeys[beaconId];
    final rowContext = key?.currentContext;
    if (rowContext == null) return false;
    final renderObject = rowContext.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return false;

    final scrollContext = _scrollController.position.context.storageContext;
    final scrollBox = scrollContext.findRenderObject();
    if (scrollBox is! RenderBox || !scrollBox.hasSize) return false;

    final rowTop = renderObject.localToGlobal(Offset.zero).dy;
    final rowBottom = rowTop + renderObject.size.height;
    final viewTop = scrollBox.localToGlobal(Offset.zero).dy;
    final viewBottom = viewTop + scrollBox.size.height;
    return rowBottom > viewTop && rowTop < viewBottom;
  }

  Future<void> _resolveDemotedForwardPlacement(String beaconId) async {
    final streamCubit = context.read<UpdatesFeedCubit>();
    final offersCubit = context.read<ActivityOffersCubit>();

    for (var pass = 0; pass < 40 && mounted; pass++) {
      final receipt = _forwardReceiptForBeacon(streamCubit.state, beaconId);
      if (receipt == null) {
        if (!streamCubit.state.hasNextPage) break;
        await streamCubit.loadNextPage();
        await _waitForLayout();
        continue;
      }

      await _waitForLayout();
      if (!mounted) return;
      if (_isForwardRowInViewport(beaconId)) {
        final animate = !MediaQuery.disableAnimationsOf(context);
        if (animate) {
          setState(() => _enteringForwardBeacons.add(beaconId));
        }
        return;
      }
      offersCubit.stageMovedToStreamNudge(beaconId);
      return;
    }

    if (mounted &&
        _forwardReceiptForBeacon(streamCubit.state, beaconId) != null) {
      offersCubit.stageMovedToStreamNudge(beaconId);
    }
  }

  Future<void> _waitForLayout() async {
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) {
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  Future<void> _scrollToForwardBeacon(String beaconId) async {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final streamCubit = context.read<UpdatesFeedCubit>();
    for (var pass = 0; pass < 40 && mounted; pass++) {
      await _waitForLayout();
      final key = _forwardRowKeys[beaconId];
      final rowContext = key?.currentContext;
      if (rowContext != null && rowContext.mounted) {
        await Scrollable.ensureVisible(
          rowContext,
          duration: disableAnimations
              ? Duration.zero
              : const Duration(milliseconds: 300),
          alignment: 0.1,
        );
        return;
      }
      if (_forwardReceiptForBeacon(streamCubit.state, beaconId) == null &&
          streamCubit.state.hasNextPage) {
        await streamCubit.loadNextPage();
        continue;
      }
      if (_forwardReceiptForBeacon(streamCubit.state, beaconId) != null) {
        await _waitForLayout();
        final retryContext = _forwardRowKeys[beaconId]?.currentContext;
        if (retryContext != null && retryContext.mounted) {
          await Scrollable.ensureVisible(
            retryContext,
            duration: disableAnimations
                ? Duration.zero
                : const Duration(milliseconds: 300),
            alignment: 0.1,
          );
          return;
        }
        if (_scrollController.hasClients) {
          final position = _scrollController.position;
          if (position.pixels < position.maxScrollExtent) {
            final stepTarget =
                (position.pixels + position.viewportDimension * 0.85).clamp(
                  0.0,
                  position.maxScrollExtent,
                );
            if (disableAnimations) {
              _scrollController.jumpTo(stepTarget);
            } else {
              await _scrollController.animateTo(
                stepTarget,
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeOut,
              );
            }
            continue;
          }
          // Lazy stream rows may still be unbuilt at max extent; nudge once more.
          if (_forwardRowKeys[beaconId]?.currentContext == null &&
              position.maxScrollExtent > 0) {
            if (disableAnimations) {
              _scrollController.jumpTo(position.maxScrollExtent);
            } else {
              await _scrollController.animateTo(
                position.maxScrollExtent,
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeOut,
              );
            }
            continue;
          }
        }
        return;
      }
      break;
    }
  }

  void _onNewItemsPillTap() {
    _scrollController.animateTo(
      0,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
    context.read<ActivityOffersCubit>().revealHeldBack();
  }

  void _loadMoreWhenNeeded() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (position.pixels < position.maxScrollExtent - context.tt.sectionGap) {
      return;
    }
    // The open group is what ends here. More rows above it would push it away.
    if (_quietState.isExpanded && _quietState.nextCursor != null) {
      unawaited(widget.quiet?.loadMore());
      return;
    }
    final offers = context.read<ActivityOffersCubit>().state;
    if (offers.hasMore) {
      unawaited(context.read<ActivityOffersCubit>().loadMore());
      return;
    }
    unawaited(context.read<UpdatesFeedCubit>().loadNextPage());
  }

  Future<void> _refreshBoth() async {
    await Future.wait<void>([
      context.read<ActivityOffersCubit>().loadFirst(),
      context.read<UpdatesFeedCubit>().refresh(),
      ?widget.statements?.refresh(),
      ?widget.quiet?.refresh(),
    ]);
  }

  GlobalKey _forwardRowKey(String beaconId) =>
      _forwardRowKeys.putIfAbsent(beaconId, GlobalKey.new);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_demotedSub?.cancel());
    unawaited(_statementSub?.cancel());
    unawaited(_feedbackSub?.cancel());
    unawaited(_quietSub?.cancel());
    // The bar outlives this page, but the tree is locked now.
    scheduleMicrotask(_withdrawUndo);
    _headingFocus.dispose();
    for (final node in _rowFocus.values) {
      node.dispose();
    }
    _scrollController.removeListener(_onScroll);
    if (_ownsScrollController) {
      _scrollController.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<ActivityOffersCubit, ActivityOffersState>(
      listenWhen: (previous, current) =>
          current.pendingMovedToStreamBeaconId != null &&
          previous.pendingMovedToStreamBeaconId !=
              current.pendingMovedToStreamBeaconId,
      listener: (context, state) {
        final beaconId = state.pendingMovedToStreamBeaconId;
        if (beaconId == null) return;
        final l10n = L10n.of(context)!;
        showSnackBar(
          context,
          text: l10n.activityMovedToStream,
          action: SnackBarAction(
            label: l10n.activityShowInStream,
            onPressed: () => unawaited(_scrollToForwardBeacon(beaconId)),
          ),
        );
        context.read<ActivityOffersCubit>().clearMovedToStreamNudge();
      },
      child: BlocBuilder<ActivityOffersCubit, ActivityOffersState>(
        builder: (context, offersState) {
          _rememberOffers(offersState);
          return BlocBuilder<UpdatesFeedCubit, UpdatesFeedState>(
            builder: (context, streamState) {
              _forgetGoneArrivals(streamState);
              return TenturaFirstLoadGate(
                ready: offersState.firstLoadDone && streamState.firstLoadDone,
                // Either first read failing ends the wait in the shared
                // error panel instead of an endless spinner (#1110).
                error: offersState.pageLoadError ?? streamState.refreshError,
                onRetry: () => unawaited(_refreshBoth()),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    _ActivityStreamScrollBody(
                      scrollController: _scrollController,
                      pageTitleKey: widget.pageTitleKey,
                      titleTrailing: widget.titleTrailing,
                      offersState: offersState,
                      streamState: streamState,
                      onRefresh: _refreshBoth,
                      exitingOffers: _exitingOffers,
                      onPinnedExitComplete: _finishPinnedExit,
                      enteringForwardBeacons: _enteringForwardBeacons,
                      onForwardRevealComplete: _finishForwardReveal,
                      isRemovedArrival: _isRemovedArrival,
                      onTakeOutArrival: _takeOutArrival,
                      forwardRowKeyFor: _forwardRowKey,
                      statementCards: _statementState.cards,
                      onOpenStatement: (notice) =>
                          unawaited(widget.statements?.open(notice)),
                      feedback: widget.feedback,
                      isFeedbackSending: _feedbackState.isSending,
                      headingFocusNode: _headingFocus,
                      rowFocusNodeFor: _rowFocusNode,
                      onShown: (receipts) => _shownReceipts = receipts,
                      onSummary: _tellSummary,
                      quiet: widget.quiet,
                      quietState: _quietState,
                    ),
                    if (offersState.heldBackIds.isNotEmpty)
                      _ActivityNewItemsPill(
                        count: offersState.heldBackIds.length,
                        onTap: _onNewItemsPillTap,
                      ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _ActivityNewItemsPill extends StatelessWidget {
  const _ActivityNewItemsPill({
    required this.count,
    required this.onTap,
  });

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;

    return PositionedDirectional(
      top: tt.tightGap,
      start: tt.listRowPadding.left,
      end: tt.listRowPadding.right,
      child: Center(
        child: Semantics(
          identifier: TestIds.activityNewItemsPill,
          child: FilledButton.tonal(
            onPressed: onTap,
            style: FilledButton.styleFrom(
              backgroundColor: tt.selection,
              foregroundColor: tt.onSelection,
              minimumSize: Size(0, tt.filterChipHeight),
              padding: EdgeInsets.symmetric(horizontal: tt.rowGap),
              shape: const StadiumBorder(),
              tapTargetSize: MaterialTapTargetSize.padded,
              visualDensity: VisualDensity.standard,
            ),
            child: Text(l10n.activityNewItemsPill(count)),
          ),
        ),
      ),
    );
  }
}

class _ActivityStreamScrollBody extends StatelessWidget {
  const _ActivityStreamScrollBody({
    required this.scrollController,
    required this.pageTitleKey,
    required this.titleTrailing,
    required this.offersState,
    required this.streamState,
    required this.onRefresh,
    required this.exitingOffers,
    required this.onPinnedExitComplete,
    required this.enteringForwardBeacons,
    required this.onForwardRevealComplete,
    required this.isRemovedArrival,
    required this.onTakeOutArrival,
    required this.forwardRowKeyFor,
    required this.statementCards,
    required this.onOpenStatement,
    required this.feedback,
    required this.isFeedbackSending,
    required this.headingFocusNode,
    required this.rowFocusNodeFor,
    required this.onShown,
    required this.onSummary,
    required this.quiet,
    required this.quietState,
  });

  final ScrollController scrollController;
  final GlobalKey? pageTitleKey;
  final Widget? titleTrailing;
  final ActivityOffersState offersState;
  final UpdatesFeedState streamState;
  final Future<void> Function() onRefresh;
  final Map<String, InboxItem> exitingOffers;
  final void Function(String beaconId) onPinnedExitComplete;
  final Set<String> enteringForwardBeacons;
  final void Function(String beaconId) onForwardRevealComplete;
  final GlobalKey Function(String beaconId) forwardRowKeyFor;
  final bool Function(AttentionReceipt receipt) isRemovedArrival;
  final VoidCallback Function(AttentionReceipt receipt) onTakeOutArrival;
  final Map<StatementNotice, StatementNoticeCard> statementCards;
  final void Function(StatementNotice notice) onOpenStatement;
  final FeedbackPromptCubit? feedback;
  final bool isFeedbackSending;
  final FocusNode headingFocusNode;
  final FocusNode Function(String receiptId) rowFocusNodeFor;

  /// Told the rows of the stream, from the top, each time they are built.
  final void Function(List<AttentionReceipt> receipts) onShown;
  final ValueChanged<String?> onSummary;

  final ActivityQuietCubit? quiet;
  final ActivityQuietState quietState;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final now = DateTime.now();
    final streamCubit = context.read<UpdatesFeedCubit>();
    final inboxCubit = context.read<InboxCubit>();
    final animateMotion = !MediaQuery.disableAnimationsOf(context);

    final placement = computeInvitePromptPinPlacement(
      items: streamState.items,
      state: streamState,
      now: now,
    );
    final chronologicalItems = streamState.items
        .where((r) => !placement.liftedReceiptIds.contains(r.id))
        .where((r) => !isRemovedArrival(r))
        // Not counted either: there is nothing to show for it.
        .where(
          (r) =>
              r.statementNotice == null ||
              statementCards.containsKey(r.statementNotice),
        )
        .where(
          (r) =>
              !r.isFeedbackCard ||
              (feedback != null && r.feedbackPrompt != null),
        )
        .toList(growable: false);
    // One representative per Request (§6). The pinned zone is a Request's
    // representative while it is in it — including while it is animating out,
    // or a demoted Request would briefly wear two surfaces at once.
    final entries = forYouStreamEntries(
      receipts: chronologicalItems,
      pinnedBeaconIds: {
        for (final item in offersState.items) item.beaconId,
        ...exitingOffers.keys,
      },
    );
    final entryByReceiptId = {
      for (final entry in entries) entry.receipt.id: entry,
    };
    final dayGroups = groupUpdatesByLocalDay([
      for (final entry in entries) entry.receipt,
    ]);
    onShown([for (final (_, receipts) in dayGroups) ...receipts]);
    final visiblePinnedCount = offersState.items.length + exitingOffers.length;
    final pinnedZoneHasRows = activityForYouPinnedZoneHasRows(
      offersState: offersState,
      visiblePinnedCount: visiblePinnedCount,
      pinnedPromptRows: placement.pinnedReceipts.isNotEmpty,
    );

    final forYouCount = activityForYouHeaderCount(
      offersState: offersState,
      visiblePinnedCount: visiblePinnedCount,
      pinnedPromptCount: offersState.pageLoadFailed
          ? 0
          : placement.pinnedReceipts.length,
    );
    final summary = activitySummary(
      l10n,
      forYou: forYouCount,
      updates: entries.length,
    );
    onSummary(summary);
    // InboxScreen already insets the entire content column.
    final slivers = <Widget>[
      if (pageTitleKey case final key?)
        TenturaPageTitle.sliver(
          key: key,
          title: l10n.inbox,
          titleFocusNode: headingFocusNode,
          trailing: titleTrailing,
          subtitle: summary,
        )
      else
        // Beside the filter pane, which has the heading: only what is focused
        // when the row in focus goes.
        SliverToBoxAdapter(
          child: Focus(
            focusNode: headingFocusNode,
            skipTraversal: true,
            child: const SizedBox(height: TenturaSpacing.topBarToTitle),
          ),
        ),
      if (pinnedZoneHasRows)
        SliverToBoxAdapter(
          child: TenturaSectionHeader(
            spacing: SectionSpacing.separated,
            label: l10n.activityForYouTitle,
            count: forYouCount,
            semanticsIdentifier: TestIds.activityForYouHeader,
          ),
        ),
      if (offersState.pageLoadFailed)
        SliverToBoxAdapter(
          child: UpdatesRefreshErrorRow(
            onRetry: () => unawaited(
              context.read<ActivityOffersCubit>().loadFirst(),
            ),
          ),
        )
      else ...[
        if (placement.pinnedReceipts.isNotEmpty)
          // Each card brings the gap under it, also before the next kind.
          SliverList.builder(
            itemCount: placement.pinnedReceipts.length,
            itemBuilder: (context, index) => Padding(
              padding: EdgeInsets.only(bottom: tt.cardGap),
              child: _ActivityStreamPromptPin(
                receipt: placement.pinnedReceipts[index],
                streamCubit: streamCubit,
              ),
            ),
          ),
        SliverList.separated(
          itemCount: offersState.items.length + exitingOffers.length,
          separatorBuilder: (_, _) => SizedBox(height: tt.cardGap),
          itemBuilder: (context, index) {
            if (index < offersState.items.length) {
              final item = offersState.items[index];
              final showDot =
                  offersState.unseenQueryComplete &&
                  offersState.unseenBeaconIds.contains(item.beaconId);
              final inviteId = offersState.inviteIdByBeacon[item.beaconId];
              final invite = inviteId == null
                  ? null
                  : offersState.invites[inviteId];
              return KeyedSubtree(
                key: ValueKey('offer-${item.beaconId}'),
                child: inviteId != null
                    ? _PinnedInviteCard(
                        item: item,
                        invite: invite,
                        inviter: invite == null
                            ? null
                            : offersState.inviters[invite.inviterId],
                      )
                    : _PinnedRequestCard(
                        item: item,
                        inboxCubit: inboxCubit,
                        showUnseenDot: showDot,
                        eventsMeta: offersState.eventsByBeacon[item.beaconId],
                        actors: offersState.actors,
                        declinedInvite: offersState.declinedInviteBeacons
                            .contains(item.beaconId),
                      ),
              );
            }
            final exitEntry = exitingOffers.entries.elementAt(
              index - offersState.items.length,
            );
            final beaconId = exitEntry.key;
            final item = exitEntry.value;
            final showDot =
                offersState.unseenQueryComplete &&
                offersState.unseenBeaconIds.contains(beaconId);
            final card = _PinnedRequestCard(
              item: item,
              inboxCubit: inboxCubit,
              showUnseenDot: showDot,
              eventsMeta: offersState.eventsByBeacon[beaconId],
              actors: offersState.actors,
              declinedInvite: offersState.declinedInviteBeacons.contains(
                beaconId,
              ),
            );
            return KeyedSubtree(
              key: ValueKey('offer-exit-$beaconId'),
              child: _ActivitySizeFadeCollapse(
                animate: animateMotion,
                onComplete: () => onPinnedExitComplete(beaconId),
                child: card,
              ),
            );
          },
        ),
        if (offersState.hasMore)
          SliverToBoxAdapter(
            child: offersState.loadingMore
                ? const UpdatesLoadMoreIndicator()
                : const SizedBox.shrink(),
          ),
      ],
      SliverToBoxAdapter(
        child: TenturaAnimatedHeight(
          child: streamState.hasRefreshError
              ? UpdatesRefreshErrorRow(
                  onRetry: () => unawaited(streamCubit.refresh()),
                )
              : const SizedBox.shrink(),
        ),
      ),
      // U16c-1 / §4 — the empty stream, in one of three voices. It is **not**
      // rendered while the surface is still loading or has failed to refresh:
      // §4's _Avoid_ line forbids celebrating a clear surface while loading or
      // offline, and a spinner replaced by "nothing new" is exactly that.
      if (shouldShowForYouEmptyState(
        // An invite prompt above still offers an action, so the surface is
        // not «caught up» (#721), as on Updates.
        hasRows:
            dayGroups.isNotEmpty ||
            streamState.hasNextPage ||
            placement.pinnedReceipts.isNotEmpty,
        isLoading: streamState.isLoading || offersState.isLoading,
        hasError: streamState.hasRefreshError || offersState.pageLoadFailed,
      ))
        SliverToBoxAdapter(
          // D18 — the cleared state rewards the completion, and after an
          // explicit sweep it states the number that sweep actually cleared.
          // The sweep runs from the app bar, outside this subtree, so the
          // attention owner is what carries its result here.
          child: StreamBuilder<AttentionDismissAllResult?>(
            stream: GetIt.I<AttentionCase>().lastSweepOutcome,
            builder: (context, snapshot) => ForYouEmptyState(
              kind: forYouEmptyKind(
                // For You carries no filter control today; the state exists
                // because §4 names three, and it is wired here rather than
                // inlined so a filter gains its copy by passing `true`.
                hasActiveFilter: false,
                hasPinnedZone: pinnedZoneHasRows,
                wasClearedHere: forYouSweptHere(snapshot.data),
              ),
              hasPinnedZone: pinnedZoneHasRows,
              lastSweep: snapshot.data,
            ),
          ),
        ),
      for (final (day, receipts) in dayGroups)
        SliverMainAxisGroup(
          key: ValueKey(day),
          slivers: [
            SliverToBoxAdapter(
              child: UpdatesFeedDayHeader(day: day, inset: false),
            ),
            TenturaTechCard.sliver(
              sliver: SliverList.builder(
                itemCount: receipts.length,
                itemBuilder: (context, index) {
                  final receipt = receipts[index];
                  return _ActivityStreamCell(
                    receipt: receipt,
                    entry: entryByReceiptId[receipt.id],
                    showDividerBelow: index < receipts.length - 1,
                    streamCubit: streamCubit,
                    inboxCubit: inboxCubit,
                    enteringForwardBeacons: enteringForwardBeacons,
                    onForwardRevealComplete: onForwardRevealComplete,
                    onTakeOutArrival: onTakeOutArrival,
                    forwardRowKeyFor: forwardRowKeyFor,
                    statementCard: statementCards[receipt.statementNotice],
                    onOpenStatement: onOpenStatement,
                    feedback: feedback,
                    isFeedbackSending: isFeedbackSending,
                    focusNode: rowFocusNodeFor(receipt.id),
                    animateMotion: animateMotion,
                  );
                },
              ),
            ),
          ],
        ),
      if (streamState.hasNextPage)
        const SliverToBoxAdapter(child: UpdatesLoadMoreIndicator()),
      if (quiet case final quiet? when quietState.forwards.isNotEmpty)
        _quietGroup(context, quiet),
    ];

    return RefreshIndicator.adaptive(
      onRefresh: onRefresh,
      child: CustomScrollView(
        controller: scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: slivers,
      ),
    );
  }

  /// Quiet forwards: collapsed, and in no count of the page.
  Widget _quietGroup(BuildContext context, ActivityQuietCubit quiet) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final senders = [
      for (final sender in quietState.senders)
        (
          id: sender.id,
          name: profileWithContactOverlay(
            Profile(id: sender.id, displayName: sender.displayName),
          ).shownName,
        ),
    ];
    // What the viewer may no longer read has no card.
    final forwards = [
      for (final forward in quietState.forwards)
        if (quietState.requests.containsKey(forward.beaconId) ||
            quietState.posts.containsKey(forward.beaconId))
          forward,
    ];
    return SliverMainAxisGroup(
      // The rows above come and go; the focus stays on the header.
      key: const ValueKey('quiet-forwards'),
      slivers: [
        SliverToBoxAdapter(
          child: TenturaSectionHeader(
            spacing: SectionSpacing.separated,
            label: l10n.activityQuietGroup(
              senders.map((sender) => sender.name).join(', '),
              quietState.totalCount,
            ),
            expanded: quietState.isExpanded,
            onToggle: quiet.toggle,
          ),
        ),
        if (quietState.isExpanded) ...[
          SliverList.list(
            children: [
              for (final sender in senders)
                if (quietState.quietedSenderIds.contains(sender.id))
                  TenturaListRow(
                    key: ValueKey('quiet-sender-${sender.id}'),
                    inset: TenturaListRowInset.none,
                    title: Text(sender.name),
                    trailing: TenturaTextAction(
                      label: l10n.peopleShowAsUsual,
                      semanticsLabel:
                          '${l10n.peopleShowAsUsual}, ${sender.name}',
                      flushEnd: true,
                      inActionRow: true,
                      onPressed: () => unawaited(quiet.showAsUsual(sender.id)),
                    ),
                  ),
            ],
          ),
          SliverList.separated(
            itemCount: forwards.length,
            separatorBuilder: (_, _) => SizedBox(height: tt.cardGap),
            itemBuilder: (context, index) {
              final forward = forwards[index];
              return KeyedSubtree(
                key: ValueKey('quiet-${forward.beaconId}'),
                child: _quietCard(context, quiet, forward),
              );
            },
          ),
          if (quietState.isLoadingMore)
            const SliverToBoxAdapter(child: UpdatesLoadMoreIndicator()),
        ],
      ],
    );
  }

  Widget _quietCard(
    BuildContext context,
    ActivityQuietCubit quiet,
    ActivityQuietForward forward,
  ) {
    final beaconId = forward.beaconId;
    if (quietState.posts[beaconId] case final post?) {
      return TenturaTechCardStatic(
        padding: EdgeInsets.zero,
        child: PostAttentionRow(
          receipt: postArrivalFromQuietForward(forward, post),
          onOpen: () => unawaited(
            GetIt.I<AppNavigator>().openBeacon(beaconId, kind: BeaconKind.post),
          ),
          onDismiss: () => unawaited(
            GetIt.I<ActivityFeedbackHost>().removeForward(
              beaconId: beaconId,
              takeOut: () => quiet.takeOut(beaconId),
              reload: () async {
                if (!quiet.isClosed) await quiet.refresh();
              },
            ),
          ),
        ),
      );
    }
    return _PinnedRequestCard(
      item: quietState.requests[beaconId]!,
      inboxCubit: context.read<InboxCubit>(),
      showUnseenDot: false,
      quiet: quiet,
    );
  }
}

/// Opens the room that holds the oldest unread (#904), else the Request view.
Future<void> openRequestCardByUnreadRoom({
  required String beaconId,
  required String entry,
}) async {
  final hints = await GetIt.I<BeaconRoomHintsRepository>().fetchByBeaconIds([
    beaconId,
  ]);
  if (requestCardUnreadOpensQuestions(hints[beaconId]?.unreadRoom)) {
    await GetIt.I<AppNavigator>().openBeaconLobby(beaconId);
    return;
  }
  await GetIt.I<AppNavigator>().openBeacon(beaconId, entry: entry);
}

/// A pinned row that carries the viewer's pending author invite (plan D3):
/// the invite card instead of the Request card. «Не смогу» goes through the
/// same rejection dialog as «Не могу помочь».
class _PinnedInviteCard extends StatelessWidget {
  const _PinnedInviteCard({required this.item, this.invite, this.inviter});

  final InboxItem item;
  final PendingAuthorInvite? invite;
  final Profile? inviter;

  @override
  Widget build(BuildContext context) {
    final offers = context.read<ActivityOffersCubit>();
    final beaconId = item.beaconId;
    final beaconTitle = item.beacon?.title.trim() ?? '';

    Future<void> decline() async {
      final message = await showInviteDeclineDialog(context);
      if (!context.mounted || message == null) return;
      await offers.declineInvite(beaconId, message: message);
    }

    return ActivityInviteCard(
      beaconId: beaconId,
      requestTitle: beaconTitle.isNotEmpty
          ? beaconTitle
          : invite?.beaconTitle ?? '',
      inviter: inviter,
      note: invite?.note ?? '',
      onOpen: () => unawaited(
        GetIt.I<AppNavigator>().openBeacon(
          beaconId,
          entry: kBeaconEntryInbox,
        ),
      ),
      onAccept: () => unawaited(offers.acceptInvite(beaconId)),
      onDecline: () => unawaited(decline()),
      onDismiss: () => unawaited(offers.declineInvite(beaconId)),
    );
  }
}

/// The pinned zone's Request, as the card's `pinned` variant (§9).
///
/// Its action row is the whole point — «Предложить помощь», «Переслать»,
/// «Следить». Its × removes the forward privately; «Не могу помочь» is a
/// social act, lives in the overflow menu and opens the rejection dialog, so
/// it is never worn as the quiet private gesture.
///
/// #725: when the viewer already answered an author invitation to this
/// Request «Can't make it» ([declinedInvite]) and the Request is back here,
/// the route keeps the invitation's words — «Can't make it» opens
/// "Can't make it?" — as the row below will say "You said you can't make
/// it". A forwarded Request keeps «Can't help» → "Can't help?".
class _PinnedRequestCard extends StatelessWidget {
  const _PinnedRequestCard({
    required this.item,
    required this.inboxCubit,
    required this.showUnseenDot,
    this.eventsMeta,
    this.actors = const {},
    this.declinedInvite = false,
    this.quiet,
  });

  /// The group the card stands in when its forward is a quiet one.
  final ActivityQuietCubit? quiet;

  final InboxItem item;
  final InboxCubit inboxCubit;
  final bool showUnseenDot;
  final ActivityOfferBeaconMeta? eventsMeta;
  final Map<String, Profile> actors;
  final bool declinedInvite;

  @override
  Widget build(BuildContext context) {
    final model = requestCardFromInboxItem(item, meta: eventsMeta);
    if (model == null) return const SizedBox.shrink();
    final beaconId = item.beaconId;

    // §4 — nothing clears before navigation. The detail host clears the
    // snapshot once the Request has actually displayed.
    Future<void> openBeacon() async {
      await openRequestCardByUnreadRoom(
        beaconId: beaconId,
        entry: kBeaconEntryInbox,
      );
    }

    Future<void> cantHelp() async {
      final message = declinedInvite
          ? await showInviteDeclineDialog(context)
          : await showRejectionDialog(context);
      if (!context.mounted || message == null) return;
      await inboxCubit.reject(beaconId, message: message);
    }

    Future<void> remove({String note = ''}) {
      final offers = context.read<ActivityOffersCubit>();
      final stream = context.read<UpdatesFeedCubit>();
      return GetIt.I<ActivityFeedbackHost>().removeForward(
        beaconId: beaconId,
        privateNote: note.isEmpty ? null : note,
        takeOut: () => quiet?.takeOut(beaconId) ?? offers.takeOut(beaconId),
        // Its other events move between the card and the stream.
        reload: () => Future.wait([
          offers.refreshBeacon(beaconId),
          if (!stream.isClosed) stream.refresh(),
          if (quiet case final quiet? when !quiet.isClosed) quiet.refresh(),
        ]),
      );
    }

    return Semantics(
      identifier: TestIds.activityOffer(beaconId),
      child: RequestAttentionCard(
        beacon: model.beacon,
        facts: model.facts,
        variant: model.variant,
        provenance: model.provenance,
        latestForwardAt: item.latestForwardAt,
        eventTotal: model.eventTotal,
        eventsPreview: model.eventsPreview,
        actors: actors,
        viewerUserId: GetIt.I.isRegistered<ProfileCubit>()
            ? GetIt.I<ProfileCubit>().state.profile.id
            : null,
        onClearEvent: (id) => unawaited(
          GetIt.I<AttentionCase>().clearReceipt(receiptId: id),
        ),
        onOpenBeacon: () => unawaited(openBeacon()),
        onOpenTimeline: () => unawaited(
          showRequestAttentionTimelineSheet(context, beaconId: beaconId),
        ),
        onOfferHelp: () => unawaited(inboxOfferHelp(context, model.beacon)),
        onForward: model.allowsForward
            ? () => unawaited(inboxForwardItem(context, item))
            : null,
        onFollow: model.beacon.isRequest
            ? () => unawaited(inboxCubit.setWatching(beaconId))
            : null,
        onCantHelp: cantHelp,
        cantHelpLabel: declinedInvite ? L10n.of(context)!.inviteDecline : null,
        onRemove: () => unawaited(remove()),
        onRemoveWithNote: () async {
          final note = await showInboxDismissDialog(context);
          if (!context.mounted || note == null) return;
          await remove(note: note);
        },
      ),
    );
  }
}

class _ActivitySizeFadeCollapse extends StatefulWidget {
  const _ActivitySizeFadeCollapse({
    required this.animate,
    required this.onComplete,
    required this.child,
  });

  final bool animate;
  final VoidCallback onComplete;
  final Widget child;

  @override
  State<_ActivitySizeFadeCollapse> createState() =>
      _ActivitySizeFadeCollapseState();
}

class _ActivitySizeFadeCollapseState extends State<_ActivitySizeFadeCollapse>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  var _completed = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: ActivityStreamView.demotionMotionDuration,
    );
    if (!widget.animate) {
      _complete();
      return;
    }
    unawaited(
      _controller.forward().then((_) {
        if (mounted) _complete();
      }),
    );
  }

  void _complete() {
    if (_completed) return;
    _completed = true;
    widget.onComplete();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.animate) {
      return const SizedBox.shrink();
    }
    final animation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeInOut,
    );
    return SizeTransition(
      sizeFactor: animation,
      alignment: Alignment.topCenter,
      child: FadeTransition(
        opacity: Tween<double>(begin: 1, end: 0).animate(animation),
        child: widget.child,
      ),
    );
  }
}

class _ActivitySizeFadeReveal extends StatefulWidget {
  const _ActivitySizeFadeReveal({
    required this.animate,
    required this.onComplete,
    required this.child,
  });

  final bool animate;
  final VoidCallback onComplete;
  final Widget child;

  @override
  State<_ActivitySizeFadeReveal> createState() =>
      _ActivitySizeFadeRevealState();
}

class _ActivitySizeFadeRevealState extends State<_ActivitySizeFadeReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  var _completed = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: ActivityStreamView.demotionMotionDuration,
    );
    if (!widget.animate) {
      _complete();
      return;
    }
    _controller.value = 0;
    unawaited(
      _controller.forward().then((_) {
        if (mounted) _complete();
      }),
    );
  }

  void _complete() {
    if (_completed) return;
    _completed = true;
    widget.onComplete();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.animate) {
      return widget.child;
    }
    final animation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeInOut,
    );
    return SizeTransition(
      sizeFactor: animation,
      alignment: Alignment.topCenter,
      child: FadeTransition(
        opacity: Tween<double>(begin: 0, end: 1).animate(animation),
        child: widget.child,
      ),
    );
  }
}

class _ActivityStreamPromptPin extends StatelessWidget {
  const _ActivityStreamPromptPin({
    required this.receipt,
    required this.streamCubit,
  });

  final AttentionReceipt receipt;
  final UpdatesFeedCubit streamCubit;

  @override
  Widget build(BuildContext context) {
    final subjectId = receipt.actorUserId ?? receipt.targetEntityId;
    return BlocSelector<UpdatesFeedCubit, UpdatesFeedState, PromptProjection>(
      selector: (state) => subjectId == null
          ? const PromptProjection.unknown()
          : state.promptProjectionFor(subjectId),
      builder: (context, projection) {
        // CHANGES IN U16c-2: `ActivityOfferCard.prompt` was a thin wrapper
        // over this card inside the bounded offer shell; the wrapper is gone,
        // the pin key and the shell flag stay exactly where they were.
        return KeyedSubtree(
          key: TestIds.key(TestIds.activityPromptPin(receipt.id)),
          child: InviteAcceptedReceiptCard(
            receipt: receipt,
            profile: streamCubit.state.actors[subjectId],
            promptProjection: projection,
            onRetryPromptFetch: streamCubit.retryPromptFetch,
            onPromptSettled: streamCubit.applyKnownPrompt,
            onTap: () => unawaited(_open(context, receipt, streamCubit)),
            onMarkSeen: () => streamCubit.markSeen(receipt.id),
            onMarkUnseen: () => streamCubit.markUnseen(receipt.id),
            activityOfferBoundedShell: true,
          ),
        );
      },
    );
  }

  Future<void> _open(
    BuildContext context,
    AttentionReceipt receipt,
    UpdatesFeedCubit cubit,
  ) async {
    unawaited(cubit.markSeen(receipt.id));
    await GetIt.I<AppNavigator>().openFromUpdate(receipt);
  }
}

class _ActivityStreamCell extends StatelessWidget {
  const _ActivityStreamCell({
    required this.receipt,
    required this.entry,
    required this.showDividerBelow,
    required this.streamCubit,
    required this.inboxCubit,
    required this.enteringForwardBeacons,
    required this.onForwardRevealComplete,
    required this.onTakeOutArrival,
    required this.forwardRowKeyFor,
    required this.statementCard,
    required this.onOpenStatement,
    required this.feedback,
    required this.isFeedbackSending,
    required this.focusNode,
    required this.animateMotion,
  });

  final AttentionReceipt receipt;
  final ForYouStreamEntry? entry;
  final bool showDividerBelow;
  final UpdatesFeedCubit streamCubit;
  final InboxCubit inboxCubit;
  final Set<String> enteringForwardBeacons;
  final void Function(String beaconId) onForwardRevealComplete;
  final GlobalKey Function(String beaconId) forwardRowKeyFor;
  final VoidCallback Function(AttentionReceipt receipt) onTakeOutArrival;
  final StatementNoticeCard? statementCard;
  final void Function(StatementNotice notice) onOpenStatement;
  final FeedbackPromptCubit? feedback;
  final bool isFeedbackSending;
  final FocusNode focusNode;
  final bool animateMotion;

  @override
  Widget build(BuildContext context) {
    final row = Focus(
      focusNode: focusNode,
      includeSemantics: false,
      child: _streamRow(context),
    );
    if (!showDividerBelow) return row;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [row, const TenturaHairlineDivider()],
    );
  }

  Widget _streamRow(BuildContext context) {
    final receipt = this.receipt;
    if (receipt.linkedPersonForwardOffer case final offer?) {
      return LinkedPersonForwardCard(
        key: ValueKey(receipt.id),
        offer: offer,
        onAnswered: () async {
          if (!streamCubit.isClosed) await streamCubit.refresh();
        },
      );
    }

    if ((receipt.statementNotice, statementCard) case (
      final notice?,
      final card?,
    )) {
      return _statementCard(context, notice, card);
    }

    if ((receipt.feedbackPrompt, feedback) case (
      final prompt?,
      final feedback?,
    )) {
      return _feedbackCard(context, prompt, feedback);
    }

    Future<void> onOpenReceipt(AttentionReceipt target) async {
      final beaconId = target.beaconId;
      if (beaconId == null || beaconId.isEmpty) {
        // No Request behind this row, so no detail host will clear it: the
        // read axis is all there is (§3).
        unawaited(streamCubit.markSeen(target.id));
      }
      if (!context.mounted) return;
      await GetIt.I<AppNavigator>().openFromUpdate(target);
    }

    Future<void> onOpenParent() => onOpenReceipt(receipt);

    final entry = this.entry;
    final beaconId = receipt.beaconId ?? '';

    switch (entry?.kind ?? ForYouStreamEntryKind.tile) {
      // §8 — a memory of an act, with the private ×. Every outcome kind has
      // one (A1, m0183), not only the two before-response terminals.
      case ForYouStreamEntryKind.tombstone:
        final row = Semantics(
          identifier: TestIds.activityForwardRow(beaconId),
          // The demotion scroll addresses the row by this identifier and by
          // `forwardRowKeyFor`; both survive the change of widget.
          child: TombstoneRow(
            key: ValueKey(receipt.id),
            receipt: receipt,
            forwarder: _forwarderOf(receipt),
            onOpenBeacon: () {
              // The outcome tick lives on the synthetic `inbox:` row, which
              // the Request's own mark-seen does not reach: opening reads it.
              if (isInUnreadView(receipt)) {
                unawaited(streamCubit.markRead(receipt.id));
              }
              unawaited(onOpenParent());
            },
            onDismiss: () {
              // Durable on the server (`inbox_item.tombstone_dismissed_at`),
              // and gone from the list this frame: the feed's optimistic ack
              // drops an outcome row, whose unread-view membership is
              // `false` for every kind.
              unawaited(inboxCubit.dismissTombstone(beaconId));
              unawaited(streamCubit.markSeen(receipt.id));
            },
            // #725: no Undo on a declined invitation; unreject would only
            // re-pin the row, not restore the invitation.
            onRestore:
                receipt.forwardOutcome ==
                        AttentionForwardOutcome.notInterested &&
                    !activityForwardDeclinedInvite(
                      receipt.presentationPayloadJson,
                    )
                ? () => unawaited(inboxCubit.unreject(beaconId))
                : null,
          ),
        );
        final keyed = KeyedSubtree(
          key: forwardRowKeyFor(beaconId),
          child: row,
        );
        if (!enteringForwardBeacons.contains(beaconId)) {
          return keyed;
        }
        return _ActivitySizeFadeReveal(
          animate: animateMotion,
          onComplete: () => onForwardRevealComplete(beaconId),
          child: keyed,
        );

      // §6 — one card for the Request, its events as mini-cards inside it
      // under the `timeline` policy (D-171-5b). No tile, no sibling block.
      case ForYouStreamEntryKind.card:
        // A grouped Post shows its newest directed event. Baton receipts must
        // retain that event's private copy and source-message destination.
        final latestEvent = receipt.latestPreviewEvent;
        if (receipt.beaconKind == kBeaconKindPost &&
            latestEvent != null &&
            batonReceiptDisplayCopy(
                  title: latestEvent.title,
                  presentationKey: latestEvent.presentationKey,
                  presentationPayloadJson: latestEvent.presentationPayloadJson,
                  l10n: L10n.of(context)!,
                ) !=
                null) {
          return _feedTile(
            context,
            latestEvent,
            () => onOpenReceipt(latestEvent),
          );
        }
        final viewerUserId = GetIt.I.isRegistered<ProfileCubit>()
            ? GetIt.I<ProfileCubit>().state.profile.id
            : null;
        // A Post is a lighter row, not a Request card (M1).
        if (receipt.beaconKind == kBeaconKindPost && beaconId.isNotEmpty) {
          return KeyedSubtree(
            key: forwardRowKeyFor(beaconId),
            child: PostAttentionRow(
              key: ValueKey(receipt.id),
              receipt: receipt,
              viewerUserId: viewerUserId,
              actors: streamCubit.state.actors,
              onOpen: () => unawaited(onOpenParent()),
              // The arrival of a forward goes with the forward. Any other
              // event, or a Post nobody can answer now, is only cleared.
              onDismiss: () => unawaited(
                isRemovablePostArrival(receipt)
                    ? GetIt.I<ActivityFeedbackHost>().removeForward(
                        beaconId: beaconId,
                        takeOut: () => onTakeOutArrival(receipt),
                        reload: () async {
                          if (!streamCubit.isClosed)
                            await streamCubit.refresh();
                        },
                      )
                    : GetIt.I<AttentionCase>().clearBeacon(beaconId: beaconId),
              ),
            ),
          );
        }
        final model = requestCardFromReceipt(
          receipt,
          relation: entry?.relation ?? ForYouStreamRelation.none,
        );
        if (model == null) return _feedTile(context, receipt, onOpenParent);
        // A section of the day card like the rows around it, in their columns.
        final card = RequestAttentionCard(
          key: ValueKey(receipt.id),
          beacon: model.beacon,
          facts: model.facts,
          variant: model.variant,
          relation: model.relation,
          provenance: model.provenance,
          representative: model.representative,
          eventTotal: model.eventTotal,
          eventsPreview: model.eventsPreview,
          actors: streamCubit.state.actors,
          viewerUserId: viewerUserId,
          onOpenBeacon: () => unawaited(
            openRequestCardByUnreadRoom(
              beaconId: beaconId,
              entry: kBeaconEntryInbox,
            ),
          ),
          onEventTap: (event) {
            final isBaton =
                batonReceiptDisplayCopy(
                  title: event.title,
                  presentationKey: event.presentationKey,
                  presentationPayloadJson: event.presentationPayloadJson,
                  l10n: L10n.of(context)!,
                ) !=
                null;
            // A plan event opens the Plan tab on its step (#220).
            final isPlan =
                planReceiptEventType(
                  presentationKey: event.presentationKey,
                  presentationPayloadJson: event.presentationPayloadJson,
                ) !=
                null;
            unawaited(
              isBaton || isPlan ? onOpenReceipt(event) : onOpenParent(),
            );
          },
          onOpenTimeline: () => unawaited(
            showRequestAttentionTimelineSheet(context, beaconId: beaconId),
          ),
          onClearEvent: (id) => unawaited(
            GetIt.I<AttentionCase>().clearReceipt(receiptId: id),
          ),
          onClearAll: beaconId.isEmpty
              ? null
              : () => unawaited(
                  GetIt.I<AttentionCase>().clearBeacon(beaconId: beaconId),
                ),
        );
        return KeyedSubtree(key: forwardRowKeyFor(beaconId), child: card);

      case ForYouStreamEntryKind.tile:
        return _feedTile(context, receipt, onOpenParent);
    }
  }

  Widget _statementCard(
    BuildContext context,
    StatementNotice notice,
    StatementNoticeCard card,
  ) {
    final l10n = L10n.of(context)!;
    final (label, detail, action) = switch (notice.kind) {
      StatementNoticeKind.review => (
        l10n.activityStatementReviewLabel,
        l10n.activityStatementWroteAboutYou,
        l10n.activityStatementReview,
      ),
      StatementNoticeKind.response => (
        null,
        l10n.activityStatementResponded,
        l10n.activityStatementReadNote,
      ),
    };
    return Padding(
      key: ValueKey(receipt.id),
      padding: context.tt.cardPadding,
      child: ManagedStatementCard(
        label: label,
        person: statementPersonName(l10n, card.person),
        personDetail: detail,
        text: card.wording,
        enabled: true,
        actions: [
          (label: action, onPressed: () async => onOpenStatement(notice)),
        ],
      ),
    );
  }

  Widget _feedbackCard(
    BuildContext context,
    FeedbackPrompt prompt,
    FeedbackPromptCubit feedback,
  ) {
    final l10n = L10n.of(context)!;
    return Padding(
      key: ValueKey(receipt.id),
      padding: context.tt.cardPadding,
      child: ManagedStatementCard(
        label: l10n.feedbackLabel(prompt.requestTitle),
        people: [
          for (final other in prompt.collaborators)
            profileWithContactOverlay(other.person),
        ],
        text: l10n.feedbackHint,
        enabled: !isFeedbackSending,
        actions: [
          (label: l10n.feedbackGive, onPressed: () => feedback.open(prompt)),
          for (final (label, choice) in [
            (l10n.feedbackLater, FeedbackChoice.later),
            (l10n.feedbackDismiss, FeedbackChoice.dismiss),
          ])
            (
              label: label,
              onPressed: () => feedback.putAway(prompt.cardId, choice),
            ),
        ],
      ),
    );
  }

  /// An ungrouped receipt — not about a Request, so not a card.
  Widget _feedTile(
    BuildContext context,
    AttentionReceipt receipt,
    Future<void> Function() onOpenParent,
  ) {
    // Connection receipts carry a raw "Name · @handle" title; the Updates
    // screen renders them through the invite card, and so must Activity —
    // the bare tile showed "Kwame Mensah · Kwame Mensah · @seed_kwame" with
    // no event line (UI review #203).
    if (isInviteAcceptedPresentationKey(receipt.presentationKey)) {
      final subjectId = receipt.actorUserId ?? receipt.targetEntityId;
      return BlocSelector<UpdatesFeedCubit, UpdatesFeedState, PromptProjection>(
        selector: (state) => subjectId == null
            ? const PromptProjection.unknown()
            : state.promptProjectionFor(subjectId),
        builder: (context, projection) => InviteAcceptedReceiptCard(
          key: ValueKey(receipt.id),
          receipt: receipt,
          profile: streamCubit.state.actors[subjectId],
          promptProjection: projection,
          onRetryPromptFetch: streamCubit.retryPromptFetch,
          onPromptSettled: streamCubit.applyKnownPrompt,
          onTap: () => unawaited(onOpenParent()),
          onMarkSeen: () => streamCubit.markSeen(receipt.id),
          onMarkUnseen: () => streamCubit.markUnseen(receipt.id),
          activityRow: true,
          onDismiss: _feedTileDismiss(receipt),
        ),
      );
    }
    final actorId = receipt.actorUserId?.trim() ?? '';
    final actor = actorId.isEmpty ? null : streamCubit.state.actors[actorId];
    final partnerId = batonPartnerUserId(receipt.presentationPayloadJson);
    final partner = partnerId == null
        ? null
        : streamCubit.state.actors[partnerId];
    final partnerName = partner == null
        ? null
        : profileWithContactOverlay(partner).shownName;
    return UpdatesFeedTile(
      key: ValueKey(receipt.id),
      receipt: receipt,
      actor: actor,
      partnerName: partnerName,
      onTap: () => unawaited(onOpenParent()),
      onMarkSeen: () => streamCubit.markSeen(receipt.id),
      onMarkUnseen: () => streamCubit.markUnseen(receipt.id),
      onSettle: receipt.isUserSettleable
          ? () => streamCubit.settle(receipt.id)
          : null,
      // #476: the card age and the × every other Activity row wears.
      activityRow: true,
      onDismiss: _feedTileDismiss(receipt),
    );
  }

  /// #476: the × reads and clears the row (the stream's markSeen, as the
  /// tombstone's × does). A live obligation is not cleared by markSeen, so it
  /// gets no × — its way out is «Mark done».
  VoidCallback? _feedTileDismiss(AttentionReceipt receipt) {
    if (!isActiveOptional(receipt)) return null;
    return () => unawaited(streamCubit.markSeen(receipt.id));
  }

  /// §8 — the last forwarder leads the row. The old paper-plane glyph is a
  /// *send* affordance and misread as "I sent this". The server writes no
  /// `actor_user_id` on an outcome row, so the forwarder comes from the
  /// Request's provenance, resolved through the feed's actor profiles.
  Profile? _forwarderOf(AttentionReceipt receipt) {
    final provenance = InboxProvenance.parse(receipt.provenanceJson);
    final senderId =
        provenance.latestNoteForward?.senderId ??
        (provenance.senders.isEmpty ? null : provenance.senders.first.id);
    if (senderId == null || senderId.isEmpty) return null;
    return streamCubit.state.actors[senderId] ??
        Profile(
          id: senderId,
          displayName:
              provenance.latestNoteForward?.displayName ??
              provenance.senders.first.displayName,
        );
  }
}
