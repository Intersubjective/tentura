import 'package:flutter/material.dart';

import 'package:tentura/ui/l10n/l10n.dart';

/// Explains why a Request with a committer cannot be deleted.
class BeaconDeleteDialog extends StatelessWidget {
  static Future<bool?> show(
    BuildContext context, {
    Future<void> Function()? onArchive,
  }) => showAdaptiveDialog<bool>(
    context: context,
    builder: (_) => BeaconDeleteDialog(onArchive: onArchive),
  );

  const BeaconDeleteDialog({this.onArchive, super.key});

  final Future<void> Function()? onArchive;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final archive = onArchive;
    return AlertDialog.adaptive(
      title: Text(l10n.beaconDeleteBlockedTitle),
      content: Text(l10n.beaconDeleteBlockedBody),
      actions: [
        if (archive != null)
          TextButton(
            onPressed: () async {
              Navigator.of(context).pop();
              await archive();
            },
            child: Text(l10n.myWorkArchive),
          ),
        TextButton(
          onPressed: Navigator.of(context).pop,
          child: Text(l10n.buttonOk),
        ),
      ],
    );
  }
}
