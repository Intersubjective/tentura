import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/attention_case.dart';
import 'package:tentura/domain/attention/attention_dismissible_membership.dart';
import 'package:tentura/domain/attention/entity/attention_clear.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/attention/for_you_stream_entries.dart';
import 'package:tentura/domain/attention/request_card_room_attention.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_room_hints_repository.dart';
import 'package:tentura/domain/entity/author_invite.dart';
import 'package:tentura/domain/attention/attention_actor_ids.dart';
import 'package:tentura/domain/contacts/contact_name_overlay.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/inbox/ui/bloc/inbox_cubit.dart';
import 'package:tentura/features/updates/domain/entity/prompt_projection.dart';
import 'package:tentura/domain/attention/plan_receipt_event_type.dart';
import 'package:tentura/features/updates/updates_receipt_display_copy.dart';
import 'package:tentura/features/updates/ui/bloc/updates_feed_cubit.dart';
import 'package:tentura/features/updates/ui/widget/invite_accepted_receipt_card.dart';
import 'package:tentura/features/updates/ui/widget/prompt_batch_sheet.dart';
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
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../../domain/entity/inbox_item.dart';
import '../bloc/activity_offers_cubit.dart';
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
import 'activity_for_you_header_count.dart';
import 'for_you_empty_state.dart';

/// Activity redesign body: pinned offers, then activity-surface stream (§5).
class ActivityStreamView extends StatefulWidget {
  const ActivityStreamView({
    this.scrollController,
    this.pageTitleKey,
    super.key,
  });

  final ScrollController? scrollController;
  final GlobalKey? pageTitleKey;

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
  final _forwardRowKeys = <String, GlobalKey>{};

