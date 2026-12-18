import 'package:flutter/material.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

/// Builds the shared copy action from the standard text and icon controls.
Widget buildInviteCopyLinkButton(
  BuildContext context, {
  required String name,
  required double rowWidth,
  required VoidCallback? onPressed,
}) {
  final l10n = L10n.of(context)!;
  final label = l10n.personCopyLinkFor(name);
  return Semantics(
    container: true,
    child: rowWidth >= 400
        ? TenturaTextAction(
            label: l10n.personCopyLink,
            semanticsLabel: label,
            minInteractive: true,
            onPressed: onPressed,
          )
        : SizedBox.square(
            dimension: kMinInteractiveDimension,
            child: Tooltip(
              message: label,
              excludeFromSemantics: true,
              child: IconButton(
                onPressed: onPressed,
                icon: Icon(Icons.content_copy, semanticLabel: label),
              ),
            ),
          ),
  );
}
