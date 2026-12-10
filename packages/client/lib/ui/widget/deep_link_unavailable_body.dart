import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

/// Retry / go-back panel for deep links to a person or request that no longer
/// resolves (deleted, erased, or inaccessible) — not a transient load failure.
class DeepLinkUnavailableBody extends StatelessWidget {
  const DeepLinkUnavailableBody({
    required this.title,
    required this.body,
    required this.onRetry,
    required this.onGoBack,
    this.footer,
    super.key,
  });

  final String title;
  final String body;
  final VoidCallback onRetry;
  final VoidCallback onGoBack;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tt = context.tt;
    final l10n = L10n.of(context)!;
    return Center(
      child: Padding(
        padding: EdgeInsets.all(tt.screenHPadding),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline,
              size: tt.iconSize * 2,
              color: scheme.error,
            ),
            SizedBox(height: tt.sectionGap),
            Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            SizedBox(height: tt.rowGap),
            Text(
              body,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            if (footer != null)
              Padding(
                padding: EdgeInsets.only(top: tt.rowGap),
                child: footer,
              ),
            SizedBox(height: tt.sectionGap),
            FilledButton(
              onPressed: onRetry,
              child: Text(l10n.myWorkRetry),
            ),
            TextButton(
              onPressed: onGoBack,
              child: Text(l10n.beaconViewErrorGoBack),
            ),
          ],
        ),
      ),
    );
  }
}
