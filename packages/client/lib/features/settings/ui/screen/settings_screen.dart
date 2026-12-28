import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/port/platform_repository_port.dart';
import 'package:tentura/features/credentials/domain/use_case/credentials_case.dart';
import 'package:tentura/features/credentials/ui/screen/credentials_screen.dart';
import 'package:tentura/ui/dialog/show_seed_dialog.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/geo/data/repository/geo_repository.dart';
import 'package:tentura/features/home/ui/sheet/how_tentura_works_sheet.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';

import '../bloc/noisy_wall_cubit.dart';
import '../bloc/settings_cubit.dart';
import '../sheet/assistant_onboarding.dart';
import '../widget/email_discoverability_control.dart';
import '../widget/language_switch_button.dart';
import '../widget/noisy_wall_tile.dart';
import '../widget/reset_counters_button.dart';
import '../widget/theme_switch_button.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/ui/widget/auto_leading_with_fallback.dart';
import 'package:tentura/consts.dart';

/// Settings pages that open beside the list on a wide window.
enum SettingsDetail {
  signIns,
  inviteNetwork,
  notifications,
  statements,
  peopleTags,
  debug;

  static SettingsDetail? ofRoute(String? name) => switch (name) {
    CredentialsRoute.name => signIns,
    AssistantOnboardingRoute.name => inviteNetwork,
    NotificationSettingsRoute.name => notifications,
    StatementsRoute.name => statements,
    PeopleTagsRoute.name ||
    PeopleTagRoute.name ||
    PeopleAutoTagRoute.name => peopleTags,
    DebugSettingsRoute.name => debug,
    _ => null,
  };
}

/// Opens [route] from the Settings list. A page already open beside the list
/// gives way to it, so Back still leads to Settings.
void openSettingsDetail(BuildContext context, PageRouteInfo route) {
  final router = context.router;
  if (router.current.name == route.routeName) return;
  bool isDetail(String? name) => SettingsDetail.ofRoute(name) != null;
  final onlyDetails = router.stackData.every((data) => isDetail(data.name));
  router.popUntil((r) => r.isFirst || !isDetail(r.settings.name));
  unawaited(onlyDetails ? router.replace(route) : router.push(route));
}

@RoutePage()
class SettingsScreen extends StatelessWidget implements AutoRouteWrapper {
  const SettingsScreen({
    super.key,
    this.peopleTagsEnabled,
    this.showIgnoredForwards = false,
  });

  /// Defaults to [kPeopleTagsEnabled]; null because the generated route
  /// cannot reference that constant.
  final bool? peopleTagsEnabled;

  /// Starts at the setting about ignored forwards instead of the top.
  final bool showIgnoredForwards;

  @override
  Widget wrappedRoute(BuildContext context) => this;

  @override
  Widget build(BuildContext context) => HomeRailFrame(
    selectedTab: HomeTab.me,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final list = SettingsListPane(
          peopleTagsEnabled: peopleTagsEnabled,
          showIgnoredForwards: showIgnoredForwards,
        );
        if (!TenturaListDetailLayout.fits(constraints)) return list;
        return TenturaListDetailLayout(
          roomyListPaneWidth: TenturaSpacing.peopleListPaneWidth,
          list: TenturaListDetailSelection(
            selectedId: SettingsDetail.signIns.name,
            child: list,
          ),
          // The first page of the list, so the pane is never empty.
          detail: _SettingsDetailScope(
            child: Builder(builder: const CredentialsScreen().wrappedRoute),
          ),
        );
      },
    ),
  );
}

/// Marks a page built inside the detail pane of [SettingsScreen].
class _SettingsDetailScope extends InheritedWidget {
  const _SettingsDetailScope({required super.child});

  static bool of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_SettingsDetailScope>() != null;

  @override
  bool updateShouldNotify(_SettingsDetailScope oldWidget) => false;
}

/// Frame of a Settings page: the page alone on a narrow window, beside the
/// Settings list on a wide one. The page stays a real route, as a profile
/// beside `PeopleListPane` does.
class SettingsDetailFrame extends StatelessWidget {
  const SettingsDetailFrame({
    required this.detail,
    required this.builder,
    this.fallbackPath = kPathSettings,
    this.nested = false,
    super.key,
  });

