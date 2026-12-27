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

  /// Title, filters and sorting beside the cards on a wide window.
  static const filterPaneKey = Key('my-work-filter-pane');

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
    final firstLoadDone = context.select<MyWorkCubit, bool>(
      (cubit) => cubit.state.firstLoadDone,
    );
    // Work is about Requests: «+» starts one. Posts start from Posts' «+».
    final createButton = IconButton(
      tooltip: l10n.newBeacon,
      onPressed: () => context.read<ScreenCubit>().showBeaconCreate(),
      icon: const Icon(Icons.add),
    );
    final profileCubit = GetIt.I.isRegistered<ProfileCubit>()
        ? GetIt.I<ProfileCubit>()
        : null;

    Widget buildScaffold({
      required bool isPaused,
      required bool hasFilterPane,
    }) => Scaffold(
      backgroundColor: scheme.surface,
      appBar: TenturaTopBar.of(
        context,
        tone: TenturaTopBarTone.primary,
        alignment: useExpandedPane
            ? TenturaTopBarAlignment.fullWidth
            : TenturaTopBarAlignment.content,
        title: TenturaPageTitle.toolbarTitle(
          context,
          // A phone keeps the title in the bar: the first decision starts
          // right under the filters.
          // The filter pane keeps the title in view on a wide window.
          useCompactTopBar ||
                  (_titleScrolledOff && !hasFilterPane) ||
                  !firstLoadDone
              ? l10n.myWork
              : null,
        ),
        actions: [
          // First: it comes and goes, and the others keep their places.
          if (useCompactTopBar) const _SetupButton(),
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
            hasFilterPane: hasFilterPane,
          ),
        ),
      ),
    );
    Widget buildBar({required bool isPaused}) => LayoutBuilder(
      builder: (context, constraints) => buildScaffold(
        isPaused: isPaused,
        hasFilterPane:
            useExpandedPane &&
            constraints.maxWidth - tt.screenHPadding * 2 >=
                _filterPaneMinWidth(context) +
                    tt.sectionGap +
                    TenturaSpacing.requestsColumnMaxWidth,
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

/// The open setup choices (notifications, e-mail), counted; nothing when both
/// are answered.
class _SetupButton extends StatelessWidget {
  const _SetupButton();

  @override
  Widget build(BuildContext context) {
    final fcm = GetIt.I.maybeGet<FcmCubit>();
    final email = GetIt.I.maybeGet<EmailDiscoverabilityCubit>();

    Widget button(BuildContext context, int count) => count == 0
        ? const SizedBox.shrink()
        : TenturaSetupChip(
            count: count,
            onTap: () => unawaited(_showSetup(context, fcm)),
          );

    Widget withEmail(BuildContext context, bool notificationUnanswered) {
      final count = notificationUnanswered ? 1 : 0;
      return email == null
          ? button(context, count)
          : BlocSelector<
              EmailDiscoverabilityCubit,
              EmailDiscoverabilityState?,
              bool
            >(
              bloc: email,
              selector: (state) => state?.explainerDismissed == false,
              builder: (context, emailUnanswered) =>
                  button(context, count + (emailUnanswered ? 1 : 0)),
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
    final l10n = L10n.of(context)!;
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
typedef _Choice = ({
  String label,
  String? hint,
  bool checked,
  VoidCallback apply,
});
typedef _ChoiceGroup = ({String label, List<_Choice> choices});

List<_ChoiceGroup> _filterSortChoices(
  L10n l10n,
  MyWorkCubit cubit,
  MyWorkState state,
) {
  final scope = _extraScope(state.filter);
  final sortChoices = <_Choice>[
    for (final sort in MyWorkSort.values)
      (
        label: _labelForSort(l10n, sort),
        hint: null,
        checked: state.sort == sort,
        apply: () => cubit.setSort(sort),
      ),
  ];
  final showChoices = <_Choice>[
    (
      label: l10n.myWorkScopeNone,
      hint: l10n.myWorkScopeNoneHint,
      checked: scope == null,
      apply: () {
        if (scope != null) cubit.setFilter(MyWorkFilter.active);
      },
    ),
    for (final filter in [MyWorkFilter.authored, MyWorkFilter.all])
      (
        label: _labelForFilter(l10n, filter),
        hint: filter == MyWorkFilter.all ? l10n.myWorkFilterAllHint : null,
        checked: scope == filter,
        apply: () => cubit.setFilter(filter),
      ),
  ];
  return [
    (label: l10n.myWorkSortSectionLabel, choices: sortChoices),
    (label: l10n.myWorkShowSectionLabel, choices: showChoices),
  ];
}

/// The filter pane needs more room for enlarged text; without that room the
/// filters stay above the cards.
double _filterPaneMinWidth(BuildContext context) => math.max(
  TenturaSpacing.requestsFilterPaneMinWidth,
  MediaQuery.textScalerOf(
    context,
  ).scale(TenturaSpacing.requestsFilterPaneMinWidth),
);

/// The choices as radio lists: in the phone sheet and in the filter pane.
class _ChoiceLists extends StatelessWidget {
  const _ChoiceLists({
    required this.groups,
    required this.onChosen,
    this.inset = 0,
  });

  final List<_ChoiceGroup> groups;
  final ValueChanged<VoidCallback?> onChosen;

  /// Start of the group labels and of the radios.
  final double inset;

  @override
  Widget build(BuildContext context) {
    final padding = EdgeInsets.symmetric(horizontal: inset);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, group) in groups.indexed) ...[
          if (i > 0) SizedBox(height: context.tt.rowGap),
          Padding(
            padding: padding,
            child: Text(
              group.label,
              style: TenturaText.labelLarge(context.tt.text),
            ),
          ),
          RadioGroup<_Choice>(
            groupValue: group.choices.singleWhere((choice) => choice.checked),
            onChanged: (choice) => onChosen(choice?.apply),
            child: Column(
              children: [
                for (final choice in group.choices)
                  RadioListTile<_Choice>(
                    value: choice,
                    // The pane is narrow: its labels get all the width there
                    // is, so that no word breaks.
                    contentPadding: inset == 0
                        ? null
                        : EdgeInsetsDirectional.only(start: inset),
                    horizontalTitleGap: inset == 0
                        ? null
                        : context.tt.iconTextGap,
                    title: Text(choice.label),
                    subtitle: choice.hint == null ? null : Text(choice.hint!),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

Future<void> _showMyWorkFilterSort(BuildContext context) async {
  final l10n = L10n.of(context)!;
  final cubit = context.read<MyWorkCubit>();
  final state = cubit.state;
  final groups = _filterSortChoices(l10n, cubit, state);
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
        child: _ChoiceLists(
          groups: groups,
          onChosen: (apply) => Navigator.pop(context, apply),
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
                    Flexible(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(choice.label),
                          if (choice.hint case final hint?)
                            Text(
                              hint,
                              style: TenturaText.bodySmall(
                                context.tt.textMuted,
                              ),
                            ),
                        ],
                      ),
                    ),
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
    required this.hasFilterPane,
  });

  final ScrollController listScrollController;
  final GlobalKey Function(String beaconId) cardKey;
  final GlobalKey pageTitleKey;
  final TenturaFilterChipRow<MyWorkFilter> filterChips;
  final bool hasFilterPane;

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
            hasFilterPane: hasFilterPane,
          );
          return TenturaFirstLoadGate(
            ready: state.firstLoadDone,
            progress: myWorkFirstLoadProgress(state, l10n),
            error: state.loadError,
            onRetry: cubit.fetch,
            onSignInAgain: () => unawaited(
              GetIt.I<RootRouter>().push(RecoverRoute()),
            ),
            // Beside the filter pane the list places its own cards column.
            child: hasFilterPane && !state.hasError
                ? listBody
                : TenturaContentColumn(
                    maxWidth: TenturaSpacing.requestsColumnMaxWidth,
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
    required this.hasFilterPane,
  });

  final MyWorkState state;
  final MyWorkCubit cubit;
  final L10n l10n;
  final TenturaTokens tt;
  final ScrollController scrollController;
  final GlobalKey Function(String beaconId) cardKey;
  final GlobalKey pageTitleKey;
  final TenturaFilterChipRow<MyWorkFilter> filterChips;
  final bool hasFilterPane;

  /// Drafts and Archived have no summary of their own; they keep the space
  /// of the Active one (#1588).
  String? get _activeSummary => _deskSummary(
    l10n,
    deriveMyWorkSections(
      cards: state.copyWith(filter: MyWorkFilter.active).visibleCards,
      attentionByBeacon: state.attentionByBeacon,
      filter: MyWorkFilter.active,
    ),
  );

  List<TenturaFilterChipItem<MyWorkFilter>> get _filterItems => [
    for (final filter in kMyWorkPrimaryFilters)
      (
        value: filter,
        label: _labelForFilter(l10n, filter),
        count: filter == MyWorkFilter.drafts ? state.draftCount : 0,
      ),
  ];

  /// A phone keeps the title in the bar and the summary on one line under it,
  /// the same one for every filter, so that the filters never move.
  Widget _buildCompactSummary(String summary) => SliverToBoxAdapter(
    child: Text(
      summary,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TenturaText.bodySmall(tt.textMuted),
    ),
  );

  /// The page title above the filters where the bar has no room for it to
  /// stay: on a phone the bar itself carries the title and the setup action.
  Widget _buildTitle(BuildContext context, String? summary) {
    return TenturaPageTitle.sliver(
      key: pageTitleKey,
      title: l10n.myWork,
      subtitle: summary,
      reservedSubtitle: _activeSummary,
      trailing: Wrap(
        alignment: WrapAlignment.end,
        spacing: tt.iconTextGap,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Builder(
            builder: (anchor) => TextButton.icon(
              onPressed: () => unawaited(_showMyWorkFilterSort(anchor)),
              icon: const Icon(Icons.arrow_drop_down),
              iconAlignment: IconAlignment.end,
              label: Text(_labelForSort(l10n, state.sort)),
            ),
          ),
          const _SetupButton(),
        ],
      ),
    );
  }

  /// The header of narrower windows as a column of its own: the same title,
  /// summary, setup action, filters and sorting, with nothing behind a menu.
  Widget _buildFilterPane(BuildContext context) {
    final inset = tt.screenHPadding;
    final scope = _extraScope(state.filter);
    return SingleChildScrollView(
      key: MyWorkScreen.filterPaneKey,
      primary: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: inset),
            child: TenturaPageTitle(
              title: l10n.myWork,
              // The whole desk's summary whatever the filter: the filters
              // under it must not move when one is chosen.
              subtitle: _activeSummary,
              narrow: true,
              subtitleTrailing: const _SetupButton(),
            ),
          ),
          for (final item in _filterItems)
            TenturaListRow(
              title: Text(item.label),
              trailing: item.count == 0
                  ? null
                  : TenturaCountBadge.neutral(count: item.count),
              selected: scope == null && state.filter == item.value,
              onTap: () => cubit.setFilter(item.value),
            ),
          SizedBox(height: tt.sectionGap),
          _ChoiceLists(
            groups: _filterSortChoices(l10n, cubit, state),
            onChosen: (apply) => apply?.call(),
            inset: inset,
          ),
          SizedBox(height: tt.rowGap),
        ],
      ),
    );
  }

  /// The cards in the middle of the window, or as near to it as the filter
  /// pane on their left lets them.
  Widget _beside(Widget pane, Widget cards) => LayoutBuilder(
    builder: (context, constraints) {
      const cardsWidth = TenturaSpacing.requestsColumnMaxWidth;
      final gutter = (constraints.maxWidth - cardsWidth) / 2;
      final minWidth = _filterPaneMinWidth(context);
      final paneWidth = clampDouble(
        gutter - tt.sectionGap,
        minWidth,
        math.max(minWidth, TenturaSpacing.requestsFilterPaneWidth),
      );
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(width: math.max(0, gutter - tt.sectionGap - paneWidth)),
          SizedBox(width: paneWidth, child: pane),
          SizedBox(width: tt.sectionGap),
          SizedBox(width: cardsWidth, child: cards),
        ],
      );
    },
  );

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
    final summary = _deskSummary(l10n, sections);
    Widget withFilterPane(Widget cards) =>
        hasFilterPane ? _beside(_buildFilterPane(context), cards) : cards;
    final chrome = [
      if (!hasFilterPane && context.windowClass != WindowClass.compact)
        _buildTitle(context, summary),
      if (!hasFilterPane && context.windowClass == WindowClass.compact)
        if (_activeSummary case final summary?) _buildCompactSummary(summary),
      if (!hasFilterPane)
        SliverToBoxAdapter(
          child: filterChips.build(
            context,
            items: _filterItems,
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
      return withFilterPane(
        BlocSelector<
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
                              builder: (context, inviter) =>
                                  HomeOrientationPanel(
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
                                        AutoTabsRouter.of(
                                          context,
                                        ).setActiveIndex(
                                          HomeTabSpec.forTab(
                                            HomeTab.inbox,
                                          ).index,
                                        ),
                                    onOpenConstellation: () =>
                                        AutoTabsRouter.of(
                                          context,
                                        ).setActiveIndex(
                                          HomeTabSpec.forTab(
                                            HomeTab.constellation,
                                          ).index,
                                        ),
                                    onOpenTab: (tab) =>
                                        AutoTabsRouter.of(
                                          context,
                                        ).setActiveIndex(
                                          HomeTabSpec.forTab(tab).index,
                                        ),
                                    onDismiss: () => context
                                        .read<HomeActivationCubit>()
                                        .dismiss(),
                                  ),
                            ),
                          ),
                          OrientationDecision.ordinaryEmpty =>
                            SliverToBoxAdapter(
                              child: MyWorkEmptyBody(
                                filter: state.filter,
                                inboxNeedsMeCount: inboxNeedsMeCount,
                                inboxLoadComplete: inboxLoadComplete,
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
        ),
      );
    }
    return withFilterPane(
      RefreshIndicator.adaptive(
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
              hasFilterPane: hasFilterPane,
              tightTop: context.windowClass == WindowClass.compact,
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
  required bool hasFilterPane,
  required bool tightTop,
}) {
  final slivers = <Widget>[
    // Beside the filter pane the first heading starts level with the title.
    if (state.filter != MyWorkFilter.archived && !hasFilterPane)
      SliverToBoxAdapter(child: SizedBox(height: tt.rowGap)),
    // D18 — "My Desk can be attention-clear while authored / active-help
    // Requests remain." One quiet line, above work that is still listed: it
    // says nothing is *waiting on a response*, and deliberately nothing about
    // the list below being empty or finished.
    SliverToBoxAdapter(
      child: TenturaAnimatedHeight(
        child:
            myDeskIsCaughtUp(
              filter: state.filter,
              cards: cards,
              attentionByBeacon: state.attentionByBeacon,
              attentionLoaded: state.attentionLoaded,
              hasError: state.hasError,
            )
            ? Padding(
                // The heading below gives no space of its own on a phone.
                padding: EdgeInsets.only(bottom: tightTop ? tt.rowGap : 0),
                child: CaughtUpPanel(title: l10n.myWorkCaughtUp, compact: true),
              )
            : const SizedBox.shrink(),
      ),
    ),
  ];
  for (final (index, group) in sections.indexed) {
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
            flushTop: index == 0 && tightTop,
          ),
        ),
      );
    }
    slivers.add(
      SliverList.separated(
        itemCount: group.cards.length,
        separatorBuilder: (_, _) => SizedBox(height: tt.cardGap),
        itemBuilder: (context, index) {
          final vm = group.cards[index];
          final card = KeyedSubtree(
            key: cardKey(vm.beaconId),
            // A notice or an offer may come or go while the list is read.
            child: TenturaAnimatedHeight(
              child: _myWorkCardTile(context: context, vm: vm),
            ),
          );
          // Child Requests stay indented under their parent; past two levels
          // the "Part of" line carries the rest.
          final depth = group.depthOf(vm.beaconId);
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
