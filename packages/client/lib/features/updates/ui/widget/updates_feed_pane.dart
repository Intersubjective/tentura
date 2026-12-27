import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/attention_dismissible_membership.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_summary.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/updates/domain/entity/prompt_projection.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/updates/forward_helped_receipt_copy.dart';
import 'package:tentura/features/updates/ui/widget/forward_helped_see_path_action.dart';
import 'package:tentura/features/updates/updates_receipt_display_copy.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../bloc/updates_feed_cubit.dart';
import 'invite_accepted_receipt_card.dart';
import 'trust_change_receipt_card.dart';
import 'prompt_batch_sheet.dart';
import 'updates_day_groups.dart';
import 'updates_feed_day_header.dart';
import 'updates_feed_app_bar.dart';
import 'updates_receipt_card.dart';
import 'updates_refresh_error_banner.dart';

/// Shared Updates / receipts feed body (All / Unread; Needs you in My Work only).
///
/// Embedded inside Inbox's Receipts tab; [showTitleRow] hides the duplicate
/// title when the parent screen already owns the tab strip.
class UpdatesFeedPane extends StatefulWidget {
  const UpdatesFeedPane({
    this.showTitleRow = false,
    this.offeredViews = kDefaultUpdatesFeedOfferedViews,
    this.showViewControl = true,
    this.searchOpen,
    super.key,
  });

  static const kDefaultUpdatesFeedOfferedViews = <AttentionView>[
    AttentionView.all,
    AttentionView.unread,
  ];

  final bool showTitleRow;
  final List<AttentionView> offeredViews;
  final bool showViewControl;

  /// When set, the host owns "Read all" + the search toggle (e.g. in its top
  /// bar) and the pane drops its own action row (UI review #201).
  final ValueNotifier<bool>? searchOpen;

  @override
  State<UpdatesFeedPane> createState() => _UpdatesFeedPaneState();
}

