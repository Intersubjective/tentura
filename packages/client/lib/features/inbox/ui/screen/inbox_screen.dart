import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/attention_case.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_summary.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/undo_snack_bar.dart';
import 'package:tentura/features/home/ui/widget/home_rail_layout.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/home/ui/bloc/home_attention_cubit.dart';
import 'package:tentura/features/home/ui/widget/own_paused_chip.dart';
import 'package:tentura/features/statement/ui/bloc/feedback_prompt_cubit.dart';
import 'package:tentura/features/statement/ui/bloc/statement_activity_cubit.dart';
import 'package:tentura/features/updates/ui/bloc/updates_feed_cubit.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/widget/show_anchored_popup_menu.dart';
import '../bloc/activity_offers_cubit.dart';
import '../bloc/activity_quiet_cubit.dart';
import '../bloc/inbox_cubit.dart';
import '../bloc/quiet_offer_cubit.dart';
import '../widget/activity_filter_pane.dart';
import '../widget/activity_stream_view.dart';
import '../widget/quiet_offer_notice.dart';

@RoutePage()
class InboxScreen extends StatefulWidget implements AutoRouteWrapper {
  const InboxScreen({
    @QueryParam(kQueryHomeTab) this.initialTab,
    @QueryParam(kQueryStatementReview) this.statementReview,
    @QueryParam(kQueryStatementResponse) this.statementResponse,
    super.key,
  });

  final String? initialTab;

  /// The revision of a statement to open over Activity.
  final String? statementReview;
  final String? statementResponse;

  StatementNotice? get linkedStatement => switch ((
    statementReview,
    statementResponse,
  )) {
    (final id?, _) when id.isNotEmpty => (
      kind: StatementNoticeKind.review,
      revisionId: id,
    ),
    (_, final id?) when id.isNotEmpty => (
      kind: StatementNoticeKind.response,
      revisionId: id,
    ),
    _ => null,
  };

  @override
  Widget wrappedRoute(BuildContext context) => MultiBlocProvider(
    providers: [
      BlocProvider(create: (_) => StatementActivityCubit()),
      BlocProvider(create: (_) => FeedbackPromptCubit()),
      BlocProvider(create: (_) => QuietOfferCubit()),
      BlocProvider(
        create: (context) => ActivityQuietCubit(
          userId: context.read<ProfileCubit>().state.profile.id,
        ),
      ),
    ],
    // The group of quiet forwards is closed whenever Activity is opened, and
    // the setting that answers a quiet offer may have changed elsewhere.
    child: BlocListener<HomeAttentionCubit, HomeAttentionState>(
      listenWhen: (prev, curr) =>
          (prev.activeHomeTab == HomeTab.inbox) !=
          (curr.activeHomeTab == HomeTab.inbox),
      listener: (context, state) => state.activeHomeTab == HomeTab.inbox
          ? context.read<QuietOfferCubit>().reask()
          : context.read<ActivityQuietCubit>().collapse(),
      child: this,
    ),
  );

