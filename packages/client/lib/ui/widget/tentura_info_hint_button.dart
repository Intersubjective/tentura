import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/tentura_focus_semantics.dart';

/// Info button that opens [fullText] in a dialog or a supplied explanation.
class TenturaInfoHintButton extends StatelessWidget {
  const TenturaInfoHintButton({
    required this.fullText,
    this.semanticsLabel,
    super.key,
  }) : onPressed = null;

  /// A neutral, standard-size info button for an existing explanation.
  const TenturaInfoHintButton.action({
    required String label,
    required VoidCallback this.onPressed,
    super.key,
  }) : fullText = label,
       semanticsLabel = null;

  final String fullText;
  final VoidCallback? onPressed;

  /// Screen reader label; defaults to [fullText].
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final onPressed = this.onPressed;
    final isCompact = onPressed == null;
    final color = isCompact ? tt.textMuted : tt.icon;
    final label = semanticsLabel ?? fullText;

    void open() {
      unawaited(
        showDialog<void>(
          context: context,
          builder: (ctx) {
            final dialogTt = ctx.tt;
            return AlertDialog(
              constraints: BoxConstraints(
                maxWidth: dialogTt.contentMaxWidth ?? 560,
              ),
              content: SingleChildScrollView(
                child: Text(
                  fullText,
                  style: Theme.of(ctx).textTheme.bodyMedium,
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: Text(l10n.buttonDismiss),
                ),
              ],
            );
          },
        ),
      );
    }

    final activate = onPressed ?? open;
    // Its own node (container), with the IconButton's node folded in: a
    // non-container `button` wrapper merged up into the nearest ancestor
    // node and turned the whole surrounding area (e.g. a sheet's scroll
    // view) into one button, hiding its contents from web a11y (#360).
    // #415: it also carries the IconButton's focus state, so Tab shows on
    // the web.
    return TenturaFocusSemantics(
      builder: (_, focused) => Semantics(
        container: true,
        button: true,
        focused: focused,
        label: label,
        onTap: activate,
        excludeSemantics: true,
        child: IconButton(
          tooltip: fullText,
          visualDensity: isCompact
              ? VisualDensity.compact
              : VisualDensity.standard,
          padding: EdgeInsets.zero,
          constraints: BoxConstraints(
            minWidth: isCompact ? tt.buttonHeight : kMinInteractiveDimension,
            minHeight: isCompact ? tt.buttonHeight : kMinInteractiveDimension,
          ),
          onPressed: activate,
          icon: Icon(
            Icons.info_outline,
            size: isCompact ? tt.iconSize * 0.85 : tt.iconSize,
            color: color,
          ),
        ),
      ),
    );
  }
}