class _UpdatesFeedPaneState extends State<UpdatesFeedPane>
    with WidgetsBindingObserver {
  final _scrollController = ScrollController();
  final _searchController = TextEditingController();
  Timer? _searchDebounce;
  var _searchOpen = false;
  var _restoredSearchText = false;
  StreamSubscription<UpdatesClearNotice>? _clearNoticeSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scrollController.addListener(_loadMoreWhenNeeded);
    widget.searchOpen?.addListener(_onExternalSearchToggle);
  }

  @override
  void didUpdateWidget(UpdatesFeedPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.searchOpen != widget.searchOpen) {
      oldWidget.searchOpen?.removeListener(_onExternalSearchToggle);
      widget.searchOpen?.addListener(_onExternalSearchToggle);
    }
  }

  void _onExternalSearchToggle() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      setState(() {});
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _clearNoticeSub ??= context.read<UpdatesFeedCubit>().clearNotices.listen(
      _sayClearNotice,
    );
    if (!_restoredSearchText) {
      _restoredSearchText = true;
      final saved = context.read<UpdatesFeedCubit>().state.searchText;
      if (saved.isNotEmpty) {
        _searchController.text = saved;
      }
    }
  }

  void _loadMoreWhenNeeded() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (position.pixels < position.maxScrollExtent - context.tt.sectionGap) {
      return;
    }
    unawaited(context.read<UpdatesFeedCubit>().loadNextPage());
  }

  /// #601 — a clear that came back stale/denied: a muted line, not an error.
  void _sayClearNotice(UpdatesClearNotice notice) {
    if (!mounted) return;
    final l10n = L10n.of(context)!;
    showSnackBar(
      context,
      text: switch (notice) {
        UpdatesClearNotice.stale => l10n.updatesClearStale,
        UpdatesClearNotice.denied => l10n.updatesClearDenied,
      },
    );
  }

  @override
  void dispose() {
    unawaited(_clearNoticeSub?.cancel());
    widget.searchOpen?.removeListener(_onExternalSearchToggle);
    WidgetsBinding.instance.removeObserver(this);
    _searchDebounce?.cancel();
    _searchController.dispose();
    _scrollController
      ..removeListener(_loadMoreWhenNeeded)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final compact = context.windowClass == WindowClass.compact;
    final external = widget.searchOpen;
    final searchOpen = external?.value ?? _searchOpen;
    final showSearchField = !compact || searchOpen;
    final hasUnread = context.select<UpdatesFeedCubit, bool>(
      (cubit) => cubit.state.canReadAll,
    );

    return Column(
      children: [
        if (widget.showTitleRow)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: tt.listRowPadding.left),
            child: UpdatesFeedAppBarRow(
              title: l10n.notificationHistoryScreenTitle,
              markAllLabel: l10n.updatesMarkAllSeen,
              hasUnread: hasUnread,
              onMarkAll: () => unawaited(markAllUpdatesSeen(context)),
              showSearchIcon: compact,
              searchOpen: _searchOpen,
              onSearchPressed: () => setState(() => _searchOpen = !_searchOpen),
              searchTooltip: l10n.updatesSearchHint,
            ),
          ),
        if (!widget.showTitleRow && external == null)
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: EdgeInsets.only(
                right: tt.listRowPadding.right,
                top: tt.tightGap,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TenturaTextAction(
                    label: l10n.updatesMarkAllSeen,
                    onPressed: hasUnread
                        ? () => unawaited(markAllUpdatesSeen(context))
                        : null,
                  ),
                  if (compact)
                    IconButton(
                      tooltip: l10n.updatesSearchHint,
                      isSelected: _searchOpen,
                      onPressed: () =>
                          setState(() => _searchOpen = !_searchOpen),
                      icon: const Icon(Icons.search),
                    ),
                ],
              ),
            ),
          ),
        if (showSearchField)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: tt.screenHPadding),
            child: TenturaSearchField(
              controller: _searchController,
              hintText: l10n.updatesSearchHint,
              onChanged: _onSearchChanged,
            ),
          ),
        if (widget.showViewControl && widget.offeredViews.length > 1)
          BlocBuilder<UpdatesFeedCubit, UpdatesFeedState>(
            buildWhen: (p, c) => p.view != c.view || p.summary != c.summary,
            builder: (context, state) {
              final views = widget.offeredViews;
              final selectedIndex = views
                  .indexOf(state.view)
                  .clamp(
                    0,
                    views.length - 1,
                  );
              return TenturaUnderlineTabs(
                tabs: [
                  for (final view in views) _labelForView(l10n, view),
                ],
                selectedIndex: selectedIndex,
                onChanged: (index) => context.read<UpdatesFeedCubit>().setView(
                  views[index],
                ),
                badges: [
                  for (final view in views) _badgeForView(state.summary, view),
                ],
                countStyle: TenturaTabCountStyle.plainText,
                tabIds: [
                  for (final view in views) _tabIdForView(view),
                ],
              );
            },
          ),
        Expanded(
          child: BlocBuilder<UpdatesFeedCubit, UpdatesFeedState>(
            builder: (context, state) {
              final tt = context.tt;
              final now = DateTime.now();
              final placement = computeInvitePromptPinPlacement(
                items: state.items,
                state: state,
                now: now,
              );
              final hasScrollBody = _updatesFeedHasScrollBody(
                state: state,
                placement: placement,
              );
              if (state.isLoading && state.isEmpty && !hasScrollBody) {
                return const Center(
                  child: TenturaCircularProgress(adaptive: true),
                );
              }
              if (!hasScrollBody) {
                return _EmptyUpdates(
                  view: state.view,
                  searchText: state.searchText,
                  onClearSearch: () =>
                      _clearSearch(searchVisible: showSearchField),
                );
              }
              final chronologicalItems = state.items
                  .where((r) => !placement.liftedReceiptIds.contains(r.id))
                  .toList(growable: false);
              final cells = flattenUpdatesFeed(
                items: chronologicalItems,
                hasNextPage: state.hasNextPage,
              );
              final cubit = context.read<UpdatesFeedCubit>();
              return RefreshIndicator.adaptive(
                onRefresh: cubit.refresh,
                child: CustomScrollView(
                  key: PageStorageKey<String>('updates-${state.view.name}'),
                  controller: _scrollController,
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverToBoxAdapter(
                      child: TenturaAnimatedHeight(
                        child: state.hasRefreshError
                            ? UpdatesRefreshErrorBanner(
                                onRetry: () => unawaited(cubit.refresh()),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ),
                    if (placement.pinnedReceipts.isNotEmpty)
                      SliverList.builder(
                        itemCount: placement.pinnedReceipts.length,
                        itemBuilder: (context, index) {
                          final receipt = placement.pinnedReceipts[index];
                          return KeyedSubtree(
                            key: TestIds.key(
                              TestIds.activityPromptPin(receipt.id),
                            ),
                            child: _receiptRow(context, receipt),
                          );
                        },
                      ),
                    if (placement.collapsedCount >= 3)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsetsDirectional.only(
                            start: tt.listRowPadding.left,
                            end: tt.listRowPadding.right,
                          ),
                          child: UpdatesCollapsedInvitePromptRow(
                            receipts: placement.collapsedReceipts,
                            actors: state.actors,
                            onOpenBatch: () => unawaited(
                              PromptBatchSheet.show(
                                context: context,
                                cubit: cubit,
                                receipts: placement.collapsedReceipts,
                              ),
                            ),
                          ),
                        ),
                      ),
                    SliverList.builder(
                      itemCount: cells.length,
                      itemBuilder: (context, index) {
                        return _cellWidget(context, cells[index]);
                      },
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _cellWidget(BuildContext context, UpdatesFeedCell cell) {
    switch (cell.kind) {
      case UpdatesFeedCellKind.header:
        return UpdatesFeedDayHeader(day: cell.day!);
      case UpdatesFeedCellKind.loadMore:
        return const UpdatesLoadMoreIndicator();
      case UpdatesFeedCellKind.row:
        final receipt = cell.receipt!;
        final row = _receiptRow(context, receipt);
        if (!cell.showDividerBelow) return row;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [row, const TenturaHairlineDivider()],
        );
    }
  }

  Widget _receiptRow(BuildContext context, AttentionReceipt receipt) {
    void onTap() => _open(context, receipt);
    void onMarkSeen() => unawaited(_markSeen(receipt.id));
    void onMarkUnseen() => unawaited(
      _runOrSay(
        (cubit) => cubit.markUnseen(receipt.id),
        (l10n) => l10n.updatesMarkUnseenFailed,
      ),
    );
    void onSettle() => unawaited(
      _runOrSay(
        (cubit) => cubit.settle(receipt.id),
        (l10n) => l10n.updatesMarkDoneFailed,
      ),
    );
    final actors = context.read<UpdatesFeedCubit>().state.actors;
    final actorId = receipt.actorUserId?.trim() ?? '';
    final actor = actorId.isEmpty ? null : actors[actorId];
    final settleCallback = receipt.isUserSettleable ? onSettle : null;
    // #736: on Unread the dots mark what the view's count counts.
    final unreadView =
        context.read<UpdatesFeedCubit>().state.view == AttentionView.unread;
    if (isForwardHelpedPresentationKey(receipt.presentationKey)) {
      // Widget tests often omit [ProfileCubit]; only forward-helped needs it.
      final viewerUserId = GetIt.I.isRegistered<ProfileCubit>()
          ? GetIt.I<ProfileCubit>().state.profile.id
          : null;
      final onDismiss = isActiveOptional(receipt)
          ? () => unawaited(_markSeen(receipt.id))
          : null;
      return UpdatesReceiptCard(
        key: ValueKey(receipt.id),
        receipt: receipt,
        actor: actor,
        onTap: onTap,
        onMarkSeen: onMarkSeen,
        onMarkUnseen: onMarkUnseen,
        onSettle: settleCallback,
        unreadView: unreadView,
        viewerUserId: viewerUserId,
        onDismiss: onDismiss,
        action: ForwardHelpedSeePathAction(receipt: receipt),
      );
    }
    if (isTrustChangePresentationKey(receipt.presentationKey)) {
      return TrustChangeReceiptCard(
        key: ValueKey(receipt.id),
        receipt: receipt,
        actor: actor,
        onTap: onTap,
        onMarkSeen: onMarkSeen,
        onMarkUnseen: onMarkUnseen,
        onSettle: settleCallback,
        unreadView: unreadView,
      );
    }
    if (isInviteAcceptedPresentationKey(receipt.presentationKey)) {
      final subjectId = receipt.actorUserId ?? receipt.targetEntityId;
      return BlocSelector<UpdatesFeedCubit, UpdatesFeedState, PromptProjection>(
        selector: (state) => subjectId == null
            ? const PromptProjection.unknown()
            : state.promptProjectionFor(subjectId),
        builder: (context, projection) {
          final cubit = context.read<UpdatesFeedCubit>();
          return InviteAcceptedReceiptCard(
            key: ValueKey(receipt.id),
            receipt: receipt,
            promptProjection: projection,
            onRetryPromptFetch: cubit.retryPromptFetch,
            onPromptSettled: cubit.applyKnownPrompt,
            onTap: onTap,
            onMarkSeen: () => _markSeen(receipt.id),
            onMarkUnseen: onMarkUnseen,
            unreadView: unreadView,
          );
        },
      );
    }
    return UpdatesReceiptCard(
      key: ValueKey(receipt.id),
      receipt: receipt,
      actor: actor,
      onTap: onTap,
      onMarkSeen: onMarkSeen,
      onMarkUnseen: onMarkUnseen,
      onSettle: settleCallback,
      unreadView: unreadView,
    );
  }

  void _clearSearch({required bool searchVisible}) {
    final wasEmpty = _searchController.text.isEmpty;
    _searchController.clear();
    // A visible field dispatches the change through its controller listener.
    if (!searchVisible || wasEmpty) _onSearchChanged('');
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) context.read<UpdatesFeedCubit>().setSearch(value);
    });
  }

  /// Explicit "Mark seen" (#336): a refusal is shown, never a silent no-op.
  // Uses the pane's own context: the row's context may be gone by the time
  // the mutation answers.
  Future<void> _markSeen(String receiptId) async {
    final ok = await context.read<UpdatesFeedCubit>().markSeen(receiptId);
    if (ok || !mounted) return;
    showSnackBar(
      context,
      text: L10n.of(context)!.updatesMarkSeenFailed,
      isError: true,
    );
  }

  /// #601 — "Mark unread" and "Mark done" say when they fail, like
  /// [_markSeen]; the pane's own context outlives the row's.
  Future<void> _runOrSay(
    Future<bool> Function(UpdatesFeedCubit cubit) action,
    String Function(L10n l10n) failure,
  ) async {
    final ok = await action(context.read<UpdatesFeedCubit>());
    if (ok || !mounted) return;
    showSnackBar(context, text: failure(L10n.of(context)!), isError: true);
  }

  Future<void> _open(BuildContext context, AttentionReceipt receipt) async {
    // Opening reads the row; it stays on Unread until cleared by hand.
    unawaited(context.read<UpdatesFeedCubit>().markRead(receipt.id));
    await GetIt.I<AppNavigator>().openFromUpdate(receipt);
  }
}

bool _updatesFeedHasScrollBody({
  required UpdatesFeedState state,
  required InvitePromptPinPlacement placement,
}) {
  if (state.hasRefreshError) return true;
  if (placement.pinnedReceipts.isNotEmpty) return true;
  if (placement.collapsedCount >= 3) return true;
  return !state.isEmpty;
}

/// The history's All / Unread among the filters beside it: the same choice as
/// the tabs of [UpdatesFeedPane], which are then left out.
class UpdatesViewFilter extends StatelessWidget {
  const UpdatesViewFilter({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    return BlocBuilder<UpdatesFeedCubit, UpdatesFeedState>(
      buildWhen: (p, c) => p.view != c.view || p.summary != c.summary,
      builder: (context, state) => TenturaFilterPaneRows<AttentionView>(
        group: (
          label: l10n.myWorkShowSectionLabel,
          items: [
            for (final view in UpdatesFeedPane.kDefaultUpdatesFeedOfferedViews)
              (
                value: view,
                label: _labelForView(l10n, view),
                count: _badgeForView(state.summary, view) ?? 0,
              ),
          ],
        ),
        selected: state.view,
        onSelected: context.read<UpdatesFeedCubit>().setView,
        itemKey: (view) => ValueKey(_tabIdForView(view)),
      ),
    );
  }
}

String _labelForView(L10n l10n, AttentionView view) => switch (view) {
  AttentionView.all => l10n.updatesAll,
  AttentionView.unread => l10n.updatesUnread,
  AttentionView.needsYou => l10n.updatesNeedsYou,
};

int? _badgeForView(AttentionSummary summary, AttentionView view) =>
    switch (view) {
      AttentionView.all => null,
      AttentionView.unread => summary.unreadTotal,
      AttentionView.needsYou => summary.needsYouTotal,
    };

String _tabIdForView(AttentionView view) => switch (view) {
  AttentionView.all => 'updates-all',
  AttentionView.unread => 'updates-unread',
  AttentionView.needsYou => 'updates-needs-you',
};

class _EmptyUpdates extends StatelessWidget {
  const _EmptyUpdates({
    required this.view,
    required this.onClearSearch,
    this.searchText = '',
  });

  final AttentionView view;
  final VoidCallback onClearSearch;

  /// #425 — a non-empty search that matched nothing gets a no-results
  /// message, not the empty-inbox copy.
  final String searchText;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final query = searchText.trim();
    final text = query.isNotEmpty
        ? l10n.updatesSearchNoResults(query)
        : view == AttentionView.needsYou
        ? l10n.updatesEmptyNeedsYouHint
        : view == AttentionView.unread
        ? l10n.updatesEmptyUnreadHint
        : l10n.updatesEmptyAllHint;
    return Center(
      child: Padding(
        padding: tt.cardPadding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              text,
              textAlign: TextAlign.center,
              style: TenturaText.bodySmall(tt.textMuted),
            ),
            if (query.isNotEmpty)
              TenturaTextAction(
                label: l10n.updatesSearchClear,
                onPressed: onClearSearch,
                minInteractive: true,
              ),
          ],
        ),
      ),
    );
  }
}

