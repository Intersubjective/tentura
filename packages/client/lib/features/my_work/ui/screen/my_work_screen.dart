import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:tentura/domain/util/availability_presets.dart';
import 'package:tentura/features/home/ui/widget/home_account_avatar_button.dart';
import 'package:tentura/features/home/ui/widget/own_paused_chip.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/notification/ui/bloc/fcm_cubit.dart';
import 'package:tentura/features/notification/ui/bloc/fcm_state.dart';
import 'package:tentura/features/notification/ui/widget/notification_permission_banner.dart';
import 'package:tentura/features/settings/ui/bloc/email_discoverability_cubit.dart';
import 'package:tentura/features/settings/ui/widget/email_discoverability_control.dart';
import 'package:tentura_root/domain/enums.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/features/auth/domain/exception.dart';
import 'package:tentura/ui/widget/screen_load_error_panel.dart';
import 'package:tentura/ui/util/ui_utils.dart' show showSnackBar;
import 'package:tentura/ui/widget/first_load_gate.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_first_load_progress.dart';
import 'package:tentura/ui/widget/shell_banner_slot.dart';
import 'package:tentura/ui/widget/show_anchored_popup_menu.dart';

import 'package:tentura/features/home/domain/entity/home_activation.dart';
import 'package:tentura/features/home/ui/bloc/home_activation_cubit.dart';
import 'package:tentura/features/home/ui/bloc/home_attention_cubit.dart';
import 'package:tentura/features/home/ui/widget/home_orientation_panel.dart';
import 'package:tentura/features/home/ui/widget/orientation_inviter_builder.dart';
import 'package:tentura/features/inbox/ui/bloc/inbox_operational_cubit.dart';

import 'package:tentura/features/my_work/domain/derive_my_work_sections.dart';
import 'package:tentura/features/my_work/domain/entity/my_work_card_view_model.dart';
import 'package:tentura/features/my_work/domain/my_desk_caught_up.dart';
import 'package:tentura/features/my_work/ui/my_work_filter_display_label.dart';
import 'package:tentura/ui/widget/caught_up_panel.dart';
import '../bloc/my_work_cubit.dart';
import '../widget/my_work_cards.dart';
import '../widget/my_work_empty_body.dart';

@RoutePage()
class MyWorkScreen extends StatefulWidget implements AutoRouteWrapper {
  const MyWorkScreen({super.key});

  @override
  Widget wrappedRoute(BuildContext context) => this;

  @override
  State<MyWorkScreen> createState() => _MyWorkScreenState();
}

class _MyWorkScreenState extends State<MyWorkScreen> {
  final ScrollController _listScrollController = ScrollController();
  final _pageTitleKey = GlobalKey();
  final _filterChips = TenturaFilterChipRow<MyWorkFilter>();
  var _titleScrolledOff = false;
  final _cardKeys = <String, GlobalKey>{};

  GlobalKey _cardKey(String beaconId) =>
      _cardKeys.putIfAbsent(beaconId, GlobalKey.new);

  @override
  void dispose() {
    _listScrollController.dispose();
    super.dispose();
  }

