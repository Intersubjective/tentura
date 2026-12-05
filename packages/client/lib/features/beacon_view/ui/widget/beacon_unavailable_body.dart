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
  });

  final BeaconViewLoad load;
  final VoidCallback onRetry;
  final VoidCallback onGoBack;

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
              l10n.beaconHudBeaconUnavailable,
              style: theme.textTheme.titleMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            SizedBox(height: tt.rowGap),
            Text(
              l10n.beaconViewUnavailableBody,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            if (load case BeaconViewUnavailable(authorName: final String name))
              Padding(
                padding: EdgeInsets.only(top: tt.rowGap),
                child: TenturaMetaText(l10n.beaconViewAuthorLine(name)),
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