/// Paging spinner at the end of the updates feed and the inbox activity
/// stream.
class UpdatesLoadMoreIndicator extends StatelessWidget {
  const UpdatesLoadMoreIndicator({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: context.tt.cardPadding,
    child: const Center(child: TenturaCircularProgress(adaptive: true)),
  );
}

/// One row standing for a batch of collapsed invite prompts (shared by the
/// updates feed and the inbox activity stream).
class UpdatesCollapsedInvitePromptRow extends StatelessWidget {
  const UpdatesCollapsedInvitePromptRow({
    required this.receipts,
    required this.actors,
    required this.onOpenBatch,
    super.key,
  });

  final List<AttentionReceipt> receipts;
  final Map<String, Profile> actors;
  final VoidCallback onOpenBatch;

  int get count => receipts.length;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final l10n = L10n.of(context)!;
    final title = l10n.activityPromptCollapsedTitle(count);
    final meta = l10n.activityPromptCollapsedMeta;
    final profiles = [
      for (final receipt in receipts)
        if (inviteAcceptedPromptSubjectId(receipt) case final id?)
          actors[id] ?? Profile(id: id),
    ];

    return Padding(
      padding: EdgeInsetsDirectional.only(
        top: tt.tightGap,
        bottom: tt.cardGap,
      ),
      child: TenturaAttentionSummaryRow(
        label: title,
        meta: meta,
        leading: TenturaAvatarStack(profiles: profiles),
        maxLines: 2,
        semanticsLabel: '$title, $meta',
        inkWellKey: TestIds.key(TestIds.activityPromptCollapsed),
        onTap: onOpenBatch,
      ),
    );
  }
}

