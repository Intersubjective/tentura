import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:tentura/features/home/ui/widget/own_paused_chip.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/dialog/share_code_dialog.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/share_link.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/statement/domain/use_case/statement_session_case.dart';
import 'package:tentura/features/connect/ui/widget/connect_bottom_sheet.dart';
import 'package:tentura/app/di/phantom_actions.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/phantoms/domain/entity/phantom.dart';
import 'package:tentura/features/phantoms/ui/widget/add_person_entry.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_sheet.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_field_builder.dart';
import 'package:tentura/features/phantoms/ui/widget/private_person_avatar.dart';
import 'package:tentura/domain/entity/invitation_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/domain/constellation_people.dart';
import 'package:tentura/features/constellation/ui/util/field_arranging_browser_back.dart';
import 'package:tentura/features/friends/domain/people_list_order.dart';
import 'package:tentura/features/friends/domain/use_case/friends_case.dart';
import 'package:tentura/features/invitation/ui/bloc/invitation_cubit.dart';
import 'package:tentura/features/invitation/ui/dialog/invitation_addressee_dialog.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';
import 'package:tentura/ui/widget/first_load_gate.dart';
import 'package:tentura/ui/widget/shell_banner_slot.dart';
import 'package:tentura/ui/widget/show_anchored_popup_menu.dart';

import '../bloc/friends_cubit.dart';
import '../invite_pending_subtitle.dart';
import '../invite_pending_title.dart';
import '../widget/accepted_invite_list_tile.dart';
import '../widget/friends_app_bar_actions.dart';
import '../widget/invite_copy_link_button.dart';
import '../widget/people_list_pane.dart';
import '../widget/people_ordered_list.dart';
import '../widget/people_without_accounts.dart';

/// Semantic hook for blocked-people navigation from People.
void navigateToBlockedPeopleFromFriends(BuildContext context) {
  context.read<ScreenCubit>().showBlockedUsers();
}

@RoutePage()
class FriendsScreen extends StatelessWidget {
  const FriendsScreen({
    @QueryParam(kQueryHomeTab) this.initialTab,
    super.key,
  });

  final String? initialTab;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => PeopleListPane.singleColumn(
      key: ValueKey(initialTab),
      initialTab: initialTab,
      hasFilterPane: TenturaFilterPaneLayout.fits(
        context,
        constraints.maxWidth,
      ),
    ),
  );
}

/// What People can show: the trusted, or one kind of invitations.
enum PeopleFilter { trusted, pendingInvites, acceptedInvites }

