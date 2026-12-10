import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

/// Full-width "couldn't refresh" banner over the updates feed.
class UpdatesRefreshErrorBanner extends StatelessWidget {
  const UpdatesRefreshErrorBanner({
    required this.onRetry,
    super.key,
  });

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    return Material(
      color: Theme.of(context).colorScheme.errorContainer,
      child: TenturaNotice.bar(
        tone: TenturaTone.danger,
        icon: Icons.cloud_off_outlined,
        message: l10n.updatesRefreshFailedBanner,
        actionLabel: l10n.myWorkRetry,
        onAction: onRetry,
      ),
    );
  }
}

/// The "couldn't refresh" line with a Retry action, unboxed: used inline in
/// the inbox activity stream.
class UpdatesRefreshErrorRow extends StatelessWidget {
  const UpdatesRefreshErrorRow({
    required this.onRetry,
    super.key,
  });

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: tt.listRowPadding.left,
        vertical: tt.tightGap,
      ),
      child: TenturaNotice(
        tone: TenturaTone.warn,
        icon: Icons.cloud_off_outlined,
        message: l10n.updatesRefreshFailedBanner,
        actionLabel: l10n.myWorkRetry,
        onAction: onRetry,
      ),
    );
  }
}