  /// Reselecting the open tab: bring the first Request that needs the viewer
  /// into view, or go to the top when none does.
  Future<void> _revealFirstNeedingAttention(MyWorkCubit cubit) async {
    final state = cubit.state;
    final target = firstMyWorkCardNeedingAttention(
      sections: deriveMyWorkSections(
        cards: state.visibleCards,
        attentionByBeacon: state.attentionByBeacon,
        filter: state.filter,
      ),
      attentionByBeacon: state.attentionByBeacon,
    );
    final controller = _listScrollController;
    // The list has just been rebuilt for the reset filter and sort.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || !controller.hasClients) return;
    if (target == null) {
      await controller.animateTo(
        0,
        duration: kThemeAnimationDuration,
        curve: Curves.easeOut,
      );
      return;
    }
    final key = _cardKey(target.beaconId);
    // Cards far from the viewport are not built; walk down from the top
    // until the target is.
    if (key.currentContext == null) controller.jumpTo(0);
    while (key.currentContext == null &&
        controller.offset < controller.position.maxScrollExtent) {
      controller.jumpTo(
        math.min(
          controller.offset + controller.position.viewportDimension,
          controller.position.maxScrollExtent,
        ),
      );
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !controller.hasClients) return;
    }
    final cardContext = key.currentContext;
    if (cardContext == null || !cardContext.mounted) return;
    await Scrollable.ensureVisible(
      cardContext,
      duration: kThemeAnimationDuration,
      curve: Curves.easeOut,
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final useExpandedPane = context.windowClass == WindowClass.expanded;
    final useCompactTopBar = context.windowClass == WindowClass.compact;
    final tt = context.tt;
    // Work is about Requests: «+» starts one. Posts start from Posts' «+».
    final createButton = IconButton(
      tooltip: l10n.newBeacon,
      onPressed: () => context.read<ScreenCubit>().showBeaconCreate(),
      icon: const Icon(Icons.add),
    );
    final profileCubit = GetIt.I.isRegistered<ProfileCubit>()
        ? GetIt.I<ProfileCubit>()
        : null;

    Widget buildBar({required bool isPaused}) => Scaffold(
      backgroundColor: scheme.surface,
      appBar: TenturaTopBar.of(
        context,
        tone: TenturaTopBarTone.primary,
        alignment: useExpandedPane
            ? TenturaTopBarAlignment.fullWidth
            : TenturaTopBarAlignment.content,
        title: TenturaPageTitle.toolbarTitle(
          context,
          _titleScrolledOff ? l10n.myWork : null,
        ),
        actions: [
          if (useCompactTopBar) createButton,
          if (useCompactTopBar)
            IconButton(
              tooltip: l10n.myWorkFilterSortTitle,
              onPressed: () => unawaited(_showMyWorkFilterSort(context)),
              icon: const Icon(Icons.tune),
            ),
        ],
        account: useCompactTopBar ? const HomeAccountAvatarButton() : null,
        bottom: useCompactTopBar && isPaused
            ? const _MyWorkTopBarPausedBottom()
            : null,
      ),
      body: SafeArea(
        minimum: EdgeInsets.symmetric(horizontal: tt.screenHPadding),
        child: TenturaPageTitle.watchScroll(
          context,
          titleKey: _pageTitleKey,
          onScrolledOff: (scrolled) {
            if (scrolled != _titleScrolledOff) {
              setState(() => _titleScrolledOff = scrolled);
            }
          },
          child: _MyWorkBody(
            listScrollController: _listScrollController,
            cardKey: _cardKey,
            pageTitleKey: _pageTitleKey,
            filterChips: _filterChips,
          ),
        ),
      ),
    );

    final content = profileCubit == null
        ? buildBar(isPaused: false)
        : BlocSelector<ProfileCubit, ProfileState, bool>(
            bloc: profileCubit,
            selector: (state) {
              final availability = state.profile.availability;
              final todayUtc = availabilityTodayUtc();
              return availability.resumeOn != null &&
                  availability.effectiveOn(todayUtc) == AvailabilityView.paused;
            },
            builder: (context, isPaused) => buildBar(isPaused: isPaused),
          );

    return BlocListener<HomeTabReselectCubit, HomeTabReselectState>(
      listenWhen: (prev, curr) =>
          prev.myWorkReselectCount != curr.myWorkReselectCount,
      listener: (context, _) {
        final cubit = context.read<MyWorkCubit>()
          ..setFilter(MyWorkFilter.active)
          ..setSort(MyWorkSort.recent);
        unawaited(_revealFirstNeedingAttention(cubit));
      },
      child: content,
    );
  }
}

class _MyWorkTopBarPausedBottom extends StatelessWidget
    implements PreferredSizeWidget {
  const _MyWorkTopBarPausedBottom();

  @override
  Size get preferredSize => const Size.fromHeight(28);

  @override
  Widget build(BuildContext context) {
    return const Align(
      alignment: Alignment.centerRight,
      child: OwnPausedChip(dense: true),
    );
  }
}

String _labelForFilter(L10n l10n, MyWorkFilter filter) =>
    myWorkFilterDisplayLabel(l10n, filter, forTopBarChip: false);

String _labelForSort(L10n l10n, MyWorkSort sort) => switch (sort) {
  MyWorkSort.recent => l10n.myWorkSortRecent,
  MyWorkSort.oldest => l10n.myWorkSortOldest,
  MyWorkSort.alphabetical => l10n.myWorkSortAlphabetical,
};

MyWorkFilter? _extraScope(MyWorkFilter filter) => switch (filter) {
  MyWorkFilter.authored || MyWorkFilter.all => filter,
  _ => null,
};