  @override
  State<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends State<InboxScreen> {
  var _lastHandledReceiptsOpenCount = 0;
  final ScrollController _activityScrollController = ScrollController();
  final _pageTitleKey = GlobalKey();

  /// The stream's counts, for the filters beside it.
  final _activitySummary = ValueNotifier<String?>(null);
  var _titleScrolledOff = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialTab == kInboxTabReceipts) {
      _lastHandledReceiptsOpenCount = -1;
    }
    _openLinkedStatement();
  }

  @override
  void didUpdateWidget(InboxScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.linkedStatement != oldWidget.linkedStatement) {
      _openLinkedStatement();
    }
  }

  /// Once the navigation to it is over, and once only: the address goes back
  /// to that of Activity, so nothing that restores it opens this again.
  void _openLinkedStatement() {
    final notice = widget.linkedStatement;
    if (notice == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.router.root.markUrlStateForReplace();
      unawaited(context.router.navigate(InboxRoute()));
      unawaited(context.read<StatementActivityCubit>().open(notice));
    });
  }

  @override
  void dispose() {
    _activityScrollController.dispose();
    _activitySummary.dispose();
    super.dispose();
  }

  void _consumeReceiptsIntentIfNeeded(BuildContext context) {
    final reselect = context.read<HomeTabReselectCubit>().state;
    final fromRoute = widget.initialTab == kInboxTabReceipts;
    final fromReselect =
        reselect.inboxReceiptsOpenCount > _lastHandledReceiptsOpenCount;
    if (!fromRoute && !fromReselect) return;
    _lastHandledReceiptsOpenCount = reselect.inboxReceiptsOpenCount;
  }

  void _scrollActivityFeedToTop() {
    if (!_activityScrollController.hasClients) return;
    unawaited(
      _activityScrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return _InboxReceiptsIntentBinder(
      onFirstFrame: _consumeReceiptsIntentIfNeeded,
      child: _InboxMovedSnackBarDismisser(
        child: BlocListener<HomeTabReselectCubit, HomeTabReselectState>(
          listenWhen: (prev, curr) =>
              prev.inboxReselectCount != curr.inboxReselectCount,
          listener: (context, _) => _scrollActivityFeedToTop(),
          child: BlocListener<HomeTabReselectCubit, HomeTabReselectState>(
            listenWhen: (prev, curr) =>
                prev.inboxReceiptsOpenCount != curr.inboxReceiptsOpenCount,
            listener: (context, state) {
              _lastHandledReceiptsOpenCount = state.inboxReceiptsOpenCount;
            },
            child: BlocListener<InboxCubit, InboxState>(
              listenWhen: (prev, curr) =>
                  curr.pendingMovedNudge != null &&
                  prev.pendingMovedNudge != curr.pendingMovedNudge,
              listener: (context, state) {
                final msg = state.pendingMovedNudge;
                if (msg == null) return;
                final l10n = L10n.of(context)!;
                showSnackBar(
                  context,
                  text: msg.toL10n(l10n.localeName),
                  action: msg.navigatesToRejectedArchive
                      ? SnackBarAction(
                          label: l10n.inboxViewInTab,
                          onPressed: () {
                            unawaited(openInboxRejectedArchive(context));
                          },
                        )
                      : null,
                );
                context.read<InboxCubit>().clearPendingMovedNudge();
              },
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final hasFilterPane = TenturaFilterPaneLayout.fits(
                    context,
                    constraints.maxWidth,
                  );
                  final desktop = HomeRailLayout.usesExtendedRail(context);
                  final scheme = Theme.of(context).colorScheme;
                  final l10n = L10n.of(context)!;

                  return Scaffold(
                    backgroundColor: scheme.surface,
                    appBar: desktop
                        ? null
                        : TenturaTopBar.of(
                            context,
                            tone: TenturaTopBarTone.primary,
                            title: TenturaPageTitle.toolbarTitle(
                              context,
                              _titleScrolledOff && !hasFilterPane
                                  ? l10n.inbox
                                  : null,
                            ),
                            // The filter pane lists all that the menu holds.
                            actions: hasFilterPane
                                ? null
                                : const [_InboxOverflowMenu()],
                            account: OwnPausedChip.compactToolbar(context),
                          ),
                    body: SafeArea(
                      minimum: TenturaFilterPaneLayout.screenPadding(
                        context,
                        besidePane: hasFilterPane,
                      ),
                      child: TenturaFilterPaneLayout(
                        pane: hasFilterPane
                            ? ValueListenableBuilder(
                                valueListenable: _activitySummary,
                                builder: (context, summary, _) =>
                                    ActivityFilterPane(
                                      section: ActivitySection.current,
                                      summary: summary,
                                      onSection: (section) => unawaited(
                                        _openArchive(context, section),
                                      ),
                                      footer: const _DismissAllAction(),
                                    ),
                              )
                            : null,
                        content: TenturaPageTitle.watchScroll(
                          context,
                          titleKey: _pageTitleKey,
                          onScrolledOff: (scrolled) {
                            if (scrolled != _titleScrolledOff) {
                              setState(() => _titleScrolledOff = scrolled);
                            }
                          },
                          child: Column(
                            children: [
                              Expanded(
                                child: _inboxActivityFeedBody(
                                  context,
                                  scrollController: _activityScrollController,
                                  pageTitleKey: hasFilterPane
                                      ? null
                                      : _pageTitleKey,
                                  // Large text can displace the filter pane even
                                  // beside a desktop rail. Keep its menu in the heading.
                                  titleTrailing: desktop && !hasFilterPane
                                      ? const _InboxOverflowMenu()
                                      : null,
                                  summary: _activitySummary,
                                ),
                              ),
                              // Only the route provides it.
                              if (context.read<QuietOfferCubit?>() != null)
                                const QuietOfferNotice(),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _InboxReceiptsIntentBinder extends StatefulWidget {
  const _InboxReceiptsIntentBinder({
    required this.onFirstFrame,
    required this.child,
  });

  final void Function(BuildContext context) onFirstFrame;
  final Widget child;

  @override
  State<_InboxReceiptsIntentBinder> createState() =>
      _InboxReceiptsIntentBinderState();
}

class _InboxReceiptsIntentBinderState
    extends State<_InboxReceiptsIntentBinder> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.onFirstFrame(context);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Hides the "beacon moved" snack bar when the user leaves the Inbox home tab.
class _InboxMovedSnackBarDismisser extends StatelessWidget {
  const _InboxMovedSnackBarDismisser({required this.child});

  final Widget child;

  void _clearSnackBars(BuildContext context) {
    resolveSnackBarMessenger(context)?.clearSnackBars();
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<HomeAttentionCubit, HomeAttentionState>(
      listenWhen: (prev, curr) =>
          prev.activeHomeTab == HomeTab.inbox &&
          curr.activeHomeTab != HomeTab.inbox,
      listener: (context, _) => _clearSnackBars(context),
      child: child,
    );
  }
}

Widget _inboxActivityFeedBody(
  BuildContext context, {
  required ScrollController scrollController,
  required GlobalKey? pageTitleKey,
  required Widget? titleTrailing,
  required ValueNotifier<String?> summary,
}) {
  final userId = context.read<ProfileCubit>().state.profile.id;
  return MultiBlocProvider(
    providers: [
      BlocProvider(
        create: (context) {
          final cubit = ActivityOffersCubit(userId: userId);
          unawaited(cubit.loadFirst());
          return cubit;
        },
      ),
      BlocProvider(
        create: (_) => UpdatesFeedCubit(
          destinationId: AttentionFeedDestinationId.activityStream,
        ),
      ),
    ],
    child: ActivityStreamView(
      scrollController: scrollController,
      pageTitleKey: pageTitleKey,
      titleTrailing: titleTrailing,
      summary: summary,
      // Only the route provides them.
      statements: context.read<StatementActivityCubit?>(),
      feedback: context.read<FeedbackPromptCubit?>(),
      quiet: context.read<ActivityQuietCubit?>(),
    ),
  );
}

/// Runs the sweep and reports what actually happened.
///
/// §4 forbids celebrating "all clear" after a partial sweep or a failure, and
/// requires an explicit dismissal to be undoable for a short window. So there
/// are four outcomes and four messages, and the only one that mentions a
/// count it did not achieve is none of them.
Future<void> _runDismissAll(
  BuildContext context,
  AttentionCase attention, {
  String? operationId,
}) async {
  final l10n = L10n.of(context)!;
  final result = await attention.dismissAll(operationId: operationId);
  if (!context.mounted) return;

  if (!result.status.isComplete && !result.needsResume) {
    // Denied, stale or unknown: nothing to celebrate and nothing to resume.
    showSnackBar(context, text: l10n.inboxDismissAllFailed, isError: true);
    return;
  }

  if (result.needsResume) {
    // A bounded sweep is one gesture: resuming reuses the **same** operation
    // id, or the server captures a second membership.
    showSnackBar(
      context,
      text: l10n.inboxDismissAllPartial(result.appliedCount),
      action: SnackBarAction(
        label: l10n.inboxDismissAllContinue,
        onPressed: () => unawaited(
          _runDismissAll(context, attention, operationId: result.operationId),
        ),
      ),
    );
    return;
  }

  if (result.appliedCount == 0) {
    showSnackBar(context, text: l10n.inboxDismissAllNothing);
    return;
  }

  // "Cleared N", never "all clear": the pinned decision zone may still be on
  // the surface, and saying otherwise is the §4 _Avoid_ line.
  final text = l10n.inboxDismissAllCleared(result.appliedCount);
  final undoToken = result.undoToken;
  if (result.canUndo && undoToken != null) {
    showUndoSnackBar(
      context,
      text: text,
      undoLabel: l10n.inboxDismissAllUndo,
      onUndo: () => unawaited(
        _undoDismissAll(
          context,
          attention,
          operationId: result.operationId,
          undoToken: undoToken,
        ),
      ),
    );
  } else {
    showSnackBar(context, text: text);
  }
}

Future<void> _undoDismissAll(
  BuildContext context,
  AttentionCase attention, {
  required String operationId,
  required String undoToken,
}) async {
  final l10n = L10n.of(context)!;
  final result = await attention.undoDismissAll(
    operationId: operationId,
    undoToken: undoToken,
  );
  if (!context.mounted) return;
  if (result.isRefused || !result.status.isComplete) {
    showSnackBar(context, text: l10n.inboxDismissAllUndoFailed, isError: true);
    return;
  }
  showSnackBar(context, text: l10n.inboxDismissAllUndone(result.restoredCount));
}

class _InboxOverflowMenu extends StatelessWidget {
  const _InboxOverflowMenu();

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final attention = GetIt.I<AttentionCase>();
    final watchingCount = context.select<InboxCubit, int>(
      (cubit) => cubit.state.watching.length,
    );

    return StreamBuilder<AttentionSurfaceSummary>(
      stream: attention.surfaceSummary,
      initialData: const AttentionSurfaceSummary(),
      builder: (context, snapshot) {
        return Builder(
          builder: (anchor) => IconButton(
            icon: const Icon(Icons.more_vert),
            tooltip: l10n.inboxOverflowMenuTooltip,
            padding: EdgeInsets.zero,
            onPressed: () async {
              final selected = await showAnchoredPopupMenu<String>(
                anchorContext: anchor,
                sheetTitle: l10n.inboxOverflowMenuTooltip,
                items: [
                  PopupMenuItem<String>(
                    value: 'watching',
                    child: Text('${l10n.inboxWatching} ($watchingCount)'),
                  ),
                  PopupMenuItem<String>(
                    value: 'rejected',
                    child: Text(l10n.inboxRejectedTitle),
                  ),
                  PopupMenuItem<String>(
                    value: 'history',
                    child: Text(l10n.notificationHistoryTitle),
                  ),
                  const PopupMenuDivider(),
                  PopupMenuItem<String>(
                    value: 'dismissAll',
                    // Sweep membership is independent of unread or pending decisions.
                    enabled: snapshot.data?.forYouSweepEligible ?? false,
                    child: Text(l10n.inboxDismissAllMenuItem),
                  ),
                ],
              );
              if (selected == null) return;
              if (!context.mounted) return;
              switch (selected) {
                case 'watching':
                  unawaited(_openArchive(context, ActivitySection.watching));
                case 'rejected':
                  unawaited(_openArchive(context, ActivitySection.rejected));
                case 'history':
                  unawaited(_openArchive(context, ActivitySection.history));
                case 'dismissAll':
                  unawaited(_runDismissAll(context, attention));
              }
            },
          ),
        );
      },
    );
  }
}

/// «Dismiss all» under the filters, when Activity has no menu.
class _DismissAllAction extends StatelessWidget {
  const _DismissAllAction();

  @override
  Widget build(BuildContext context) {
    final attention = GetIt.I<AttentionCase>();
    return StreamBuilder<AttentionSurfaceSummary>(
      stream: attention.surfaceSummary,
      initialData: const AttentionSurfaceSummary(),
      builder: (context, snapshot) => Padding(
        padding: EdgeInsets.symmetric(horizontal: context.tt.screenHPadding),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: TenturaTextAction(
            label: L10n.of(context)!.inboxDismissAllMenuItem,
            flushStart: true,
            flushEnd: true,
            inActionRow: true,
            onPressed: snapshot.data?.forYouSweepEligible ?? false
                ? () => unawaited(_runDismissAll(context, attention))
                : null,
          ),
        ),
      ),
    );
  }
}

Future<void> _openArchive(BuildContext context, ActivitySection section) =>
    switch (section) {
      ActivitySection.current => Future.value(),
      ActivitySection.watching => openInboxWatchingArchive(context),
      ActivitySection.rejected => openInboxRejectedArchive(context),
      ActivitySection.history => openNotificationHistory(context),
    };

/// From one of Activity's lists to another, beside the filters: it takes the
/// place of the open one, so that Back always leads to Activity.
Future<void> switchActivitySection(
  BuildContext context,
  ActivitySection section,
) async {
  final router = context.router;
  switch (section) {
    case ActivitySection.current:
      await GetIt.I<AppNavigator>().openHomeTab(HomeTab.inbox);
    case ActivitySection.watching:
      await router.replace(InboxWatchingRoute());
    case ActivitySection.rejected:
      await router.replace(const InboxRejectedRoute());
    case ActivitySection.history:
      await router.replace(const UpdatesRoute());
  }
}

/// Pushes full-screen rejected archive, then refreshes the tab inbox when popped.
Future<void> openInboxRejectedArchive(BuildContext context) async {
  final cubit = context.read<InboxCubit>();
  await context.router.push(const InboxRejectedRoute());
  if (!context.mounted) return;
  await cubit.fetch();
}

/// Pushes full-screen watching archive, then refreshes the tab inbox when popped.
Future<void> openInboxWatchingArchive(BuildContext context) async {
  final cubit = context.read<InboxCubit>();
  await context.router.push(InboxWatchingRoute());
  if (!context.mounted) return;
  await cubit.fetch();
}

/// Pushes the all-surfaces notification history screen.
Future<void> openNotificationHistory(BuildContext context) async {
  await context.router.push(const UpdatesRoute());
}
