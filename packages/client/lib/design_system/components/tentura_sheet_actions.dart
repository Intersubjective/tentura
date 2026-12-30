import 'package:flutter/material.dart';

import 'package:tentura/ui/widget/one_node_button.dart';

import '../tentura_spacing.dart';
import '../tentura_text.dart';
import '../tentura_theme.dart';
import '../tentura_tokens.dart';
import '../tentura_window_class.dart';

/// Buttons fill the width only on a phone and inside a narrow side pane;
/// anywhere else they are as wide as their label.
bool tenturaActionsFill(BuildContext context, double width) =>
    context.windowClass == WindowClass.compact ||
    width <= TenturaSpacing.supportingPaneWidth;

/// Commands that end a card or a panel, main command first: a stretched column
/// where [tenturaActionsFill] says so, content-sized buttons in a row
/// elsewhere. A decision with Cancel uses [TenturaSheetActions].
class TenturaActionGroup extends StatelessWidget {
  const TenturaActionGroup({
    required this.children,
    this.alignment = WrapAlignment.start,
    super.key,
  });

  final List<Widget> children;

  /// [WrapAlignment.end] is for a dialog footer: it also puts the main
  /// command last, at the outer edge.
  final WrapAlignment alignment;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    return LayoutBuilder(
      builder: (context, constraints) =>
          tenturaActionsFill(context, constraints.maxWidth)
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            )
          : SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: alignment,
                spacing: tt.rowGap,
                runSpacing: tt.iconTextGap,
                children: alignment == WrapAlignment.end
                    ? children.reversed.toList()
                    : children,
              ),
            ),
    );
  }
}

/// Footer for sheets and dialogs that end in a decision: a quiet Cancel text
/// button beside the primary button, on one row. The primary button expands on
/// a phone; in a wide dialog both sit at the end, as wide as their labels.
///
/// Replaces the stacked "centred Cancel over a full-width primary" footer that
/// read as two separate rows and put Cancel where the eye lands first.
class TenturaSheetActions extends StatelessWidget {
  const TenturaSheetActions({
    required this.primaryLabel,
    required this.onPrimary,
    this.cancelLabel,
    this.onCancel,
    this.primaryKey,
    this.primaryIdentifier,
    this.destructive = false,
    this.outlined = false,
    this.stackLargeText = false,
    super.key,
  });

  final String primaryLabel;

  /// `null` disables the primary button (e.g. a required field is empty).
  final VoidCallback? onPrimary;

  final String? cancelLabel;
  final VoidCallback? onCancel;
  final Key? primaryKey;

  /// Exposes the label, action, and identifier on a single semantics node.
  final String? primaryIdentifier;

  /// Paints the primary button in the error role (decline, delete, remove).
  final bool destructive;

  /// Outlines the primary button in brand ink instead of filling it.
  final bool outlined;

  /// Puts the actions below each other at large text sizes, where a third of
  /// the row would break the words of [cancelLabel].
  final bool stackLargeText;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final buttonPadding = EdgeInsets.symmetric(
      horizontal: tt.buttonHPadding,
    ).horizontal;
    final cancel = cancelLabel;
    final identifier = primaryIdentifier;
    final scheme = Theme.of(context).colorScheme;
    final primary = outlined
        ? OutlinedButton(
            key: primaryKey,
            onPressed: onPrimary,
            style: OutlinedButton.styleFrom(
              textStyle: TenturaText.command(scheme.primary),
              side: onPrimary == null
                  ? null
                  : BorderSide(color: scheme.primary),
            ),
            child: Text(primaryLabel),
          )
        : FilledButton(
            key: primaryKey,
            onPressed: onPrimary,
            style: destructive
                ? TenturaButtonStyles.destructive(context)
                : null,
            child: Text(primaryLabel),
          );
    final primaryAction = identifier == null
        ? primary
        : OneNodeButton(
            identifier: identifier,
            enabled: onPrimary != null,
            label: primaryLabel,
            onTap: onPrimary,
            child: primary,
          );
    if (stackLargeText &&
        cancel != null &&
        MediaQuery.textScalerOf(context).scale(1) > 1.3) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: tt.rowGap,
        children: [
          primaryAction,
          TextButton(
            onPressed: onCancel,
            child: Text(cancel, textAlign: TextAlign.center),
          ),
        ],
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final fill = tenturaActionsFill(context, constraints.maxWidth);
        return Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (cancel != null) ...[
              // Give Cancel one third of the space for labels, after reserving
              // padding for both buttons and the gap between them.
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth:
                      (constraints.maxWidth - tt.rowGap + buttonPadding) / 3,
                ),
                child: TextButton(
                  onPressed: onCancel,
                  child: Text(cancel, textAlign: TextAlign.center),
                ),
              ),
              SizedBox(width: tt.rowGap),
            ],
            if (fill)
              Expanded(child: primaryAction)
            else
              Flexible(child: primaryAction),
          ],
        );
      },
    );
  }
}
