import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../../domain/entity/notification_settings.dart';
import '../bloc/notification_settings_cubit.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/ui/widget/auto_leading_with_fallback.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/notification/ui/widget/notification_explain_sheet.dart';
import 'package:tentura/features/notification/ui/widget/notification_permission_device_tile.dart';
import 'package:tentura/features/notification/ui/bloc/fcm_cubit.dart';
import 'package:tentura/features/notification/ui/bloc/fcm_state.dart';

@RoutePage()
class NotificationSettingsScreen extends StatelessWidget
    implements AutoRouteWrapper {
  const NotificationSettingsScreen({super.key});

  @override
  Widget wrappedRoute(BuildContext context) => BlocProvider(
    create: (_) {
      final cubit = NotificationSettingsCubit();
      unawaited(cubit.fetch());
      return cubit;
    },
    child: this,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final push = GetIt.I.maybeGet<FcmCubit>();
    return HomeRailFrame(
      selectedTab: HomeTab.me,
      child: Scaffold(
        appBar: TenturaTopBar.of(
          context,
          leading: const AutoLeadingWithFallback(fallbackPath: kPathSettings),
          title: Text(l10n.notificationSettings),
        ),
        body: BlocBuilder<NotificationSettingsCubit, NotificationSettingsState>(
          builder: (context, state) {
            if (state.isLoading) {
              return const Center(child: TenturaCircularProgress());
            }
            final cubit = context.read<NotificationSettingsCubit>();
            final s = state.settings;
            // Rows share the section headers' start inset (screenHPadding),
            // not ListTile's fixed 16 — 8 px apart on expanded windows.
            return TenturaContentColumn(
              child: ListTileTheme.merge(
                contentPadding: EdgeInsets.symmetric(
                  horizontal: context.tt.screenHPadding,
                ),
                child: ListView(
                  children: [
                    TenturaSectionHeader(
                      spacing: SectionSpacing.separated,
                      label: l10n.notificationSettingsPush,
                      inset: true,
                    ),
                    if (push != null)
                      BlocSelector<FcmCubit, FcmState, bool>(
                        bloc: push,
                        selector: (state) => state.pushEnabled,
                        builder: (context, enabled) => Semantics(
                          identifier: 'privacy-push-notifications',
                          child: SwitchListTile(
                            title: Text(l10n.settingsPushChoice),
                            value: enabled,
                            onChanged: (value) => unawaited(
                              value &&
                                      push.state.permissionStatus ==
                                          NotificationPermissionStatus
                                              .notDetermined
                                  ? showNotificationExplainSheet(context, push)
                                  : push.setPushEnabled(value),
                            ),
                          ),
                        ),
                      ),
                    const NotificationPermissionDeviceTile(),
                    for (final c in NotificationSettingsCategory.values.where(
                      (category) =>
                          category !=
                          NotificationSettingsCategory.postsSharedWithMe,
                    ))
                      SwitchListTile(
                        title: Text(_categoryLabel(l10n, c)),
                        subtitle: Text(_categoryDesc(l10n, c)),
                        value: s.isEnabled(c, email: false),
                        onChanged: (v) => cubit.setChannelCategory(
                          category: c,
                          email: false,
                          enabled: v,
                        ),
                      ),
                    const TenturaHairlineDivider(),
                    TenturaSectionHeader(
                      spacing: SectionSpacing.separated,
                      label: l10n.notificationSettingsEmail,
                      inset: true,
                    ),
                    for (final c in NotificationSettingsCategory.values)
                      SwitchListTile(
                        title: Text(_categoryLabel(l10n, c)),
                        value: s.isEnabled(c, email: true),
                        onChanged: (v) => cubit.setChannelCategory(
                          category: c,
                          email: true,
                          enabled: v,
                        ),
                      ),
                    const TenturaHairlineDivider(),
                    TenturaSectionHeader(
                      spacing: SectionSpacing.separated,
                      label: l10n.notificationSettingsInApp,
                      inset: true,
                    ),
                    Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: context.tt.screenHPadding,
                      ),
                      child: Text(
                        l10n.notificationSettingsInAppMandatory,
                        style: TenturaText.bodySmall(context.tt.textMuted),
                      ),
                    ),
                    for (final value in InAppNotificationClass.values)
                      SwitchListTile(
                        title: Text(_inAppLabel(l10n, value)),
                        subtitle: Text(_inAppDescription(l10n, value)),
                        value: !s.mutedInAppEventClasses.contains(value),
                        onChanged: (enabled) => cubit.setInAppClass(
                          value: value,
                          muted: !enabled,
                        ),
                      ),
                    const TenturaHairlineDivider(),
                    TenturaSectionHeader(
                      spacing: SectionSpacing.separated,
                      label: l10n.notificationDigest,
                      inset: true,
                    ),
                    RadioGroup<NotificationDigestCadence>(
                      groupValue: s.emailDigest,
                      onChanged: (v) => v == null ? null : cubit.setDigest(v),
                      child: Column(
                        children: [
                          for (final cadence
                              in NotificationDigestCadence.values)
                            RadioListTile<NotificationDigestCadence>(
                              title: Text(_digestLabel(l10n, cadence)),
                              value: cadence,
                            ),
                        ],
                      ),
                    ),
                    // Shown off while the digest is off, so it never promises
                    // mail; the stored opt-in is kept.
                    SwitchListTile(
                      title: Text(l10n.notificationStatementReviews),
                      subtitle: Text(
                        s.emailDigest == NotificationDigestCadence.off
                            ? l10n.notificationStatementReviewsDigestOff
                            : l10n.notificationStatementReviewsDesc,
                      ),
                      value:
                          s.emailDigest != NotificationDigestCadence.off &&
                          s.statementReviewDigest,
                      onChanged: s.emailDigest == NotificationDigestCadence.off
                          ? null
                          : cubit.setStatementReviewDigest,
                    ),
                    const TenturaHairlineDivider(),
                    TenturaSectionHeader(
                      spacing: SectionSpacing.separated,
                      label: l10n.notificationQuietHours,
                      inset: true,
                    ),
                    _QuietHoursControls(settings: s),
                    const TenturaHairlineDivider(),
                    SwitchListTile(
                      title: Text(l10n.notificationLockScreen),
                      subtitle: Text(l10n.notificationLockScreenDesc),
                      value: s.lockScreenSafe,
                      onChanged: cubit.setLockScreenSafe,
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  static String _categoryLabel(
    L10n l10n,
    NotificationSettingsCategory c,
  ) => switch (c) {
    NotificationSettingsCategory.asksOfMe => l10n.notificationCatAsksOfMe,
    NotificationSettingsCategory.unblocksMe => l10n.notificationCatUnblocksMe,
    NotificationSettingsCategory.coordination =>
      l10n.notificationCatCoordination,
    NotificationSettingsCategory.connections => l10n.notificationCatConnections,
    NotificationSettingsCategory.ambient => l10n.notificationCatAmbient,
    NotificationSettingsCategory.postsSharedWithMe =>
      l10n.notificationCatPostsSharedWithMe,
  };

  static String _categoryDesc(L10n l10n, NotificationSettingsCategory c) =>
      switch (c) {
        NotificationSettingsCategory.asksOfMe =>
          l10n.notificationCatAsksOfMeDesc,
        NotificationSettingsCategory.unblocksMe =>
          l10n.notificationCatUnblocksMeDesc,
        NotificationSettingsCategory.coordination =>
          l10n.notificationCatCoordinationDesc,
        NotificationSettingsCategory.connections =>
          l10n.notificationCatConnectionsDesc,
        NotificationSettingsCategory.ambient => l10n.notificationCatAmbientDesc,
        NotificationSettingsCategory.postsSharedWithMe =>
          l10n.notificationCatPostsSharedWithMe,
      };

  static String _digestLabel(L10n l10n, NotificationDigestCadence c) =>
      switch (c) {
        NotificationDigestCadence.off => l10n.notificationDigestOff,
        NotificationDigestCadence.daily => l10n.notificationDigestDaily,
        NotificationDigestCadence.weekly => l10n.notificationDigestWeekly,
      };

  static String _inAppLabel(L10n l10n, InAppNotificationClass value) =>
      switch (value) {
        InAppNotificationClass.coordinationChurn =>
          l10n.notificationSettingsInAppCoordination,
        InAppNotificationClass.requestProgress =>
          l10n.notificationSettingsInAppRequestProgress,
      };

  static String _inAppDescription(L10n l10n, InAppNotificationClass value) =>
      switch (value) {
        InAppNotificationClass.coordinationChurn =>
          l10n.notificationSettingsInAppCoordinationDesc,
        InAppNotificationClass.requestProgress =>
          l10n.notificationSettingsInAppRequestProgressDesc,
      };
}

class _QuietHoursControls extends StatelessWidget {
  const _QuietHoursControls({required this.settings});

  final NotificationSettings settings;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final cubit = context.read<NotificationSettingsCubit>();
    return Column(
      children: [
        SwitchListTile(
          title: Text(l10n.notificationQuietHoursEnable),
          value: settings.hasQuietHours,
          onChanged: (v) => unawaited(
            v
                // Default 22:00 → 07:00 local.
                ? cubit.setQuietHours(startMinute: 22 * 60, endMinute: 7 * 60)
                : cubit.clearQuietHours(),
          ),
        ),
        if (settings.hasQuietHours) ...[
          ListTile(
            title: Text(l10n.notificationQuietHoursFrom),
            trailing: Text(_fmt(settings.quietHoursStart!)),
            onTap: () => _pick(context, isStart: true),
          ),
          ListTile(
            title: Text(l10n.notificationQuietHoursTo),
            trailing: Text(_fmt(settings.quietHoursEnd!)),
            onTap: () => _pick(context, isStart: false),
          ),
        ],
      ],
    );
  }

  Future<void> _pick(BuildContext context, {required bool isStart}) async {
    final cubit = context.read<NotificationSettingsCubit>();
    final current = isStart
        ? settings.quietHoursStart!
        : settings.quietHoursEnd!;
    final picked = await showAppTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: current ~/ 60, minute: current % 60),
    );
    if (picked == null) {
      return;
    }
    final minutes = picked.hour * 60 + picked.minute;
    await cubit.setQuietHours(
      startMinute: isStart ? minutes : settings.quietHoursStart!,
      endMinute: isStart ? settings.quietHoursEnd! : minutes,
    );
  }

  static String _fmt(int minutes) {
    final h = (minutes ~/ 60).toString().padLeft(2, '0');
    final m = (minutes % 60).toString().padLeft(2, '0');
    return '$h:$m';
  }
}