  final SettingsDetail detail;

  /// Where Back leads when the page was opened by its link.
  final String fallbackPath;

  /// A page below another Settings page keeps its Back button beside the list.
  final bool nested;

  /// Builds the page's [Scaffold] with the leading button of its app bar.
  final Widget Function(BuildContext context, Widget? leading) builder;

  @override
  Widget build(BuildContext context) {
    if (_SettingsDetailScope.of(context)) return builder(context, null);
    return HomeRailFrame(
      selectedTab: HomeTab.me,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final split = TenturaListDetailLayout.fits(constraints);
          return TenturaListDetailLayout(
            roomyListPaneWidth: TenturaSpacing.peopleListPaneWidth,
            list: split
                ? TenturaListDetailSelection(
                    selectedId: detail.name,
                    child: const SettingsListPane(),
                  )
                : null,
            detail: Builder(
              builder: (context) => builder(
                context,
                split && !nested
                    ? null
                    : AutoLeadingWithFallback(fallbackPath: fallbackPath),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// A value the next Settings list can show in its first frame.
class _Loaded<T> {
  _Loaded(this._source) {
    unawaited(
      _source.then<void>((value) {
        _future = SynchronousFuture(value);
      }, onError: (Object _) {}),
    );
  }

  final Future<T> _source;
  late Future<T> _future = _source;

  Future<T> get future => _future;
}

/// What one visit to Settings has loaded. Each page opened beside the list is
/// a route with its own [SettingsListPane]; sharing this keeps the rows, the
/// switches and the scroll position still while the person switches pages.
class _SettingsVisit {
  _SettingsVisit._(this._accountId);

  /// Nothing loaded for one account is shown to the next.
  factory _SettingsVisit.enter() {
    final accountId = GetIt.I<AuthCubit>().state.currentAccountId;
    final current = _current;
    final visit = current != null && current._accountId == accountId
        ? current
        : _current = _SettingsVisit._(accountId);
    return visit.._panes += 1;
  }

  static _SettingsVisit? _current;

  final String _accountId;

  void leave() {
    if (--_panes > 0) return;
    if (identical(_current, this)) _current = null;
    unawaited(noisyWall.close());
  }

  int _panes = 0;

  final bucket = PageStorageBucket();
  bool debugRevealed = false;

  late final noisyWall = () {
    final cubit = NoisyWallCubit();
    unawaited(cubit.fetch());
    return cubit;
  }();

  late final seed = _Loaded(
    GetIt.I<SettingsCubit>().tryGetCurrentAccountSeed(),
  );

  late final grants =
      GetIt.I<SettingsCubit>().state.assistantConnectionHintDismissed
      ? null
      : switch (GetIt.I.maybeGet<CredentialsCase>()) {
          final credentials? => _Loaded(credentials.fetchAgentGrants()),
          null => null,
        };

  _Loaded<bool>? _maps;

  Future<bool> maps(GeoRepository geo) =>
      (_maps ??= _Loaded(geo.mapsAndLocationEnabled())).future;

  Future<void> setMaps(GeoRepository geo, bool enabled) {
    final saving = geo.setMapsAndLocationEnabled(enabled).then((_) => enabled);
    _maps = _Loaded(saving);
    return saving;
  }
}

/// The Settings list with its app bar: the whole page on a narrow window, the
/// left pane beside an open page on a wide one.
class SettingsListPane extends StatefulWidget {
  const SettingsListPane({
    this.peopleTagsEnabled,
    this.showIgnoredForwards = false,
    super.key,
  });

  final bool? peopleTagsEnabled;
  final bool showIgnoredForwards;

  @override
  State<SettingsListPane> createState() => _SettingsListPaneState();
}

class _SettingsListPaneState extends State<SettingsListPane> {
  final _session = _SettingsVisit.enter();
  final _ignoredForwardsKey = GlobalKey();

  /// Whether the person has begun to scroll, so nothing may move the list.
  var _scrolled = false;

  @override
  void initState() {
    super.initState();
    if (!widget.showIgnoredForwards) return;
    // The setting and the rows above it load late, in any order, and each of
    // them can move it.
    for (final loading in <Future<void>?>[
      _noisyWallLoaded(),
      _session.seed.future,
      _session.grants?.future,
    ]) {
      if (loading == null) continue;
      unawaited(
        loading.then<void>(
          (_) => _showIgnoredForwards(),
          onError: (Object _) => _showIgnoredForwards(),
        ),
      );
    }
  }

  Future<void> _noisyWallLoaded() async {
    final setting = _session.noisyWall;
    if (!setting.state.isLoading) return;
    await setting.stream.firstWhere(
      (state) => !state.isLoading,
      orElse: () => setting.state,
    );
  }

  Future<void> _showIgnoredForwards() async {
    await _noisyWallLoaded();
    // The rows ease into place from the frame that shows what has loaded.
    await WidgetsBinding.instance.endOfFrame;
    await Future<void>.delayed(TenturaAnimatedHeight.duration);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || _scrolled) return;
    if (_ignoredForwardsKey.currentContext case final setting?
        when setting.mounted) {
      await Scrollable.ensureVisible(setting, alignment: 0.5);
    }
  }

  @override
  void dispose() {
    _session.leave();
    super.dispose();
  }

  Future<void> _setMapsChoice(GeoRepository geo, bool enabled) async {
    late final Future<void> saving;
    setState(() {
      saving = _session.setMaps(geo, enabled);
    });
    await saving;
  }

  /// Leaves Settings together with the page open beside the list.
  void _leave() {
    final router = context.router;
    bool isSettings(String? name) =>
        name == SettingsRoute.name || SettingsDetail.ofRoute(name) != null;
    if (router.stackData.every((data) => isSettings(data.name))) {
      unawaited(router.navigatePath(kPathProfile));
    } else {
      router.popUntil((r) => r.isFirst || !isSettings(r.settings.name));
    }
  }

  Future<void> _confirmResetLocal(BuildContext context) async {
    final l10n = L10n.of(context)!;
    final cubit = GetIt.I<SettingsCubit>();
    final seedWarning = await cubit.hasSeedOnlyLocalAccounts();
    if (!context.mounted) return;
    final confirmed = await TenturaConfirmDialog.show(
      context: context,
      title: l10n.authRecoveryResetLocalTitle,
      content: seedWarning
          ? '${l10n.authRecoveryResetLocalBody}\n\n'
                '${l10n.authRecoveryResetSeedWarning}'
          : l10n.authRecoveryResetLocalBody,
      confirmLabel: l10n.authRecoveryResetLocalTitle,
      cancelLabel: l10n.buttonCancel,
    );
    if ((confirmed ?? false) && context.mounted) {
      await cubit.resetLocalAuthState();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final split = TenturaListDetailSelection.of(context) != null;
    return PageStorage(
      bucket: _session.bucket,
      child: Scaffold(
        appBar: TenturaTopBar.of(
          context,
          leading: AutoLeadingWithFallback(
            fallbackPath: kPathProfile,
            onPressed: split ? _leave : null,
          ),
          title: Text(l10n.labelSettings),
          progress: BlocSelector<AuthCubit, AuthState, bool>(
            bloc: GetIt.I<AuthCubit>(),
            selector: (state) => state.isLoading,
            builder: TenturaTopBar.loadingBar,
          ),
        ),
        body: SafeArea(
          child: TenturaContentColumn(
            child: NotificationListener<UserScrollNotification>(
              onNotification: (_) {
                _scrolled = true;
                return false;
              },
              child: SingleChildScrollView(
                key: const PageStorageKey('settings-list'),
                padding: EdgeInsets.all(context.tt.screenHPadding),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _general(context),
                    _account(context),
                    _app(context),
                    _danger(context),
                    _version(context),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _general(BuildContext context) {
    final l10n = L10n.of(context)!;
    final geo = GetIt.I.maybeGet<GeoRepository>();
    return TenturaMenuGroup(
      children: [
        const LanguageSwitchButton(),
        const ThemeSwitchButton(),
        if (geo != null)
          FutureBuilder<bool>(
            future: _session.maps(geo),
            builder: (context, snapshot) {
              if (snapshot.hasError) return const SizedBox.shrink();
              final enabled = snapshot.data;
              final saving = snapshot.connectionState != ConnectionState.done;
              void change(bool value) => unawaited(_setMapsChoice(geo, value));
              return Semantics(
                identifier: 'privacy-maps-and-location',
                child: TenturaMenuTile(
                  icon: Icons.location_on_outlined,
                  title: l10n.settingsMapsChoice,
                  opensPage: false,
                  enabled: enabled == null ? true : null,
                  onTap: saving || enabled == null
                      ? null
                      : () => change(!enabled),
                  trailing: TenturaMenuSwitch(
                    value: enabled,
                    onChanged: saving ? null : change,
                  ),
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _account(BuildContext context) {
    final l10n = L10n.of(context)!;
    final selection = TenturaListDetailSelection.of(context);
    final settingsCubit = GetIt.I<SettingsCubit>();
    return FutureBuilder<String?>(
      future: _session.seed.future,
      builder: (context, snapshot) {
        final seed = snapshot.data;
        return BlocSelector<SettingsCubit, SettingsState, bool>(
          bloc: settingsCubit,
          selector: (state) => state.assistantConnectionHintDismissed,
          builder: (context, dismissed) => FutureBuilder(
            future: _session.grants?.future,
            builder: (context, grants) => TenturaMenuGroup(
              title: l10n.settingsSectionAccount,
              children: [
                TenturaAnimatedHeight(
                  child: seed == null || seed.isEmpty
                      ? const SizedBox.shrink()
                      : TenturaMenuTile(
                          icon: Icons.remove_red_eye_outlined,
                          title: l10n.showSeed,
                          onTap: () async {
                            // Read again: the account may have changed since
                            // the list was loaded.
                            final current = await settingsCubit
                                .tryGetCurrentAccountSeed();
                            if (current == null || !context.mounted) return;
                            await ShowSeedDialog.show(context, seed: current);
                          },
                        ),
                ),
                TenturaMenuTile(
                  icon: Icons.key_outlined,
                  title: l10n.signInsAndAccess,
                  selected: selection == SettingsDetail.signIns.name,
                  onTap: () => openSettingsDetail(context, CredentialsRoute()),
                ),
                TenturaAnimatedHeight(
                  child: dismissed || !grants.hasData
                      ? const SizedBox.shrink()
                      : TenturaNotice.bar(
                          message: l10n.assistantConnectionHint,
                          actionLabel: l10n.buttonDismiss,
                          onAction: () => unawaited(
                            settingsCubit.dismissAssistantConnectionHint(),
                          ),
                        ),
                ),
                TenturaMenuTile(
                  icon: Icons.group_add_outlined,
                  title: l10n.assistantOnboardingTitle,
                  selected: selection == SettingsDetail.inviteNetwork.name,
                  onTap: () => selection == null
                      ? unawaited(showAssistantOnboardingSheet(context))
                      : openSettingsDetail(
                          context,
                          const AssistantOnboardingRoute(),
                        ),
                ),
                TenturaMenuTile(
                  icon: Icons.notifications_outlined,
                  title: l10n.notificationSettings,
                  selected: selection == SettingsDetail.notifications.name,
                  onTap: () => openSettingsDetail(
                    context,
                    const NotificationSettingsRoute(),
                  ),
                ),
                TenturaMenuTile(
                  icon: Icons.format_quote_outlined,
                  title: l10n.statementsManage,
                  selected: selection == SettingsDetail.statements.name,
                  onTap: () =>
                      openSettingsDetail(context, const StatementsRoute()),
                ),
                if (widget.peopleTagsEnabled ?? kPeopleTagsEnabled)
                  TenturaMenuTile(
                    key: const Key('settings.people_tags'),
                    icon: Icons.sell_outlined,
                    title: l10n.peopleTagsScreenTitle,
                    selected: selection == SettingsDetail.peopleTags.name,
                    onTap: () =>
                        openSettingsDetail(context, const PeopleTagsRoute()),
                  ),
                NoisyWallTile(
                  key: _ignoredForwardsKey,
                  cubit: _session.noisyWall,
                ),
                EmailDiscoverabilityControl(l10n: l10n),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _app(BuildContext context) {
    final l10n = L10n.of(context)!;
    final selection = TenturaListDetailSelection.of(context);
    final settingsCubit = GetIt.I<SettingsCubit>();
    return TenturaMenuGroup(
      title: l10n.settingsSectionApp,
      children: [
        TenturaMenuTile(
          icon: Icons.help_outline,
          title: l10n.orientationReopen,
          onTap: () => showHowTenturaWorksSheet(context),
        ),
        if (!kIsWeb)
          TenturaMenuTile(
            icon: Icons.reset_tv,
            title: l10n.showIntroAgain,
            opensPage: false,
            onTap: () => settingsCubit.setIntroEnabled(true),
          ),
        TenturaMenuTile(
          icon: Icons.privacy_tip_outlined,
          title: l10n.settingsPrivacyPolicy,
          onTap: () => GetIt.I<PlatformRepositoryPort>().launchUserLink(
            serverAbsoluteUri(kPathPrivacyPolicy),
          ),
        ),
        TenturaMenuTile(
          icon: Icons.description_outlined,
          title: l10n.settingsAiAssistantTerms,
          onTap: () => GetIt.I<PlatformRepositoryPort>().launchUserLink(
            serverAbsoluteUri(kPathAiAssistantTerms),
          ),
        ),
        BlocSelector<SettingsCubit, SettingsState, bool>(
          bloc: settingsCubit,
          selector: (state) => state.fieldActivityEnabled,
          builder: (context, enabled) {
            void change(bool value) =>
                unawaited(settingsCubit.setFieldActivityEnabled(value));
            return MergeSemantics(
              child: TenturaMenuTile(
                icon: Icons.bolt_outlined,
                title: l10n.settingsFieldActivity,
                subtitle: l10n.settingsFieldActivityHint,
                opensPage: false,
                canRequestFocus: false,
                onTap: () => change(!enabled),
                trailing: TenturaMenuSwitch(value: enabled, onChanged: change),
              ),
            );
          },
        ),
        const ResetCountersButton(),
        if (_session.debugRevealed || selection == SettingsDetail.debug.name)
          TenturaMenuTile(
            icon: Icons.bug_report_outlined,
            title: l10n.settingsDebug,
            selected: selection == SettingsDetail.debug.name,
            onTap: () =>
                openSettingsDetail(context, const DebugSettingsRoute()),
          ),
      ],
    );
  }

  Widget _danger(BuildContext context) {
    final l10n = L10n.of(context)!;
    return BlocSelector<AuthCubit, AuthState, bool>(
      bloc: GetIt.I<AuthCubit>(),
      selector: (state) => state.isLoading,
      builder: (context, isLoading) => TenturaMenuGroup(
        title: l10n.settingsSectionDanger,
        children: [
          TenturaMenuTile(
            icon: Icons.delete_forever_outlined,
            title: l10n.authRecoveryResetLocalTitle,
            destructive: true,
            onTap: isLoading
                ? null
                : () => unawaited(_confirmResetLocal(context)),
          ),
          TenturaMenuTile(
            icon: Icons.person_off_outlined,
            title: l10n.settingsRequestProfileDeletion,
            destructive: true,
            onTap: isLoading
                ? null
                : () async {
                    final confirmed = await TenturaConfirmDialog.show(
                      context: context,
                      title: l10n.confirmProfileRemoval,
                      content: l10n.profileRemovalHint,
                      useRootNavigator: true,
                      confirmLabel: l10n.buttonDelete,
                      cancelLabel: l10n.buttonCancel,
                      destructive: true,
                    );
                    if (confirmed != true || !context.mounted) return;
                    final profileId = GetIt.I<ProfileCubit>().state.profile.id;
                    GetIt.I<ScreenCubit>().showAccountDeletionRequest(
                      profileId,
                    );
                  },
          ),
        ],
      ),
    );
  }

  Widget _version(BuildContext context) {
    final version = GetIt.I<SettingsCubit>().state.visibleVersion;
    if (version == null || version.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(top: context.tt.sectionGap),
      child: Center(
        child: GestureDetector(
          onLongPress: () => setState(() => _session.debugRevealed = true),
          child: TenturaMetaText(version, maxLines: 2),
        ),
      ),
    );
  }
}