/// Fresh pending invite prompts are younger than 7 local calendar days.
bool isFreshInvitePromptReceipt({
  required DateTime createdAt,
  required DateTime now,
}) => now.difference(createdAt.toLocal()).inDays < 7;

/// Pin placement for architecture §5.5 / §5.5.1 (exclusive pin vs collapsed modes).
InvitePromptPinPlacement computeInvitePromptPinPlacement({
  required List<AttentionReceipt> items,
  required UpdatesFeedState state,
  required DateTime now,
}) {
  final candidates = <AttentionReceipt>[];
  for (final receipt in items) {
    if (!state.canPinInvitePrompt(receipt)) continue;
    if (!isFreshInvitePromptReceipt(createdAt: receipt.createdAt, now: now)) {
      continue;
    }
    candidates.add(receipt);
  }
  candidates.sort(_invitePromptPinSort);

  if (candidates.length >= 3) {
    return InvitePromptPinPlacement(
      pinnedReceipts: const [],
      collapsedReceipts: List<AttentionReceipt>.from(candidates),
      collapsedCount: candidates.length,
      liftedReceiptIds: {for (final r in candidates) r.id},
    );
  }
  return InvitePromptPinPlacement(
    pinnedReceipts: List<AttentionReceipt>.from(candidates),
    collapsedReceipts: const [],
    collapsedCount: 0,
    liftedReceiptIds: {for (final r in candidates) r.id},
  );
}

int _invitePromptPinSort(AttentionReceipt a, AttentionReceipt b) {
  final byTime = b.createdAt.compareTo(a.createdAt);
  if (byTime != 0) return byTime;
  return b.id.compareTo(a.id);
}

class InvitePromptPinPlacement {
  const InvitePromptPinPlacement({
    required this.pinnedReceipts,
    required this.collapsedReceipts,
    required this.collapsedCount,
    required this.liftedReceiptIds,
  });

  final List<AttentionReceipt> pinnedReceipts;
  final List<AttentionReceipt> collapsedReceipts;
  final int collapsedCount;
  final Set<String> liftedReceiptIds;
}

/// "Read all" (#601): a refusal is shown, never a silent no-op. Shared by
/// the pane and the screens whose app bar owns the action.
Future<void> markAllUpdatesSeen(BuildContext context) async {
  final ok = await context.read<UpdatesFeedCubit>().markAllSeen();
  if (ok || !context.mounted) return;
  showSnackBar(
    context,
    text: L10n.of(context)!.updatesMarkAllSeenFailed,
    isError: true,
  );
}
