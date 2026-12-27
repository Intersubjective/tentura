import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/port/platform_repository_port.dart';
import 'package:tentura/features/credentials/domain/use_case/credentials_case.dart';
import 'package:tentura/ui/dialog/show_seed_dialog.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/geo/data/repository/geo_repository.dart';
import 'package:tentura/features/home/ui/sheet/how_tentura_works_sheet.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';

import '../bloc/settings_cubit.dart';
import '../sheet/assistant_onboarding.dart';
import '../widget/chat_background_tile.dart';
import '../widget/email_discoverability_control.dart';
import '../widget/language_switch_button.dart';
import '../widget/noisy_wall_tile.dart';
import '../widget/reset_counters_button.dart';
import '../widget/theme_switch_button.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/ui/widget/auto_leading_with_fallback.dart';
import 'package:tentura/consts.dart';

@RoutePage()
class SettingsScreen extends StatefulWidget implements AutoRouteWrapper {
  const SettingsScreen({
    super.key,
    this.peopleTagsEnabled,
  });

  /// Defaults to [kPeopleTagsEnabled]; null because the generated route
  /// cannot reference that constant.
  final bool? peopleTagsEnabled;

  @override
  Widget wrappedRoute(BuildContext context) => this;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  /// Debug is a hidden entry: a long press on the version line reveals it
  /// for this visit only.
  bool _isDebugRevealed = false;

  final Future<String?> _seed = GetIt.I<SettingsCubit>()
      .tryGetCurrentAccountSeed();

  final _grants =
      GetIt.I<SettingsCubit>().state.assistantConnectionHintDismissed
      ? null
      : GetIt.I.maybeGet<CredentialsCase>()?.fetchAgentGrants();

  Future<bool>? _mapsChoice;

  Future<void> _setMapsChoice(GeoRepository geo, bool enabled) async {
    final saving = geo.setMapsAndLocationEnabled(enabled).then((_) => enabled);
    setState(() {
      _mapsChoice = saving;
    });
    await saving;
  }

  void _open(PageRouteInfo route) => unawaited(context.router.push(route));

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
    return HomeRailFrame(
      selectedTab: HomeTab.me,
      child: Scaffold(
        appBar: TenturaTopBar.of(
          context,
          leading: const AutoLeadingWithFallback(fallbackPath: kPathProfile),
          title: Text(l10n.labelSettings),
          progress: BlocSelector<AuthCubit, AuthState, bool>(
            bloc: GetIt.I<AuthCubit>(),
            selector: (state) => state.isLoading,
            builder: TenturaTopBar.loadingBar,
          ),
        ),
        body: SafeArea(
          child: TenturaContentColumn(
            child: SingleChildScrollView(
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
    );
  }

  Widget _general(BuildContext context) {
    final l10n = L10n.of(context)!;
    final geo = GetIt.I.maybeGet<GeoRepository>();
    return TenturaMenuGroup(
      children: [
        const LanguageSwitchButton(),
        const ThemeSwitchButton(),
        ChatBackgroundTile(onTap: () => _open(const ChatBackgroundRoute())),
        if (geo != null)
          FutureBuilder<bool>(
            future: _mapsChoice ??= geo.mapsAndLocationEnabled(),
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
    final settingsCubit = GetIt.I<SettingsCubit>();
    return FutureBuilder<String?>(
      future: _seed,
      builder: (context, snapshot) {
        final seed = snapshot.data;
        return BlocSelector<SettingsCubit, SettingsState, bool>(
          bloc: settingsCubit,
          selector: (state) => state.assistantConnectionHintDismissed,
          builder: (context, dismissed) => FutureBuilder(
            future: _grants,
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
                  onTap: () => _open(CredentialsRoute()),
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
                  onTap: () => unawaited(showAssistantOnboardingSheet(context)),
                ),
                TenturaMenuTile(
                  icon: Icons.notifications_outlined,
                  title: l10n.notificationSettings,
                  onTap: () => _open(
                    const NotificationSettingsRoute(),
                  ),
                ),
                TenturaMenuTile(
                  icon: Icons.format_quote_outlined,
                  title: l10n.statementsManage,
                  onTap: () => _open(const StatementsRoute()),
                ),
                if (widget.peopleTagsEnabled ?? kPeopleTagsEnabled)
                  TenturaMenuTile(
                    key: const Key('settings.people_tags'),
                    icon: Icons.sell_outlined,
                    title: l10n.peopleTagsScreenTitle,
                    onTap: () => _open(const PeopleTagsRoute()),
                  ),
                const NoisyWallTile(),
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
        const ResetCountersButton(),
        if (_isDebugRevealed)
          TenturaMenuTile(
            icon: Icons.bug_report_outlined,
            title: l10n.settingsDebug,
            onTap: () => _open(const DebugSettingsRoute()),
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
          onLongPress: () => setState(() => _isDebugRevealed = true),
          child: TenturaMetaText(version, maxLines: 2),
        ),
      ),
    );
  }
}
