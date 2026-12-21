import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/port/platform_repository_port.dart';
import 'package:tentura/features/credentials/domain/entity/agent_grant.dart';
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

  Future<bool>? _mapsChoice;

  Future<List<AgentGrant>>? _assistantGrants;

  @override
  void initState() {
    super.initState();
    if (!GetIt.I<SettingsCubit>().state.assistantConnectionHintDismissed) {
      _assistantGrants = GetIt.I
          .maybeGet<CredentialsCase>()
          ?.fetchAgentGrants();
    }
  }

  Future<void> _setMapsChoice(GeoRepository geo, bool enabled) async {
    final saving = geo.setMapsAndLocationEnabled(enabled).then((_) => enabled);
    setState(() {
      _mapsChoice = saving;
    });
    await saving;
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
    final cubit = GetIt.I<SettingsCubit>();
    final authCubit = GetIt.I<AuthCubit>();
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final visibleVersion = cubit.state.visibleVersion;
    final geo = GetIt.I.maybeGet<GeoRepository>();
    return HomeRailFrame(
      selectedTab: HomeTab.me,
      child: Scaffold(
        appBar: TenturaTopBar.of(
          context,
          leading: const AutoLeadingWithFallback(fallbackPath: kPathProfile),
          title: Text(l10n.labelSettings),
          progress: BlocSelector<AuthCubit, AuthState, bool>(
            bloc: authCubit,
            selector: (state) => state.isLoading,
            builder: TenturaTopBar.loadingBar,
          ),
        ),
        body: SafeArea(
          child: TenturaContentColumn(
            child: SingleChildScrollView(
              padding: EdgeInsets.all(tt.screenHPadding),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: tt.sectionGap,
                children: [
                  _LabelledControl(
                    label: l10n.labelLanguage,
                    child: const LanguageSwitchButton(),
                  ),
                  _LabelledControl(
                    label: l10n.labelTheme,
                    child: const ThemeSwitchButton(),
                  ),
                  if (geo != null)
                    FutureBuilder<bool>(
                      future: _mapsChoice ??= geo.mapsAndLocationEnabled(),
                      builder: (context, snapshot) {
                        final enabled = snapshot.data;
                        if (enabled == null) return const SizedBox.shrink();
                        final saving =
                            snapshot.connectionState != ConnectionState.done;
                        void change(bool value) =>
                            unawaited(_setMapsChoice(geo, value));
                        return Semantics(
                          identifier: 'privacy-maps-and-location',
                          child: TenturaMenuTile(
                            icon: Icons.location_on_outlined,
                            title: l10n.settingsMapsChoice,
                            opensPage: false,
                            onTap: saving ? null : () => change(!enabled),
                            trailing: Switch(
                              value: enabled,
                              onChanged: saving ? null : change,
                            ),
                          ),
                        );
                      },
                    ),
                  _SettingsCommandList(
                    l10n: l10n,
                    authCubit: authCubit,
                    settingsCubit: cubit,
                    isDebugRevealed: _isDebugRevealed,
                    peopleTagsEnabled:
                        widget.peopleTagsEnabled ?? kPeopleTagsEnabled,
                    onConfirmResetLocal: () => _confirmResetLocal(context),
                    assistantGrants: _assistantGrants,
                  ),
                  if (visibleVersion != null && visibleVersion.isNotEmpty)
                    Center(
                      child: GestureDetector(
                        onLongPress: () =>
                            setState(() => _isDebugRevealed = true),
                        child: TenturaMetaText(
                          visibleVersion,
                          maxLines: 2,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsCommandList extends StatelessWidget {
  const _SettingsCommandList({
    required this.l10n,
    required this.authCubit,
    required this.settingsCubit,
    required this.isDebugRevealed,
    required this.peopleTagsEnabled,
    required this.onConfirmResetLocal,
    required this.assistantGrants,
  });

  final L10n l10n;
  final AuthCubit authCubit;
  final SettingsCubit settingsCubit;
  final bool isDebugRevealed;
  final bool peopleTagsEnabled;
  final VoidCallback onConfirmResetLocal;
  final Future<List<AgentGrant>>? assistantGrants;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    return BlocSelector<AuthCubit, AuthState, bool>(
      bloc: authCubit,
      selector: (state) => state.isLoading,
      builder: (context, isLoading) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: tt.sectionGap,
          children: [
            FutureBuilder<String?>(
              future: settingsCubit.tryGetCurrentAccountSeed(),
              builder: (context, snapshot) {
                final seed = snapshot.data;
                return BlocSelector<SettingsCubit, SettingsState, bool>(
                  bloc: settingsCubit,
                  selector: (state) => state.assistantConnectionHintDismissed,
                  builder: (context, dismissed) => FutureBuilder(
                    future: assistantGrants,
                    builder: (context, grants) => TenturaMenuGroup(
                      title: l10n.settingsSectionAccount,
                      children: [
                        if (seed != null && seed.isNotEmpty)
                          TenturaMenuTile(
                            icon: Icons.remove_red_eye_outlined,
                            title: l10n.showSeed,
                            onTap: () async {
                              if (context.mounted) {
                                await ShowSeedDialog.show(context, seed: seed);
                              }
                            },
                          ),
                        TenturaMenuTile(
                          icon: Icons.key_outlined,
                          title: l10n.signInsAndAccess,
                          onTap: () => context.router.push(CredentialsRoute()),
                        ),
                        if (!dismissed && grants.hasData)
                          TenturaNotice.bar(
                            message: l10n.assistantConnectionHint,
                            actionLabel: l10n.buttonDismiss,
                            onAction: () => unawaited(
                              settingsCubit.dismissAssistantConnectionHint(),
                            ),
                          ),
                        TenturaMenuTile(
                          icon: Icons.group_add_outlined,
                          title: l10n.assistantOnboardingTitle,
                          onTap: () =>
                              unawaited(showAssistantOnboardingSheet(context)),
                        ),
                        TenturaMenuTile(
                          icon: Icons.notifications_outlined,
                          title: l10n.notificationSettings,
                          onTap: () => context.router.push(
                            const NotificationSettingsRoute(),
                          ),
                        ),
                        TenturaMenuTile(
                          icon: Icons.alt_route_outlined,
                          title: l10n.settingsRoutingMute,
                          onTap: () =>
                              context.router.push(const RoutingMuteRoute()),
                        ),
                        if (peopleTagsEnabled)
                          TenturaMenuTile(
                            key: const Key('settings.people_tags'),
                            icon: Icons.sell_outlined,
                            title: l10n.peopleTagsScreenTitle,
                            onTap: () =>
                                context.router.push(const PeopleTagsRoute()),
                          ),
                        const NoisyWallTile(),
                        EmailDiscoverabilityControl(l10n: l10n),
                      ],
                    ),
                  ),
                );
              },
            ),
            TenturaMenuGroup(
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
                if (isDebugRevealed)
                  TenturaMenuTile(
                    icon: Icons.bug_report_outlined,
                    title: l10n.settingsDebug,
                    onTap: () =>
                        context.router.push(const DebugSettingsRoute()),
                  ),
              ],
            ),
            TenturaMenuGroup(
              title: l10n.settingsSectionDanger,
              children: [
                TenturaMenuTile(
                  icon: Icons.delete_forever_outlined,
                  title: l10n.authRecoveryResetLocalTitle,
                  destructive: true,
                  onTap: isLoading ? null : onConfirmResetLocal,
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
                          final profileId =
                              GetIt.I<ProfileCubit>().state.profile.id;
                          GetIt.I<ScreenCubit>().showAccountDeletionRequest(
                            profileId,
                          );
                        },
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// A segmented setting under its own section label, on the menu keyline.
class _LabelledControl extends StatelessWidget {
  const _LabelledControl({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: EdgeInsets.only(left: tt.menuIconStart),
          child: TenturaSectionHeader(label: label),
        ),
        child,
      ],
    );
  }
}
