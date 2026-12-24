import 'package:flutter/material.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../bloc/beacon_view_state.dart';

class BeaconUnavailableBody extends StatelessWidget {
  const BeaconUnavailableBody({
    required this.load,
    required this.onRetry,
    required this.onGoBack,
    super.key,
  }) : _isPost = false;

  BeaconUnavailableBody.post({
    required String? authorName,
    required this.onRetry,
    required this.onGoBack,
    super.key,
  }) : load = BeaconViewUnavailable(authorName: authorName),
       _isPost = true;

  final BeaconViewLoad load;
  final bool _isPost;
  final VoidCallback onRetry;
  final VoidCallback onGoBack;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final (title, body) = _isPost
        ? (l10n.postViewUnavailableTitle, l10n.postViewUnavailableBody)
        : (l10n.beaconHudBeaconUnavailable, l10n.beaconViewUnavailableBody);
    final author = switch (load) {
      BeaconViewUnavailable(:final authorName) => authorName,
      _ => null,
    };
    return TenturaEmptyState(
      icon: Icons.error_outline,
      iconTone: TenturaTone.danger,
      title: title,
      body: body,
      extraContent: author == null
          ? null
          : TenturaMetaText(l10n.beaconViewAuthorLine(author)),
      actionLabel: l10n.myWorkRetry,
      onAction: onRetry,
      secondaryActionLabel: l10n.beaconViewErrorGoBack,
      onSecondaryAction: onGoBack,
    );
  }
}
