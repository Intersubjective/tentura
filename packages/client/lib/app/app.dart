import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';

import 'package:tentura/config/web_build_config.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/domain/util/display_name_prompt.dart';
import 'package:tentura/features/constellation/ui/util/constellation_perf.dart';
import 'package:tentura/ui/bloc/app_update_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/realtime_status_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/effect/ui_effect_handler.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/util/app_reload.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/realtime_status_presenter.dart';
import 'package:tentura/design_system/components/tentura_focus_ring.dart';
import 'package:tentura/design_system/tentura_responsive_scope.dart';
import 'package:tentura/design_system/tentura_theme.dart';

import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/auth/ui/widget/auth_recovery_listener.dart';
import 'package:tentura/features/notification/fcm_debug_log.dart';
import 'package:tentura/features/notification/ui/bloc/fcm_cubit.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/features/settings/ui/widget/chat_background_tile.dart';

import 'package:tentura/ui/widget/tab_attention_scope.dart';

import 'boot_dependencies.dart';
import 'boot_failure_app.dart';
import 'di/di.dart';
import 'di/globals.dart';
import 'joiner_review_host.dart';
import 'platform/emoji_font_warmup.dart';
import 'platform/lifecycle_handler.dart';
import 'platform/orientation_policy.dart';
import 'platform/text_input_focus.dart';
import 'router/root_router.dart';
import 'debug_error_overlay.dart';
import 'tentura_widgets_binding.dart';
import 'package:tentura/features/notification/ui/widget/notification_offer_host.dart';

class App extends StatelessWidget {
  /// Integration builds run with reduced motion; a test of an animation turns
  /// that off. Read only when [kQaIntegrationTestMode] is set.
  @visibleForTesting
  static bool qaReducedMotion = true;