class PeopleListPaneState extends State<PeopleListPane>
    with SingleTickerProviderStateMixin {
  static const filterPaneKey = Key('people-filter-pane');
  static final _listStorage = Expando<PageStorageBucket>();
  late final TabController _tabController;
  late final InvitationCubit _invitationCubit;
  final _pageTitleKey = GlobalKey();
  var _titleScrolledOff = false;
  late int _titleTab;

  late final StreamSubscription<String> _authChanges;

  /// 0 = Pending, 1 = Accepted.
  int _invitesSegment = 0;
  final _invitesFilters = TenturaFilterChipRow<int>();

  var _peopleSearchOpen = false;
  var _peopleSearchQuery = '';
  final _peopleSearchController = TextEditingController();
  final _peopleSearchFocusNode = FocusNode();
  final _peopleWithoutAccountsKey = GlobalKey();
  late bool _revealPeopleWithoutAccounts =
      widget.initialTab == kHomeTabPeopleWithoutAccounts;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 2,
      initialIndex: widget.initialTab == kHomeTabInvitations ? 1 : 0,
      vsync: this,
    );
    _titleTab = _tabController.index;
    _invitationCubit = InvitationCubit(
      serverChanges: GetIt.I<FriendsCase>().invitationServerChanges,
    );
    if (PhantomFieldAccess.enabled != null) {
      unawaited(_loadPeopleTags());
    }
    _authChanges = GetIt.I<AuthCase>().currentAccountChanges().listen((id) {
      if (id.isEmpty) {
        return;
      }
      unawaited(_invitationCubit.fetch());
    });
    _tabController.addListener(_syncPeopleSearchBrowserBack);
  }

  /// The search field is always there, not opened from the bar.
  bool get _inlineSearch => widget.split || widget.hasFilterPane;

  bool get _searchActive =>
      _inlineSearch ? _peopleSearchQuery.isNotEmpty : _peopleSearchOpen;

  PeopleFilter get _filter => switch ((_tabController.index, _invitesSegment)) {
    (0, _) => PeopleFilter.trusted,
    (_, 0) => PeopleFilter.pendingInvites,
    _ => PeopleFilter.acceptedInvites,
  };

  void _setFilter(PeopleFilter filter) {
    setState(() {
      if (filter != PeopleFilter.trusted) {
        _invitesSegment = filter == PeopleFilter.pendingInvites ? 0 : 1;
      }
    });
    // At once, as any other filter: there is no tab strip to slide along.
    _tabController.animateTo(
      filter == PeopleFilter.trusted ? 0 : 1,
      duration: Duration.zero,
    );
  }

  void _syncPeopleSearchBrowserBack() {
    if (_titleTab != _tabController.index) {
      setState(() => _titleTab = _tabController.index);
    }
    final blocking = _searchActive && _tabController.index == 0 && mounted;
    syncFieldArrangingBrowserBackSentinel(
      arranging: blocking,
      onPopWhileArranging: _closePeopleSearch,
    );
  }

  void _onPeopleSearchTextChanged(String query) {
    final trimmed = query.trim();
    if (_peopleSearchQuery != trimmed) {
      final wasActive = _searchActive;
      setState(() => _peopleSearchQuery = trimmed);
      if (wasActive != _searchActive) _syncPeopleSearchBrowserBack();
    }
  }

  @override
  void dispose() {
    _tabController.removeListener(_syncPeopleSearchBrowserBack);
    syncFieldArrangingBrowserBackSentinel(
      arranging: false,
      onPopWhileArranging: () {},
    );
    unawaited(_authChanges.cancel());
    _tabController.dispose();
    _peopleSearchFocusNode.dispose();
    _peopleSearchController.dispose();
    unawaited(_invitationCubit.close());
    super.dispose();
  }

  void _schedulePeopleWithoutAccountsReveal() {
    if (!_revealPeopleWithoutAccounts) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_revealPeopleWithoutAccounts) return;
      final section = _peopleWithoutAccountsKey.currentContext;
      if (section == null) return;
      final target = section.findRenderObject();
      final scroll = Scrollable.maybeOf(section, axis: Axis.vertical);
      if (target is! RenderBox || !target.hasSize || scroll == null) return;
      _revealPeopleWithoutAccounts = false;
      scroll.position.ensureVisible(target);
    });
  }

  Future<void> _loadPeopleTags() async {
    try {
      await GetIt.I<PeopleTagsCase>().ensureLoaded();
    } on Exception catch (error, stackTrace) {
      if (!mounted) return;
      final friendsCubit = GetIt.I<FriendsCubit>();
      if (!friendsCubit.state.firstLoadDone) {
        // The list is not there either: its panel says so and has the retry,
        // which a bar would cover. The tags load again once the list does.
        final listLoaded = await friendsCubit.stream.any(
          (state) => state.firstLoadDone,
        );
        if (listLoaded && mounted) await _loadPeopleTags();
        return;
      }
      showSnackBar(
        context,
        text: L10n.of(context)!.errorGenericAction,
        isError: true,
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  void _togglePeopleSearch() {
    if (_peopleSearchOpen) {
      _closePeopleSearch();
      return;
    }
    setState(() => _peopleSearchOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _peopleSearchOpen && _tabController.index == 0) {
        _peopleSearchFocusNode.requestFocus();
      }
    });
    _syncPeopleSearchBrowserBack();
  }

  void _closePeopleSearch() {
    if (!_searchActive) return;
    setState(() {
      _peopleSearchOpen = false;
      _peopleSearchQuery = '';
    });
    _peopleSearchController.clear();
    _syncPeopleSearchBrowserBack();
  }

  void _clearPeopleSearch() {
    _peopleSearchController.clear();
    _peopleSearchFocusNode.requestFocus();
  }

  Future<void> _addPerson(BuildContext context, FriendsCubit friendsCubit) =>
      showNonMapAddPerson(
        context,
        accountId: context.read<ProfileCubit>().state.profile.id,
        friendNames: () => friendsCubit.state.friends.values.map(
          (friend) => friend.shownName,
        ),
      );

  /// Room for the page title, the tabs and the empty state's heading and
  /// action.
  static const _titleAndEmptyStateHeight = 300.0;

  Widget _watchPageTitle(Widget child) => TenturaPageTitle.watchScroll(
    context,
    titleKey: _pageTitleKey,
    onScrolledOff: (scrolled) {
      if (scrolled != _titleScrolledOff) {
        setState(() => _titleScrolledOff = scrolled);
      }
    },
    child: child,
  );

  @override
  Widget build(BuildContext context) {
    final friendsCubit = GetIt.I<FriendsCubit>();
    final scheme = Theme.of(context).colorScheme;
    final l10n = L10n.of(context)!;
    final split = widget.split;
    final hasFilterPane = widget.hasFilterPane;
    final tabBar = BlocSelector<FriendsCubit, FriendsState, bool>(
      bloc: friendsCubit,
      selector: (state) => state.firstLoadDone,
      builder: (context, ready) =>
          BlocSelector<InvitationCubit, InvitationState, int>(
            bloc: _invitationCubit,
            selector: (s) => s.pendingCount,
            builder: (context, inviteCount) {
              final compact =
                  split || context.windowClass == WindowClass.compact;
              final style = TenturaText.labelLarge(scheme.onSurface);
              final labelSize = style.fontSize ?? 0;
              // Both destinations and the badge must fit a phone at large text
              // sizes. Reserve room for two lines rather than shrinking the text.
              final height = compact
                  ? (2 *
                            MediaQuery.textScalerOf(context).scale(labelSize) *
                            (style.height ?? 1))
                        .clamp(kTextTabBarHeight, double.infinity)
                  : null;
              Tab tab(String label) => compact
                  ? Tab(
                      height: height,
                      child: Text(label, textAlign: TextAlign.center),
                    )
                  : Tab(text: label);
              return TenturaPrimaryTabBar(
                controller: _tabController,
                counts: ready ? [null, inviteCount] : null,
                isScrollable: !compact,
                labelPadding: compact
                    ? EdgeInsetsDirectional.symmetric(
                        horizontal: context.tt.tightGap,
                      )
                    : null,
                tabs: [tab(l10n.friendsTitle), tab(l10n.invitationScreenTitle)],
              );
            },
          ),
    );

    final peopleSearchOnPeopleTab = _searchActive && _tabController.index == 0;

    final replaceTitle =
        !_inlineSearch &&
        peopleSearchOnPeopleTab &&
        context.windowClass == WindowClass.compact;
    // Beside the list the field stays when a filter has no search, so that the
    // filters under it do not move.
    final onPeopleTab = _tabController.index == 0;
    final searchField =
        hasFilterPane || (split || peopleSearchOnPeopleTab) && onPeopleTab
        ? Padding(
            key: const ValueKey('friends.people_search.header'),
            padding: EdgeInsetsDirectional.only(
              top: context.tt.rowGap,
              bottom: context.tt.tightGap,
            ),
            child: TenturaSearchField(
              fieldKey: const Key('friends.people_search.field'),
              controller: _peopleSearchController,
              focusNode: _peopleSearchFocusNode,
              hintText: l10n.friendsPeopleSearch,
              enabled: onPeopleTab,
              leading: _inlineSearch
                  ? null
                  : BackButton(onPressed: _closePeopleSearch),
              onChanged: _onPeopleSearchTextChanged,
            ),
          )
        : null;

    final actions = FriendsAppBarActions(
      searchOpen: _peopleSearchOpen,
      onSearch: _inlineSearch ? null : _togglePeopleSearch,
      onCreateInvitation: () => unawaited(_addPerson(context, friendsCubit)),
      onScanInvitationQr: () => unawaited(ConnectBottomSheet.show(context)),
      onBlockedPeople: () => navigateToBlockedPeopleFromFriends(context),
    );
    String? summary(FriendsState state) => state.firstLoadDone
        ? l10n.peopleRootSubtitle(
            state.friends.length,
            buildPeopleListSections(
              friends: state.friends,
              listMeta: state.listMeta,
              optimisticNew: state.optimisticListMeta,
            ).newPeople.length,
          )
        : null;
    final title = BlocBuilder<FriendsCubit, FriendsState>(
      bloc: friendsCubit,
      builder: (context, state) => TenturaPageTitle(
        key: _pageTitleKey,
        title: l10n.network,
        subtitle: summary(state),
      ),
    );
    final filterPane = !hasFilterPane
        ? null
        : BlocBuilder<FriendsCubit, FriendsState>(
            bloc: friendsCubit,
            builder: (context, state) =>
                BlocSelector<InvitationCubit, InvitationState, int>(
                  bloc: _invitationCubit,
                  selector: (invitations) => invitations.pendingCount,
                  builder: (context, pendingInvites) =>
                      TenturaFilterPane<PeopleFilter>(
                        key: filterPaneKey,
                        title: l10n.network,
                        subtitle: summary(state),
                        reservedSubtitle: l10n.peopleRootSubtitle(0, 0),
                        header: searchField,
                        groups: [
                          (
                            label: null,
                            items: [
                              (
                                value: PeopleFilter.trusted,
                                label: l10n.friendsTitle,
                                count: 0,
                              ),
                            ],
                          ),
                          (
                            label: l10n.invitationScreenTitle,
                            items: [
                              (
                                value: PeopleFilter.pendingInvites,
                                label: l10n.friendsInvitesSegmentPending,
                                count: state.firstLoadDone ? pendingInvites : 0,
                              ),
                              (
                                value: PeopleFilter.acceptedInvites,
                                label: l10n.friendsInvitesSegmentAccepted,
                                count: 0,
                              ),
                            ],
                          ),
                        ],
                        selected: _filter,
                        onSelected: _setFilter,
                        itemKey: (filter) => switch (filter) {
                          PeopleFilter.trusted => const ValueKey(
                            'people-trusted-filter',
                          ),
                          PeopleFilter.pendingInvites => const ValueKey(
                            'invites-segment-pending',
                          ),
                          PeopleFilter.acceptedInvites => const ValueKey(
                            'invites-segment-accepted',
                          ),
                        },
                      ),
                ),
          );

    Widget screen = Scaffold(
      // Only inline search uses the keyboard on this route. Modal sheets
      // handle their own insets without squeezing the chrome behind them.
      resizeToAvoidBottomInset: _inlineSearch || peopleSearchOnPeopleTab,
      backgroundColor: scheme.surface,
      appBar: split
          ? null
          : TenturaTopBar.of(
              context,
              tone: TenturaTopBarTone.primary,
              leading: ModalRoute.canPopOf(context) == true
                  ? const BackButton()
                  : null,
              alignment: hasFilterPane
                  ? TenturaTopBarAlignment.besideFilterPane
                  : TenturaTopBarAlignment.content,
              title: TenturaPageTitle.toolbarTitle(
                context,
                !replaceTitle &&
                        !hasFilterPane &&
                        _titleTab == 0 &&
                        _titleScrolledOff
                    ? l10n.network
                    : null,
              ),
              actions: [actions],
              account: OwnPausedChip.compactToolbar(context),
              progress: BlocSelector<FriendsCubit, FriendsState, FriendsState>(
                bloc: friendsCubit,
                selector: (state) => state,
                builder: (context, friendsState) =>
                    BlocSelector<InvitationCubit, InvitationState, bool>(
                      key: Key(
                        'Friends.InvitationLoader:${_invitationCubit.hashCode}',
                      ),
                      bloc: _invitationCubit,
                      selector: (state) => state.isLoading,
                      builder: (context, invitationLoading) {
                        final show =
                            friendsState.firstLoadDone &&
                            (invitationLoading || friendsState.isLoading);
                        return TenturaTopBar.loadingBar(
                          context,
                          show,
                          tone: TenturaTopBarTone.primary,
                        );
                      },
                    ),
              ),
            ),
      body: SafeArea(
        minimum: TenturaFilterPaneLayout.screenPadding(
          context,
          besidePane: hasFilterPane,
        ),
        child: TenturaFilterPaneLayout(
          pane: filterPane,
          content: PhantomFieldBuilder(
            builder: (context, field) {
              final people = field?.phantoms ?? const <Phantom>[];
              final query = _peopleSearchQuery;
              final matchingPeople = query.isEmpty
                  ? people
                  : people
                        .where(
                          (person) => constellationNameMatches(
                            person.displayName,
                            query,
                          ),
                        )
                        .toList(growable: false);
              final content = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (split)
                    Row(
                      children: [
                        Expanded(child: title),
                        actions,
                      ],
                    ),
                  // Below the tabs, which stay put when a tab has no search.
                  if (replaceTitle) ?searchField,
                  if (!hasFilterPane) ...[
                    tabBar,
                    if (!replaceTitle) ?searchField,
                  ],
                  Expanded(
                    child: TabBarView(
                      controller: _tabController,
                      physics: hasFilterPane
                          ? const NeverScrollableScrollPhysics()
                          : null,
                      children: [
                        FriendsListBody(
                          friendsCubit: friendsCubit,
                          searchQuery: query,
                          onClearSearch: _clearPeopleSearch,
                          onCreateInvitation: () =>
                              unawaited(_addPerson(context, friendsCubit)),
                          onAdditionalPeopleReady:
                              widget.initialTab == kHomeTabPeopleWithoutAccounts
                              ? _schedulePeopleWithoutAccountsReveal
                              : null,
                          additionalPeople: matchingPeople.isEmpty
                              ? null
                              : PeopleWithoutAccounts(
                                  key: _peopleWithoutAccountsKey,
                                  people: matchingPeople,
                                  onInviteChanged:
                                      _refreshPeopleWithoutAccounts,
                                  onOpenPerson: (person) => unawaited(
                                    _showPersonWithoutAccount(
                                      context,
                                      person,
                                    ),
                                  ),
                                ),
                        ),
                        _InvitesTabBody(
                          invitationCubit: _invitationCubit,
                          profileEntry: _inlineSearch
                              ? kProfileEntryPeople
                              : null,
                          l10n: l10n,
                          segment: _invitesSegment,
                          filters: hasFilterPane ? null : _invitesFilters,
                          onSegmentChanged: (i) =>
                              setState(() => _invitesSegment = i),
                          onCreateInvitation: () =>
                              unawaited(_addPerson(context, friendsCubit)),
                          peopleWithoutAccounts: {
                            for (final person in people) person.id: person,
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              );
              if (_inlineSearch) {
                // Each route has a separate default bucket. Keep the keyed
                // tab offsets with the shared list, not the profile route.
                return PageStorage(
                  bucket: _listStorage[friendsCubit] ??= PageStorageBucket(),
                  child: content,
                );
              }
              return _watchPageTitle(
                BlocSelector<FriendsCubit, FriendsState, bool>(
                  bloc: friendsCubit,
                  selector: (state) =>
                      state.firstLoadDone && state.friends.isEmpty,
                  builder: (context, noFriends) => LayoutBuilder(
                    builder: (context, pane) {
                      // Beside the network banner a phone has no room for the
                      // page title and the empty state's action both; the
                      // selected bottom tab names the screen (#1597).
                      final dropTitle =
                          noFriends &&
                          people.isEmpty &&
                          pane.maxHeight < _titleAndEmptyStateHeight;
                      return NestedScrollView(
                        headerSliverBuilder: (context, _) => [
                          if (!replaceTitle && !dropTitle)
                            SliverToBoxAdapter(child: title),
                        ],
                        body: content,
                      );
                    },
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );

    screen = PopScope(
      canPop: !peopleSearchOnPeopleTab,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && peopleSearchOnPeopleTab) _closePeopleSearch();
      },
      child: CallbackShortcuts(
        bindings: {
          if (peopleSearchOnPeopleTab)
            const SingleActivator(LogicalKeyboardKey.escape):
                _closePeopleSearch,
        },
        child: screen,
      ),
    );
    if (Router.maybeOf(context) != null) {
      screen = BackButtonListener(
        onBackButtonPressed: () async {
          if (!peopleSearchOnPeopleTab) return false;
          _closePeopleSearch();
          return true;
        },
        child: screen,
      );
    }

    return BlocProvider.value(
      value: _invitationCubit,
      child: screen,
    );
  }
}

/// The trusted-people list: My people's first tab, and the list pane beside
/// a profile on a wide window. Without [onCreateInvitation] (the pane) the
/// invite prompts are left out.
class FriendsListBody extends StatelessWidget {
  const FriendsListBody({
    required this.friendsCubit,
    this.onCreateInvitation,
    this.additionalPeople,
    this.onAdditionalPeopleReady,
    this.searchQuery = '',
    this.onClearSearch,
    super.key,
  });

  /// Below this many people the list leaves most of the screen blank, so an
  /// invite prompt follows it instead of waiting in the app bar.
  static const _inviteFooterBelow = 4;

  final FriendsCubit friendsCubit;
  final VoidCallback? onCreateInvitation;
  final Widget? additionalPeople;
  final VoidCallback? onAdditionalPeopleReady;
  final String searchQuery;
  final VoidCallback? onClearSearch;

  Widget _loadingRows(TenturaTokens tt) {
    Widget block(double width, double height) => TenturaInsetBox(
      padding: EdgeInsets.zero,
      child: SizedBox(width: width, height: height),
    );
    return ExcludeSemantics(
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: tt.sectionGap,
          children: [
            for (var group = 0; group < 2; group++)
              TenturaTechCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (var row = 0; row < 3; row++) ...[
                      if (row > 0) const Divider(height: 1),
                      TenturaListRow(
                        inset: TenturaListRowInset.card,
                        minHeight: tt.listRowHeight,
                        verticalPadding: tt.cardGap,
                        leading: block(tt.avatarSize, tt.avatarSize),
                        title: block(tt.avatarSize * 3, tt.iconTextGap),
                        subtitle: Padding(
                          padding: EdgeInsetsDirectional.only(top: tt.tightGap),
                          child: block(tt.avatarSize * 2, tt.iconTextGap),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    return BlocBuilder<FriendsCubit, FriendsState>(
      bloc: friendsCubit,
      buildWhen: (_, c) => c.isSuccess || c.isLoading || c.hasError,
      builder: (_, state) {
        final filteredFriends = _friendsMatchingQuery(
          state.friends,
          searchQuery,
        );
        final searchActive = searchQuery.isNotEmpty;
        final showInviteFooter =
            onCreateInvitation != null &&
            !searchActive &&
            state.friends.length < _inviteFooterBelow;
        final listEmpty = filteredFriends.isEmpty && additionalPeople == null;
        if (state.firstLoadDone && !searchActive && additionalPeople != null) {
          onAdditionalPeopleReady?.call();
        }
        return TenturaFirstLoadGate(
          ready: state.firstLoadDone,
          error: state.loadError,
          loading: state.firstLoadDone ? null : _loadingRows(tt),
          onRetry: () => unawaited(friendsCubit.fetch()),
          child: RefreshIndicator.adaptive(
            onRefresh: friendsCubit.fetch,
            child: listEmpty && !searchActive
                ? LayoutBuilder(
                    builder: (context, slot) => CustomScrollView(
                      key: const PageStorageKey('people-trusted'),
                      physics: const AlwaysScrollableScrollPhysics(),
                      slivers: [
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: TenturaEmptyState(
                            slotHeight: slot.maxHeight,
                            icon: Icons.people_outline,
                            title: l10n.friendsEmptyTitle,
                            body: l10n.friendsEmptyBody,
                            actionLabel: l10n.personCreateEntry,
                            onAction: onCreateInvitation,
                            footer: const ShellBannerSlot(),
                          ),
                        ),
                      ],
                    ),
                  )
                : CustomScrollView(
                    key: const PageStorageKey('people-trusted'),
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      SliverList.list(
                        children: [
                          if (searchActive && listEmpty)
                            Padding(
                              padding: EdgeInsets.symmetric(
                                vertical: tt.sectionGap,
                                horizontal: tt.screenHPadding,
                              ),
                              child: Column(
                                children: [
                                  Text(
                                    l10n.friendsPeopleSearchNoMatch,
                                    key: const Key(
                                      'friends.people_search.no_match',
                                    ),
                                    style: TenturaText.body(tt.textMuted),
                                    textAlign: TextAlign.center,
                                  ),
                                  TenturaTextAction(
                                    label: l10n.constellationSearchClear,
                                    onPressed: onClearSearch,
                                    minInteractive: true,
                                  ),
                                ],
                              ),
                            )
                          else if (filteredFriends.isNotEmpty)
                            StreamBuilder(
                              stream:
                                  GetIt.I.isRegistered<StatementSessionCase>()
                                  ? GetIt.I<StatementSessionCase>().written
                                  : null,
                              builder: (context, snapshot) => PeopleOrderedList(
                                written: snapshot.data ?? const [],
                                friends: filteredFriends,
                                friendContexts: state.friendContexts,
                                listMeta: state.listMeta,
                                optimisticListMeta: state.optimisticListMeta,
                              ),
                            ),
                          if (onAdditionalPeopleReady == null)
                            ?additionalPeople,
                        ],
                      ),
                      if (onAdditionalPeopleReady != null &&
                          additionalPeople != null)
                        // An explicit reveal needs the section laid out below the viewport.
                        SliverToBoxAdapter(child: additionalPeople),
                      if (showInviteFooter)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                              vertical: tt.sectionGap,
                            ),
                            child: Center(
                              child: FilledButton.tonalIcon(
                                key: const Key('Friends.InviteFooter'),
                                icon: const Icon(Icons.person_add_alt_1),
                                label: Text(l10n.personCreateEntry),
                                onPressed: onCreateInvitation,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        );
      },
    );
  }
}

Map<String, Profile> _friendsMatchingQuery(
  Map<String, Profile> friends,
  String query,
) {
  if (query.isEmpty) {
    return friends;
  }
  return {
    for (final entry in friends.entries)
      if (friendsTrustedPeopleSearchMatches(entry.value, query))
        entry.key: entry.value,
  };
}

Future<void> _refreshPeopleWithoutAccounts() async =>
    PhantomFieldAccess.enabled?.refresh();

Future<void> _showPersonWithoutAccount(BuildContext context, Phantom person) =>
    showPhantomContextSheet(
      context,
      id: person.id,
      displayName: person.displayName,
    );

class _InvitesTabBody extends StatelessWidget {
  const _InvitesTabBody({
    required this.invitationCubit,
    required this.profileEntry,
    required this.l10n,
    required this.segment,
    required this.filters,
    required this.onSegmentChanged,
    required this.onCreateInvitation,
    required this.peopleWithoutAccounts,
  });

  final InvitationCubit invitationCubit;
  final String? profileEntry;
  final L10n l10n;

  /// 0 = Pending, 1 = Accepted.
  final int segment;

  /// Null beside a filter pane, which lists both kinds.
  final TenturaFilterChipRow<int>? filters;
  final ValueChanged<int> onSegmentChanged;
  final VoidCallback onCreateInvitation;
  final Map<String, Phantom> peopleWithoutAccounts;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final isAccepted = segment == 1;

    return Column(
      children: [
        if (filters case final filters?)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: filters.build(
              context,
              items: [
                (value: 0, label: l10n.friendsInvitesSegmentPending, count: 0),
                (value: 1, label: l10n.friendsInvitesSegmentAccepted, count: 0),
              ],
              selected: segment,
              onSelected: onSegmentChanged,
              itemKey: (value) => value == 0
                  ? const ValueKey('invites-segment-pending')
                  : const ValueKey('invites-segment-accepted'),
              showCheckmark: true,
              compact: true,
            ),
          ),
        SizedBox(height: tt.tightGap),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text(
            l10n.invitationsSectionSubtitle,
            key: const Key('Friends.InvitesSubtitle'),
            style: TenturaText.bodySmall(
              Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        SizedBox(height: tt.tightGap),
        Expanded(
          child: RefreshIndicator.adaptive(
            onRefresh: invitationCubit.fetch,
            child: BlocBuilder<InvitationCubit, InvitationState>(
              key: Key('Friends.InvitesBody:${invitationCubit.hashCode}'),
              bloc: invitationCubit,
              buildWhen: (_, c) => c.isSuccess,
              builder: (_, state) => _InvitesSegmentList(
                invitationCubit: invitationCubit,
                profileEntry: profileEntry,
                l10n: l10n,
                isAccepted: isAccepted,
                segmentInvites: isAccepted
                    ? state.acceptedInvitations
                    : state.pendingInvitations,
                onCreateInvitation: onCreateInvitation,
                peopleWithoutAccounts: peopleWithoutAccounts,
                onSwitchToPending: () => onSegmentChanged(0),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _InvitesSegmentList extends StatelessWidget {
  const _InvitesSegmentList({
    required this.invitationCubit,
    required this.profileEntry,
    required this.l10n,
    required this.isAccepted,
    required this.segmentInvites,
    required this.onCreateInvitation,
    required this.peopleWithoutAccounts,
    required this.onSwitchToPending,
  });

  final InvitationCubit invitationCubit;
  final String? profileEntry;
  final L10n l10n;
  final bool isAccepted;
  final List<InvitationEntity> segmentInvites;
  final VoidCallback onCreateInvitation;
  final Map<String, Phantom> peopleWithoutAccounts;
  final VoidCallback onSwitchToPending;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final peopleInvites = <InvitationEntity>[];
    final requestInvites = <String, List<InvitationEntity>>{};
    for (final invite in segmentInvites) {
      final requestId = invite.beaconId;
      if (requestId == null || requestId.isEmpty) {
        peopleInvites.add(invite);
      } else {
        (requestInvites[requestId] ??= []).add(invite);
      }
    }
    final requestGroups = [
      for (final MapEntry(key: id, value: invites) in requestInvites.entries)
        (
          title: switch (invites.first.beaconTitle?.trim()) {
            final title? when title.isNotEmpty => title,
            _ => id,
          },
          invites: invites,
        ),
    ]..sort((a, b) => a.title.compareTo(b.title));

    return CustomScrollView(
      key: PageStorageKey(isAccepted ? 'people-accepted' : 'people-pending'),
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        if (segmentInvites.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: isAccepted
                ? TenturaEmptyState(
                    icon: Icons.check_circle_outline,
                    title: l10n.friendsInvitesAcceptedEmptyTitle,
                    body: l10n.friendsInvitesAcceptedEmptyBody,
                    secondaryActionLabel:
                        l10n.friendsInvitesAcceptedEmptyBackToPending,
                    onSecondaryAction: onSwitchToPending,
                  )
                : TenturaEmptyState(
                    icon: Icons.person_add_alt_1_outlined,
                    title: l10n.friendsInvitesPendingEmptyTitle,
                    body: l10n.friendsInvitesPendingEmptyBody,
                    actionLabel: l10n.personCreateEntry,
                    actionIcon: Icons.person_add_alt_1,
                    onAction: onCreateInvitation,
                  ),
          )
        else ...[
          if (peopleInvites.isNotEmpty)
            _section(
              l10n.friendsInvitesPeopleSection,
              _rows(peopleInvites, isBeaconSection: false),
            ),
          if (requestGroups.isNotEmpty)
            _section(
              l10n.friendsInvitesBeaconSection,
              SliverMainAxisGroup(
                slivers: [
                  for (final (:title, :invites) in requestGroups) ...[
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsetsDirectional.only(
                          start: tt.screenHPadding,
                          top: tt.rowGap,
                          end: tt.screenHPadding,
                        ),
                        child: Text(
                          title,
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                      ),
                    ),
                    _rows(invites, isBeaconSection: true),
                  ],
                ],
              ),
            ),
        ],
      ],
    );
  }

  Widget _section(String label, Widget rows) => SliverMainAxisGroup(
    slivers: [
      SliverToBoxAdapter(
        child: TenturaSectionHeader(label: label),
      ),
      TenturaTechCard.sliver(sliver: rows),
    ],
  );

  Widget _rows(
    List<InvitationEntity> invites, {
    required bool isBeaconSection,
  }) => SliverList.separated(
    itemCount: invites.length,
    separatorBuilder: (_, _) => const TenturaHairlineDivider(),
    itemBuilder: (context, index) => _buildInviteTile(
      context,
      invitation: invites[index],
      isBeaconSection: isBeaconSection,
    ),
  );

  Widget _buildInviteTile(
    BuildContext context, {
    required InvitationEntity invitation,
    required bool isBeaconSection,
  }) {
    if (segmentInvites.length > kFetchListOffset &&
        segmentInvites.last == invitation) {
      unawaited(
        isAccepted
            ? invitationCubit.fetchMoreAccepted()
            : invitationCubit.fetchMorePending(),
      );
    }

    if (isAccepted) {
      VoidCallback? onTap;
      if (isBeaconSection) {
        final beaconId = invitation.beaconId;
        if (beaconId != null) {
          onTap = () => context.read<ScreenCubit>().showBeacon(beaconId);
        }
      } else if (invitation.invitedName != null ||
          invitation.invitedImageId != null) {
        final invitedId = invitation.invitedId;
        if (invitedId != null) {
          onTap = () => context.read<ScreenCubit>().showProfile(
            invitedId,
            entry: profileEntry,
          );
        }
      }
      return AcceptedInviteListTile(
        key: ValueKey(invitation),
        invitation: invitation,
        l10n: l10n,
        onTap: onTap,
      );
    }

    final addressee = invitation.addresseeName;
    final isPersonal = invitation.phantomId != null;
    final person = peopleWithoutAccounts[invitation.phantomId];
    final name =
        person?.displayName ?? pendingPeopleInviteTitle(l10n, invitation);
    return RelativeTimestampTicker(
      key: ValueKey(invitation),
      builder: (_) => _InviteListTile(
        title: name,
        subtitle: invitePendingSubtitle(
          l10n: l10n,
          when: invitation.createdAt,
          now: RelativeTimestampTicker.now(),
        ),
        person: person,
        onCopy: () => copyShareLink(
          context,
          link: inviteShareUri(invitation.id).toString(),
        ),
        onEdit: isPersonal
            ? null
            : () async {
                final newName = await InvitationAddresseeDialog.show(
                  context,
                  initialName: addressee?.trim() ?? '',
                  isEdit: true,
                );
                if (newName == null) return;
                await invitationCubit.updateInvitation(
                  id: invitation.id,
                  addresseeName: newName,
                );
              },
        onDelete: () async {
          final confirmed = await TenturaConfirmDialog.show(
            context: context,
            title: l10n.confirmInvitationRemovalTitle,
            content: l10n.confirmInvitationRemovalBody,
            useRootNavigator: true,
            confirmLabel: l10n.buttonRemoveInvite,
            cancelLabel: l10n.buttonKeepInvite,
            destructive: true,
          );
          if (confirmed == true && context.mounted) {
            await invitationCubit.deleteInvitationById(
              invitation.id,
              onDeleted: isPersonal ? _refreshPeopleWithoutAccounts : null,
            );
          }
        },
        onTap: isPersonal
            ? (person == null
                  ? null
                  : () => unawaited(_showPersonWithoutAccount(context, person)))
            : () => _shareInvite(context, invitation),
      ),
    );
  }

  void _shareInvite(BuildContext context, InvitationEntity invitation) {
    final forBeacon = invitation.beaconId?.isNotEmpty ?? false;
    // A Request invite re-opened here says it brings someone into a Request.
    unawaited(
      ShareCodeDialog.show(
        context,
        header: forBeacon
            ? l10n.friendsRequestInviteDialogTitle
            : l10n.labelInvitationCode,
        link: inviteShareUri(invitation.id),
        caption: forBeacon ? null : l10n.invitationDualPurposeBody,
      ),
    );
  }
}

class _InviteListTile extends StatelessWidget {
  const _InviteListTile({
    required this.title,
    required this.subtitle,
    required this.person,
    required this.onCopy,
    required this.onEdit,
    required this.onDelete,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final Phantom? person;
  final Future<void> Function() onCopy;
  final Future<void> Function()? onEdit;
  final Future<void> Function() onDelete;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;

    return Material(
      type: MaterialType.transparency,
      child: LayoutBuilder(
        builder: (context, constraints) => TenturaListRow(
          inset: TenturaListRowInset.card,
          minHeight: tt.listRowHeight,
          verticalPadding: tt.cardGap,
          leading: ExcludeSemantics(
            child: PrivatePersonAvatar.phantom(
              size: tt.avatarSize,
              displayName: title,
              objectKey: person?.privateAvatarObjectKey,
              emoji: person?.emoji,
              backgroundColor: tt.neutralCounter,
              initialsSwatch: TenturaSwatch(
                container: tt.neutralCounter,
                onContainer: tt.onNeutralCounter,
              ),
            ),
          ),
          title: Text(
            title,
            style: TenturaText.titleSmall(tt.text),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: TenturaStatusText(subtitle, maxLines: null),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              buildInviteCopyLinkButton(
                context,
                name: title,
                rowWidth: constraints.maxWidth,
                onPressed: () => unawaited(onCopy()),
              ),
              Builder(
                builder: (anchor) => IconButton(
                  icon: const Icon(Icons.more_vert),
                  tooltip: MaterialLocalizations.of(context).showMenuTooltip,
                  onPressed: () async {
                    final selected =
                        await showAnchoredPopupMenu<Future<void> Function()>(
                          anchorContext: anchor,
                          sheetTitle: title,
                          items: [
                            if (onEdit case final edit?)
                              PopupMenuItem(
                                value: edit,
                                child: TenturaMenuItemLabel(
                                  icon: Icons.edit_outlined,
                                  label: l10n.inviteEditName,
                                ),
                              ),
                            if (onEdit != null) const PopupMenuDivider(),
                            PopupMenuItem(
                              value: onDelete,
                              child: TenturaMenuItemLabel(
                                icon: Icons.delete_outline,
                                label: l10n.buttonDelete,
                                destructive: true,
                              ),
                            ),
                          ],
                        );
                    if (selected == null) return;
                    unawaited(selected());
                  },
                ),
              ),
            ],
          ),
          onTap: onTap,
        ),
      ),
    );
  }
}
