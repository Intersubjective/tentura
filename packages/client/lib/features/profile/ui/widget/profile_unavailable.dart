import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/widget/screen_load_error_panel.dart';

/// Shared empty state for links that could not resolve a person.
Widget buildProfileUnavailable(
  BuildContext context, {
  required Object error,
  required Future<void> Function() onRetry,
}) {
  final l10n = L10n.of(context)!;
  final retryable = isTransientScreenLoadFailure(error);
  return TenturaEmptyState(
    icon: Icons.error_outline,
    iconTone: TenturaTone.danger,
    title: l10n.profileUnavailableTitle,
    body: l10n.profileUnavailableBody,
    actionLabel: retryable ? l10n.myWorkRetry : null,
    onAction: retryable ? () => unawaited(onRetry()) : null,
    secondaryActionLabel: l10n.beaconViewErrorGoBack,
    onSecondaryAction: () => unawaited(GetIt.I<AppNavigator>().popOrGoHome()),
  );
}