  static Future<void> runner({
    bool debugErrors = false,
    bool useSentryWidget = false,
  }) async {
    FlutterNativeSplash.preserve(
      widgetsBinding: TenturaWidgetsBinding.ensureInitialized(),
    );
    // Web: start the emoji fallback font download before startup work (#410).
    warmUpEmojiFallbackFont();
    assertWebBuildConfig();
    // Portrait on phone-sized native windows; PWA uses manifest.json. See docs/tentura-design-system.md § Orientation policy.
    await applyInitialOrientationPolicy();
    Object? bootError;
    if (!await bootDependencies(
      configure: configureDependencies,
      report: (error, stackTrace) {
        bootError = error;
        reportBootFailure(error, stackTrace);
      },
      // Start global FCM registration (permission, token, server upload).
      afterConfigure: () {
        GetIt.I<FcmCubit>();
        fcmLog('App: FcmCubit resolved at startup');
      },
    )) {
      // Startup failed: say so with a Reload action instead of leaving the
      // splash up forever (#674).
      FlutterNativeSplash.remove();
      final failure = BootFailureApp(error: bootError);
      _runAppWithErrorHandling(
        useSentryWidget ? SentryWidget(child: failure) : failure,
      );
      return;
    }
    FlutterNativeSplash.remove();
    // Web (non-prod): defer ensureSemantics() until after layout is stable. A single
    // post-frame tick can still race deep-link / first-frame pointer delivery; two
    // ticks avoids hit-testing the root Semantics node before constraints exist.
    // Disabled in release / ENV=prod — see [kEnableWebSemantics].
    // Skipped in integration-test mode: the handle is never disposed, which
    // fails flutter_test's end-of-test SemanticsHandle verification.
    if (kEnableWebSemantics &&
        (!kQaIntegrationTestMode || kQaWebDriverSemantics)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          SemanticsBinding.instance.ensureSemantics();
          restoreTextInputFocusAfterSemanticsBlur();
        });
      });
    }

    if (debugErrors) {
      installDebugErrorHandlers();
    }

    Widget appWidget = const Globals(
      child: LifecycleHandler(
        child: TabAttentionScope(
          child: App(),
        ),
      ),
    );

    if (debugErrors) {
      appWidget = DebugErrorOverlay(child: appWidget);
    }

    if (useSentryWidget) {
      appWidget = SentryWidget(child: appWidget);
    }

    _runAppWithErrorHandling(appWidget);
  }

  static void _runAppWithErrorHandling(Widget app) {
    runApp(app);
  }

  const App({super.key});

  @override
  Widget build(BuildContext context) {
    if (kDebugMode) {
      return ValueListenableBuilder<bool>(
        valueListenable: ConstellationPerf.hudEnabled,
        builder: (context, enabled, child) => _buildApp(context),
      );
    }
    return _buildApp(context);
  }

  Widget _buildApp(BuildContext context) =>
      BlocSelector<
        SettingsCubit,
        SettingsState,
        ({ThemeMode themeMode, Locale? locale})
      >(
        bloc: GetIt.I<SettingsCubit>(),
        selector: (state) => (
          themeMode: state.themeMode,
          locale: state.resolvedAppLocale,
        ),
        builder: (_, selected) {
          final router = GetIt.I<RootRouter>();
          return MaterialApp.router(
            title: kAppTitle,
            themeMode: selected.themeMode,
            locale: selected.locale,
            scaffoldMessengerKey: snackbarKey,
            debugShowCheckedModeBanner: false,
            showPerformanceOverlay:
                kDebugMode && ConstellationPerf.hudEnabled.value,
            theme: TenturaTheme.light(),
            darkTheme: TenturaTheme.dark(),
            routerConfig: router.config(
              deepLinkBuilder: router.deepLinkBuilder,
              deepLinkTransformer: router.deepLinkTransformer,
              reevaluateListenable: router.reevaluateListenable,
              // One observer instance per Navigator. Nested AutoRouter inherits
              // observers from ancestors; GetIt singleton caused observer.navigator
              // assertion failures on nested stacks (e.g. web).
              navigatorObservers: () => [
                SentryNavigatorObserver(),
                ClearSnackBarsOnPushObserver(),
              ],
            ),
            supportedLocales: L10n.supportedLocales,
            localizationsDelegates: L10n.localizationsDelegates,
            onGenerateTitle: (context) =>
                L10n.of(context)?.appTitle ?? kAppTitle,
            builder: (context, child) {
              if (child == null) {
                return const SizedBox();
              }
              // #660: names stored as the server placeholder read in the
              // app language (Profile.shownName).
              final l10n = L10n.of(context);
              if (l10n != null) {
                setNewMemberDisplayNameLabel(l10n.newMemberDisplayName);
              }
              // Live web integration bindings do not honor
              // FakeAccessibilityFeatures; force reduced motion so repeating
              // progress/attention animations cannot hang pumpAndSettle.
              final content = MultiBlocProvider(
                providers: [
                  BlocProvider.value(
                    value: GetIt.I<ScreenCubit>(),
                  ),
                  BlocProvider.value(
                    value: GetIt.I<SettingsCubit>(),
                  ),
                  BlocProvider.value(
                    value: GetIt.I<AuthCubit>(),
                  ),
                  BlocProvider.value(
                    value: GetIt.I<ProfileCubit>(),
                  ),
                  BlocProvider.value(
                    value: GetIt.I<PresenceCubit>(),
                  ),
                  BlocProvider.value(
                    value: GetIt.I<AppUpdateCubit>(),
                  ),
                  BlocProvider.value(
                    value: GetIt.I<RealtimeStatusCubit>(),
                  ),
                ],
                child: MultiBlocListener(
                  listeners: [
                    BlocListener<AuthCubit, AuthState>(
                      listenWhen: (previous, current) =>
                          previous.currentAccountId != current.currentAccountId,
                      listener: (context, state) {
                        // ignore: discarded_futures
                        Sentry.configureScope((scope) {
                          final accountId = state.currentAccountId;
                          if (accountId.isEmpty) {
                            scope.setUser(null);
                          } else {
                            scope.setUser(SentryUser(id: accountId));
                          }
                        });
                      },
                    ),
                    BlocListener<AppUpdateCubit, AppUpdateState>(
                      listenWhen: (previous, current) =>
                          previous.updateAvailable != current.updateAvailable ||
                          previous.dismissed != current.dismissed,
                      listener: (context, state) {
                        final messenger = ScaffoldMessenger.maybeOf(context);
                        if (messenger == null || l10n == null) {
                          return;
                        }
                        if (!state.updateAvailable || state.dismissed) {
                          messenger.clearMaterialBanners();
                          return;
                        }
                        messenger
                          ..clearMaterialBanners()
                          ..showMaterialBanner(
                            MaterialBanner(
                              content: Text(
                                kIsWeb
                                    ? l10n.appUpdateBannerWeb
                                    : l10n.appUpdateBannerNative,
                              ),
                              actions: [
                                if (kIsWeb)
                                  TextButton(
                                    onPressed: reloadWebApp,
                                    child: Text(l10n.appUpdateBannerRefresh),
                                  ),
                                TextButton(
                                  onPressed: () =>
                                      context.read<AppUpdateCubit>().dismiss(),
                                  child: Text(l10n.buttonDismiss),
                                ),
                              ],
                            ),
                          );
                      },
                    ),
                  ],
                  child: UiEffectHandler(
                    effects: GetIt.I<UiEffectPort>(),
                    child: TenturaResponsiveScope(
                      child: ChosenChatBackground(
                        child: RealtimeStatusPresenter(
                          child: TabAttentionBaseTitleReporter(
                            child: AuthRecoveryListener(
                              child: kPhantomsEnabled
                                  ? JoinerReviewHost(
                                      router: router,
                                      child: child,
                                    )
                                  : child,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
              // Keyboard focus ring over every route, dialogs included (#499).
              final focused = TenturaFocusRing(
                child: NotificationOfferHost(
                  navigatorKey: router.navigatorKey,
                  child: content,
                ),
              );
              if (!kQaIntegrationTestMode) {
                return focused;
              }
              return MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  disableAnimations: App.qaReducedMotion,
                ),
                child: focused,
              );
            },
          );
        },
      );
}