  var _lastScrolledAway = false;
  StreamSubscription<String>? _demotedSub;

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
    ]);
  }

  GlobalKey _forwardRowKey(String beaconId) =>
      _forwardRowKeys.putIfAbsent(beaconId, GlobalKey.new);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_demotedSub?.cancel());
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
                      offersState: offersState,
                      streamState: streamState,
                      onRefresh: _refreshBoth,
                      exitingOffers: _exitingOffers,
                      onPinnedExitComplete: _finishPinnedExit,
                      enteringForwardBeacons: _enteringForwardBeacons,
                      onForwardRevealComplete: _finishForwardReveal,
                      forwardRowKeyFor: _forwardRowKey,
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

    return Positioned(
      top: tt.tightGap,
      left: tt.listRowPadding.left,
      right: tt.listRowPadding.right,
      child: Center(
        child: Material(
          color: tt.neutralCounter,
          elevation: 2,
          borderRadius: BorderRadius.circular(tt.cardRadius),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(tt.cardRadius),
            child: Semantics(
              identifier: TestIds.activityNewItemsPill,
              button: true,
              label: l10n.activityNewItemsPill(count),
              child: ConstrainedBox(
                constraints: TenturaSpacing.interactiveMinConstraints,
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: tt.rowGap,
                      vertical: tt.tightGap,
                    ),
                    child: Text(
                      l10n.activityNewItemsPill(count),
                      style: TenturaText.labelLarge(tt.onNeutralCounter),
                    ),
                  ),
                ),
              ),
            ),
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
    required this.offersState,
    required this.streamState,
    required this.onRefresh,
    required this.exitingOffers,
    required this.onPinnedExitComplete,
    required this.enteringForwardBeacons,
    required this.onForwardRevealComplete,
    required this.forwardRowKeyFor,
  });

  final ScrollController scrollController;
  final GlobalKey? pageTitleKey;
  final ActivityOffersState offersState;
  final UpdatesFeedState streamState;
  final Future<void> Function() onRefresh;
  final Map<String, InboxItem> exitingOffers;
  final void Function(String beaconId) onPinnedExitComplete;
  final Set<String> enteringForwardBeacons;
  final void Function(String beaconId) onForwardRevealComplete;
  final GlobalKey Function(String beaconId) forwardRowKeyFor;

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
    final hasCollapsedPrompt = placement.collapsedCount >= 3;
    final visiblePinnedCount = offersState.items.length + exitingOffers.length;
    final pinnedZoneHasRows = activityForYouPinnedZoneHasRows(
      offersState: offersState,
      visiblePinnedCount: visiblePinnedCount,
      pinnedPromptRows: placement.pinnedReceipts.isNotEmpty,
      collapsedInvitePrompt: hasCollapsedPrompt,
    );

    final forYouCount = activityForYouHeaderCount(
      offersState: offersState,
      visiblePinnedCount: visiblePinnedCount,
      pinnedPromptCount: offersState.pageLoadFailed
          ? 0
          : placement.pinnedReceipts.length,
      collapsedInvitePrompt: !offersState.pageLoadFailed && hasCollapsedPrompt,
    );
    final headingInset = EdgeInsetsDirectional.symmetric(
      horizontal: tt.listRowPadding.left,
    );
    final slivers = <Widget>[
      if (pageTitleKey case final key?)
        SliverPadding(
          padding: headingInset,
          sliver: TenturaPageTitle.sliver(
            key: key,
            title: l10n.inbox,
            subtitle: switch ([
              if (forYouCount != null) l10n.activitySubtitleForYou(forYouCount),
              if (entries.isNotEmpty)
                l10n.activitySubtitleUpdates(entries.length),
            ]) {
              [] => null,
              final parts => parts.join(' · '),
            },
          ),
        ),
      if (pinnedZoneHasRows)
        SliverToBoxAdapter(
          child: Padding(
            padding: headingInset,
            child: TenturaSectionHeader(
              label: l10n.activityForYouTitle,
              count: forYouCount,
              uppercase: false,
              semanticsIdentifier: TestIds.activityForYouHeader,
            ),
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
          SliverList.builder(
            itemCount: placement.pinnedReceipts.length,
            itemBuilder: (context, index) {
              final receipt = placement.pinnedReceipts[index];
              return _ActivityStreamPromptPin(
                receipt: receipt,
                streamCubit: streamCubit,
              );
            },
          ),
        if (hasCollapsedPrompt)
          SliverToBoxAdapter(
            child: UpdatesCollapsedInvitePromptRow(
              receipts: placement.collapsedReceipts,
              actors: streamState.actors,
              onOpenBatch: () => unawaited(
                PromptBatchSheet.show(
                  context: context,
                  cubit: streamCubit,
                  receipts: placement.collapsedReceipts,
                ),
              ),
            ),
          ),
        SliverList.builder(
          itemCount: offersState.items.length + exitingOffers.length,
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
      if (streamState.hasRefreshError)
        SliverToBoxAdapter(
          child: UpdatesRefreshErrorBanner(
            onRetry: () => unawaited(streamCubit.refresh()),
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
            placement.pinnedReceipts.isNotEmpty ||
            hasCollapsedPrompt,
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
                hasPinnedZone:
                    placement.pinnedReceipts.isNotEmpty ||
                    offersState.items.isNotEmpty,
                wasClearedHere: forYouSweptHere(snapshot.data),
              ),
              lastSweep: snapshot.data,
            ),
          ),
        ),
      for (final (day, receipts) in dayGroups)
        SliverMainAxisGroup(
          key: ValueKey(day),
          slivers: [
            SliverToBoxAdapter(child: UpdatesFeedDayHeader(day: day)),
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
                    forwardRowKeyFor: forwardRowKeyFor,
                    animateMotion: animateMotion,
                  );
                },
              ),
            ),
          ],
        ),
      if (streamState.hasNextPage)
        const SliverToBoxAdapter(child: UpdatesLoadMoreIndicator()),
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

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: context.tt.listRowPadding.left,
        vertical: context.tt.tightGap,
      ),
      child: ActivityInviteCard(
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
      ),
    );
  }
}

/// The pinned zone's Request, as the card's `pinned` variant (§9).
///
/// Its action row is the whole point — «Предложить помощь», «Переслать»,
/// «Следить» — and it deliberately carries **no** × (E17): «Не могу помочь»
/// is a social act, lives in the overflow menu and opens the rejection
/// dialog, so it is never worn as the quiet private gesture.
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
  });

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

    return Semantics(
      identifier: TestIds.activityOffer(beaconId),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: context.tt.listRowPadding.left,
          vertical: context.tt.tightGap,
        ),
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
          cantHelpLabel: declinedInvite
              ? L10n.of(context)!.inviteDecline
              : null,
        ),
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
    required this.forwardRowKeyFor,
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
  final bool animateMotion;

  @override
  Widget build(BuildContext context) {
    final row = _streamRow(context);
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
              onDismiss: () => unawaited(
                GetIt.I<AttentionCase>().clearBeacon(beaconId: beaconId),
              ),
            ),
          );
        }
        final model = requestCardFromReceipt(
          receipt,
          relation: entry?.relation ?? ForYouStreamRelation.none,
        );
        if (model == null) return _feedTile(context, receipt, onOpenParent);
        final card = Padding(
          padding: EdgeInsets.symmetric(
            horizontal: context.tt.listRowPadding.left,
            vertical: context.tt.tightGap,
          ),
          child: RequestAttentionCard(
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
          ),
        );
        return KeyedSubtree(key: forwardRowKeyFor(beaconId), child: card);

      case ForYouStreamEntryKind.tile:
        return _feedTile(context, receipt, onOpenParent);
    }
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