// Both surfaces use the same choices and actions. Merely opening or
// dismissing either surface never writes a filter or sort preference.
typedef _Choice = ({String label, bool checked, VoidCallback apply});

Future<void> _showMyWorkFilterSort(BuildContext context) async {
  final l10n = L10n.of(context)!;
  final cubit = context.read<MyWorkCubit>();
  final state = cubit.state;
  final scope = _extraScope(state.filter);
  final sortChoices = <_Choice>[
    for (final sort in MyWorkSort.values)
      (
        label: _labelForSort(l10n, sort),
        checked: state.sort == sort,
        apply: () => cubit.setSort(sort),
      ),
  ];
  final showChoices = <_Choice>[
    (
      label: l10n.myWorkScopeNone,
      checked: scope == null,
      apply: () {
        if (scope != null) cubit.setFilter(MyWorkFilter.active);
      },
    ),
    for (final filter in [MyWorkFilter.authored, MyWorkFilter.all])
      (
        label: _labelForFilter(l10n, filter),
        checked: scope == filter,
        apply: () => cubit.setFilter(filter),
      ),
  ];
  final groups = [
    (label: l10n.myWorkSortSectionLabel, choices: sortChoices),
    (label: l10n.myWorkShowSectionLabel, choices: showChoices),
  ];
  final VoidCallback? apply;
  if (context.windowClass == WindowClass.compact) {
    apply = await showTenturaAdaptiveSheet<VoidCallback>(
      context: context,
      useRootNavigator: true,
      useBottomSafeArea: true,
      builder: (context) => TenturaSheetBody(
        header: TenturaSheetHeader(
          title: l10n.myWorkFilterSortTitle,
          subtitle: state.filter == MyWorkFilter.helpOffered
              ? l10n.myWorkFilterHelping
              : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final group in groups) ...[
              Text(
                group.label,
                style: TenturaText.labelLarge(context.tt.text),
              ),
              RadioGroup<_Choice>(
                groupValue: group.choices.singleWhere(
                  (choice) => choice.checked,
                ),
                onChanged: (choice) => Navigator.pop(context, choice?.apply),
                child: Column(
                  children: [
                    for (final choice in group.choices)
                      RadioListTile<_Choice>(
                        value: choice,
                        title: Text(choice.label),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  } else {
    apply = await showAnchoredPopupMenu<VoidCallback>(
      anchorContext: context,
      items: [
        for (final group in groups) ...[
          PopupMenuItem<VoidCallback>(
            enabled: false,
            child: Text(
              group.label,
              style: TenturaText.labelLarge(context.tt.text),
            ),
          ),
          for (final choice in group.choices)
            PopupMenuItem<VoidCallback>(
              value: choice.apply,
              child: Semantics(
                checked: choice.checked,
                inMutuallyExclusiveGroup: true,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: context.tt.iconTextGap,
                  children: [
                    Icon(
                      choice.checked
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                    ),
                    Flexible(child: Text(choice.label)),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }
  if (context.mounted) apply?.call();
}

String? _deskSummary(L10n l10n, List<MyWorkDeskSectionGroup> sections) {
  final parts = [
    for (final group in sections)
      ?(switch (group.section) {
        MyWorkDeskSection.needsYou => l10n.myWorkSummaryNeedsYou(
          group.cards.length,
        ),
        MyWorkDeskSection.inProgress => l10n.myWorkSummaryInProgress(
          group.cards.length,
        ),
        MyWorkDeskSection.finished => l10n.myWorkSummaryFinished(
          group.cards.length,
        ),
        MyWorkDeskSection.unlabeled => null,
      }),
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

class _MyWorkBody extends StatelessWidget {
  const _MyWorkBody({
    required this.listScrollController,
    required this.cardKey,
    required this.pageTitleKey,
    required this.filterChips,
  });

  final ScrollController listScrollController;
  final GlobalKey Function(String beaconId) cardKey;
  final GlobalKey pageTitleKey;
  final TenturaFilterChipRow<MyWorkFilter> filterChips;

  bool _shouldRebuild(MyWorkState p, MyWorkState c) {
    if (p.firstLoadDone != c.firstLoadDone ||
        p.status != c.status ||
        p.filter != c.filter ||
        p.sort != c.sort ||
        p.archivedFetchInProgress != c.archivedFetchInProgress ||
        p.hasError != c.hasError) {
      return true;
    }
    if (p.nonArchivedCards.length != c.nonArchivedCards.length ||
        p.archivedCards.length != c.archivedCards.length) {
      return true;
    }
    if (p.draftCount != c.draftCount ||
        p.archivedCountHint != c.archivedCountHint) {
      return true;
    }
    if (p.nonArchivedCards != c.nonArchivedCards ||
        p.archivedCards != c.archivedCards) {
      return true;
    }
    if (p.attentionByBeacon != c.attentionByBeacon ||
        p.attentionLoaded != c.attentionLoaded) {
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final cubit = context.read<MyWorkCubit>();
    final tt = context.tt;
    return _MyWorkLoadReport(
      child: BlocBuilder<MyWorkCubit, MyWorkState>(
        buildWhen: _shouldRebuild,
        builder: (_, state) {
          final listBody = _MyWorkListBody(
            state: state,
            cubit: cubit,
            l10n: l10n,
            tt: tt,
            scrollController: listScrollController,
            cardKey: cardKey,
            pageTitleKey: pageTitleKey,
            filterChips: filterChips,
          );
          return TenturaFirstLoadGate(
            ready: state.firstLoadDone,
            progress: myWorkFirstLoadProgress(state, l10n),
            error: state.loadError,
            onRetry: cubit.fetch,
            onSignInAgain: () => unawaited(
              GetIt.I<RootRouter>().push(RecoverRoute()),
            ),
            child: TenturaContentColumn(
              maxWidth: context.windowClass == WindowClass.expanded
                  ? TenturaSpacing.requestsContentMaxWidth
                  : null,
              child: listBody,
            ),
          );
        },
      ),
    );
  }
}

/// One transient desk failure per streak: the second consecutive miss, or
/// the one still showing when this screen goes away.
class _MyWorkLoadReport extends StatefulWidget {
  const _MyWorkLoadReport({required this.child});

  final Widget child;

  @override
  State<_MyWorkLoadReport> createState() => _MyWorkLoadReportState();
}

class _MyWorkLoadReportState extends State<_MyWorkLoadReport> {
  final _gate = ScreenLoadReportGate();
  bool _onScreen = true;

  @override
  void activate() {
    super.activate();
    _onScreen = true;
  }

  @override
  void deactivate() {
    // Stream events can still reach a mounted listener while its element tree
    // is being removed. It no longer owns a scaffold to present an error on.
    _onScreen = false;
    super.deactivate();
  }

  @override
  void dispose() {
    _gate.reportFinal();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final cubit = context.read<MyWorkCubit>();
    return BlocListener<MyWorkCubit, MyWorkState>(
      listenWhen: (previous, current) =>
          _onScreen &&
          (previous.loadError != current.loadError ||
              previous.refreshError != current.refreshError),
      listener: (context, state) {
        if (state.refreshError case final error?) {
          final details = describeScreenLoadError(error: error, l10n: l10n);
          showSnackBar(
            context,
            isError: true,
            text: details.message,
            action: SnackBarAction(
              label: l10n.myWorkRetry,
              onPressed: () {
                if (!cubit.isClosed) unawaited(cubit.fetch(showLoading: false));
              },
            ),
          );
        }
        final error = state.loadError ?? state.refreshError;
        if (error is AuthSessionLostException) {
          GetIt.I<AuthCubit>().noteAuthSessionLoss(error);
        }
        _gate.observe(
          label: 'MyWork',
          error: error,
          details: error == null
              ? null
              : describeScreenLoadError(error: error, l10n: l10n),
        );
      },
      child: widget.child,
    );
  }
}

class _MyWorkListBody extends StatelessWidget {
  const _MyWorkListBody({
    required this.state,
    required this.cubit,
    required this.l10n,
    required this.tt,
    required this.scrollController,
    required this.cardKey,
    required this.pageTitleKey,
    required this.filterChips,
  });

  final MyWorkState state;
  final MyWorkCubit cubit;
  final L10n l10n;
  final TenturaTokens tt;
  final ScrollController scrollController;
  final GlobalKey Function(String beaconId) cardKey;
  final GlobalKey pageTitleKey;
  final TenturaFilterChipRow<MyWorkFilter> filterChips;

  Widget _buildTitle(BuildContext context, String? summary) {
    // Drafts and Archived have no summary of their own; they keep the space
    // of the Active one (#1588).
    final activeSummary = _deskSummary(
      l10n,
      deriveMyWorkSections(
        cards: state.copyWith(filter: MyWorkFilter.active).visibleCards,
        attentionByBeacon: state.attentionByBeacon,
        filter: MyWorkFilter.active,
      ),
    );
    final fcm = GetIt.I.maybeGet<FcmCubit>();
    final email = GetIt.I.maybeGet<EmailDiscoverabilityCubit>();
    final windowClass = context.windowClass;
    final compact = windowClass == WindowClass.compact;
    final sort = compact
        ? null
        : Builder(
            builder: (anchor) => TextButton.icon(
              onPressed: () => unawaited(_showMyWorkFilterSort(anchor)),
              icon: const Icon(Icons.arrow_drop_down),
              iconAlignment: IconAlignment.end,
              label: Text(_labelForSort(l10n, state.sort)),
            ),
          );

    Widget title(BuildContext context, int count) {
      final chip = count == 0
          ? null
          : TenturaSetupChip(
              count: count,
              onTap: () => unawaited(_showSetup(context, fcm)),
            );
      return TenturaPageTitle.sliver(
        key: pageTitleKey,
        title: l10n.myWork,
        subtitle: summary,
        reservedSubtitle: activeSummary,
        subtitleTrailing: compact ? chip : null,
        trailing: chip != null && sort != null
            ? Wrap(
                alignment: WrapAlignment.end,
                spacing: tt.iconTextGap,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [sort, chip],
              )
            : sort,
      );
    }

    Widget withEmail(BuildContext context, bool notificationUnanswered) {
      final count = notificationUnanswered ? 1 : 0;
      return email == null
          ? title(context, count)
          : BlocSelector<
              EmailDiscoverabilityCubit,
              EmailDiscoverabilityState?,
              bool
            >(
              bloc: email,
              selector: (state) => state?.explainerDismissed == false,
              builder: (context, emailUnanswered) =>
                  title(context, count + (emailUnanswered ? 1 : 0)),
            );
    }

    return fcm == null
        ? withEmail(context, false)
        : BlocSelector<FcmCubit, FcmState, bool>(
            bloc: fcm,
            selector: (state) => state.showsPermissionPrompt,
            builder: withEmail,
          );
  }

  Future<void> _showSetup(BuildContext context, FcmCubit? fcm) async {
    await showTenturaAdaptiveSheet<void>(
      context: context,
      useRootNavigator: true,
      useBottomSafeArea: true,
      builder: (context) => TenturaSheetBody(
        header: TenturaSheetHeader(title: l10n.setupSheetTitle),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: context.tt.rowGap,
          children: [
            if (fcm != null) NotificationPermissionBanner(cubit: fcm),
            EmailDiscoverabilityControl.setup(l10n: l10n),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (state.isLoading && !state.firstLoadDone) {
      return const SizedBox.shrink();
    }
    if (state.hasError) {
      final error = state.loadError!;
      final details = describeScreenLoadError(error: error, l10n: l10n);
      return ScreenLoadErrorPanel(
        details: details,
        onRetry: cubit.fetch,
        onSignInAgain: details.kind == ScreenLoadErrorKind.session
            ? () => unawaited(
                GetIt.I<RootRouter>().push(RecoverRoute()),
              )
            : null,
      );
    }
    final archiveLoading =
        state.filter == MyWorkFilter.archived &&
        !state.archivedDataFetched &&
        state.archivedFetchInProgress;
    final cards = state.visibleCards;
    final sections = deriveMyWorkSections(
      cards: cards,
      attentionByBeacon: state.attentionByBeacon,
      filter: state.filter,
    );
    final scope = _extraScope(state.filter);
    final chrome = [
      _buildTitle(context, _deskSummary(l10n, sections)),
      SliverToBoxAdapter(
        child: filterChips.build(
          context,
          items: [
            for (final filter in kMyWorkPrimaryFilters)
              (
                value: filter,
                label: _labelForFilter(l10n, filter),
                count: filter == MyWorkFilter.drafts ? state.draftCount : 0,
              ),
          ],
          selected: state.filter,
          onSelected: cubit.setFilter,
          extraScope: scope == null
              ? null
              : (
                  label: _labelForFilter(l10n, scope),
                  onRemove: () => cubit.setFilter(MyWorkFilter.active),
                ),
        ),
      ),
      if (state.filter == MyWorkFilter.archived && !archiveLoading)
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: tt.rowGap),
            child: TenturaNotice(message: l10n.myWorkArchivedIntro),
          ),
        ),
    ];
    if (cards.isEmpty) {
      return BlocSelector<
        HomeActivationCubit,
        HomeActivationState,
        OrientationDecision
      >(
        selector: (s) => s.decideFor(state.filter),
        builder: (context, decision) {
          return BlocSelector<
            InboxOperationalCubit,
            InboxOperationalState,
            (int, bool)
          >(
            selector: (s) => (s.needsMeCount, s.loadComplete),
            builder: (context, inboxMeta) {
              final (inboxNeedsMeCount, inboxLoadComplete) = inboxMeta;
              return RefreshIndicator.adaptive(
                onRefresh: cubit.fetch,
                child: CustomScrollView(
                  controller: scrollController,
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    ...chrome,
                    if (archiveLoading)
                      const SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(
                          child: TenturaCircularProgress(adaptive: true),
                        ),
                      )
                    else
                      switch (decision) {
                        OrientationDecision.show => SliverToBoxAdapter(
                          child: OrientationInviterBuilder(
                            builder: (context, inviter) => HomeOrientationPanel(
                              inviter: inviter,
                              onOpenInviter: inviter == null
                                  ? null
                                  : () => context
                                        .read<ScreenCubit>()
                                        .showBeaconsOf(inviter.id),
                              inboxNeedsMeCount: inboxNeedsMeCount,
                              onCreateBeacon: () => context
                                  .read<ScreenCubit>()
                                  .showBeaconCreate(),
                              onOpenInbox: () =>
                                  AutoTabsRouter.of(context).setActiveIndex(
                                    HomeTabSpec.forTab(HomeTab.inbox).index,
                                  ),
                              onOpenConstellation: () =>
                                  AutoTabsRouter.of(context).setActiveIndex(
                                    HomeTabSpec.forTab(
                                      HomeTab.constellation,
                                    ).index,
                                  ),
                              onOpenTab: (tab) => AutoTabsRouter.of(
                                context,
                              ).setActiveIndex(HomeTabSpec.forTab(tab).index),
                              onDismiss: () =>
                                  context.read<HomeActivationCubit>().dismiss(),
                            ),
                          ),
                        ),
                        OrientationDecision.ordinaryEmpty => SliverToBoxAdapter(
                          child: MyWorkEmptyBody(
                            filter: state.filter,
                            inboxNeedsMeCount: inboxNeedsMeCount,
                            inboxLoadComplete: inboxLoadComplete,
                            onCreateBeacon: () =>
                                context.read<ScreenCubit>().showBeaconCreate(),
                            onOpenInbox: () =>
                                AutoTabsRouter.of(context).setActiveIndex(
                                  HomeTabSpec.forTab(HomeTab.inbox).index,
                                ),
                            onOpenConstellation: () =>
                                AutoTabsRouter.of(context).setActiveIndex(
                                  HomeTabSpec.forTab(
                                    HomeTab.constellation,
                                  ).index,
                                ),
                            onBrowsePosts: () =>
                                AutoTabsRouter.of(context).setActiveIndex(
                                  HomeTabSpec.forTab(
                                    HomeTab.conversations,
                                  ).index,
                                ),
                          ),
                        ),
                        OrientationDecision.undecided =>
                          const SliverFillRemaining(
                            hasScrollBody: false,
                            child: Center(
                              child: TenturaCircularProgress(adaptive: true),
                            ),
                          ),
                      },
                    if (!archiveLoading &&
                        state.filter == MyWorkFilter.active &&
                        decision != OrientationDecision.undecided)
                      const SliverToBoxAdapter(child: ShellBannerSlot()),
                  ],
                ),
              );
            },
          );
        },
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) => RefreshIndicator.adaptive(
        onRefresh: cubit.fetch,
        child: CustomScrollView(
          controller: scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            ...chrome,
            ..._myWorkRedesignSlivers(
              l10n: l10n,
              tt: tt,
              state: state,
              cards: cards,
              sections: sections,
              cardKey: cardKey,
              allowTwoColumns:
                  constraints.maxWidth >=
                      2 * TenturaSpacing.requestsGridCardMinWidth +
                          tt.cardGap &&
                  MediaQuery.textScalerOf(context).scale(16) / 16 <= 1.3,
            ),
          ],
        ),
      ),
    );
  }
}

List<Widget> _myWorkRedesignSlivers({
  required L10n l10n,
  required TenturaTokens tt,
  required MyWorkState state,
  required List<MyWorkCardViewModel> cards,
  required List<MyWorkDeskSectionGroup> sections,
  required GlobalKey Function(String beaconId) cardKey,
  required bool allowTwoColumns,
}) {
  final slivers = <Widget>[
    if (state.filter != MyWorkFilter.archived)
      SliverToBoxAdapter(child: SizedBox(height: tt.rowGap)),
    // D18 — "My Desk can be attention-clear while authored / active-help
    // Requests remain." One quiet line, above work that is still listed: it
    // says nothing is *waiting on a response*, and deliberately nothing about
    // the list below being empty or finished.
    if (myDeskIsCaughtUp(
      filter: state.filter,
      cards: cards,
      attentionByBeacon: state.attentionByBeacon,
      attentionLoaded: state.attentionLoaded,
      hasError: state.hasError,
    ))
      SliverToBoxAdapter(
        child: CaughtUpPanel(title: l10n.myWorkCaughtUp, compact: true),
      ),
  ];
  for (final group in sections) {
    if (group.section != MyWorkDeskSection.unlabeled) {
      final headerLabel = switch (group.section) {
        MyWorkDeskSection.needsYou => l10n.myWorkSectionNeedsYou,
        MyWorkDeskSection.inProgress => l10n.myWorkSectionInProgress,
        MyWorkDeskSection.finished => l10n.myWorkSectionFinished,
        MyWorkDeskSection.unlabeled => '',
      };
      final helper = group.section == MyWorkDeskSection.finished
          ? l10n.myWorkFinishedHint
          : null;
      slivers.add(
        SliverToBoxAdapter(
          child: TenturaSectionHeader(
            label: headerLabel,
            count: group.cards.length,
            attentionCount: group.section == MyWorkDeskSection.needsYou,
            helperText: helper,
          ),
        ),
      );
    }
    final twoColumns =
        allowTwoColumns &&
        group.nestingDepth.isEmpty &&
        (group.section == MyWorkDeskSection.inProgress ||
            state.filter == MyWorkFilter.drafts);
    Widget tile(BuildContext context, int index) {
      final vm = group.cards[index];
      return KeyedSubtree(
        key: cardKey(vm.beaconId),
        child: _myWorkCardTile(context: context, vm: vm),
      );
    }

    slivers.add(
      SliverList.separated(
        itemCount: twoColumns
            ? (group.cards.length + 1) ~/ 2
            : group.cards.length,
        separatorBuilder: (_, _) => SizedBox(height: tt.rowGap),
        itemBuilder: (context, index) {
          if (twoColumns) {
            final first = index * 2;
            final second = first + 1;
            // Keep rows lazy, but let each take the height its cards need.
            // A fixed grid extent would clip wrapping text or action rows.
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: tt.cardGap,
              children: [
                Expanded(child: tile(context, first)),
                Expanded(
                  child: second < group.cards.length
                      ? tile(context, second)
                      : const SizedBox.shrink(),
                ),
              ],
            );
          }
          final card = tile(context, index);
          // Child Requests stay indented under their parent; past two levels
          // the "Part of" line carries the rest.
          final depth = group.depthOf(group.cards[index].beaconId);
          if (depth == 0) return card;
          return Padding(
            padding: EdgeInsetsDirectional.only(
              start: tt.screenHPadding * (depth > 2 ? 2 : depth),
            ),
            child: card,
          );
        },
      ),
    );
  }
  slivers.add(
    SliverPadding(
      padding: EdgeInsets.only(bottom: tt.rowGap),
      sliver: const SliverToBoxAdapter(child: SizedBox.shrink()),
    ),
  );
  return slivers;
}

Widget _myWorkCardTile({
  required BuildContext context,
  required MyWorkCardViewModel vm,
}) {
  return BlocSelector<HomeAttentionCubit, HomeAttentionState, bool>(
    selector: (state) => state.isMyWorkBeaconMarked(vm.beaconId),
    builder: (_, attentionMarked) => MyWorkCardRouter(
      key: ValueKey('${vm.kind.name}-${vm.beaconId}'),
      vm: vm,
      attentionMarked: attentionMarked,
    ),
  );
}
