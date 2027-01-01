import 'package:flutter/material.dart';

import '../tentura_spacing.dart';
import '../tentura_theme.dart';
import 'tentura_modal_keyboard.dart';

/// Confirm/cancel dialog with the filled confirm action last by default.
class TenturaConfirmDialog extends StatelessWidget {
  const TenturaConfirmDialog({
    this.title,
    this.content,
    this.extraContent,
    this.confirmLabel,
    this.cancelLabel,
    this.destructive = false,
    this.acknowledgeOnly = false,
    this.confirmKey,
    this.confirmIdentifier,
    this.cancelIdentifier,
    this.onDecision,
    this.semanticLabel,
    this.emphasizeCancel = false,
    this.adaptive = true,
    super.key,
  });

  final String? title;
  final String? content;
  final Widget? extraContent;
  final String? confirmLabel;
  final String? cancelLabel;
  final bool destructive;
  final bool acknowledgeOnly;
  final Key? confirmKey;
  final String? confirmIdentifier;
  final String? cancelIdentifier;
  final ValueChanged<bool>? onDecision;

  /// Explicit accessible name for the dialog, including when it has no title.
  final String? semanticLabel;

  /// Puts the filled "keep" action last for non-destructive discard prompts.
  final bool emphasizeCancel;

  /// Set to false to retain a Material route and its barrier dismissal on Apple
  /// platforms when replacing an existing Material dialog.
  final bool adaptive;

  // AlertDialog.adaptive does not forward the label to CupertinoAlertDialog.
  bool get _useAdaptive => adaptive && semanticLabel == null;

  static Future<bool?> show({
    required BuildContext context,
    String? title,
    String? content,
    Widget? extraContent,
    String? confirmLabel,
    String? cancelLabel,
    bool destructive = false,
    bool acknowledgeOnly = false,
    Key? confirmKey,
    String? semanticLabel,
    bool emphasizeCancel = false,
    bool adaptive = true,
    bool useRootNavigator = false,
  }) async {
    final opener = FocusManager.instance.primaryFocus;
    final dialog = TenturaConfirmDialog(
      title: title,
      content: content,
      extraContent: extraContent,
      confirmLabel: confirmLabel,
      cancelLabel: cancelLabel,
      destructive: destructive,
      acknowledgeOnly: acknowledgeOnly,
      confirmKey: confirmKey,
      semanticLabel: semanticLabel,
      emphasizeCancel: emphasizeCancel,
      adaptive: adaptive,
    );
    final showDialogRoute = dialog._useAdaptive
        ? showAdaptiveDialog<bool>
        : showDialog<bool>;
    final result = await showDialogRoute(
      context: context,
      useRootNavigator: useRootNavigator,
      requestFocus: true,
      builder: (_) => TenturaModalKeyboard(escapeCancels: true, child: dialog),
    );
    // A caller can disable its opener while awaiting the decision. Restore
    // focus after the caller has rebuilt with that control enabled again.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      restoreTenturaModalFocus(opener);
    });
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = MaterialLocalizations.of(context);
    final theme = Theme.of(context);
    final cancelText = Text(cancelLabel ?? l10n.cancelButtonLabel);
    final confirmText = Text(confirmLabel ?? l10n.okButtonLabel);
    final keepEmphasized = emphasizeCancel && !destructive && !acknowledgeOnly;
    void decide(bool confirmed) {
      final callback = onDecision;
      if (callback == null) {
        Navigator.of(context).pop(confirmed);
      } else {
        callback(confirmed);
      }
    }

    void cancel() => decide(false);
    void confirm() => decide(true);

    final buttons = keepEmphasized
        ? [
            TextButton(key: confirmKey, onPressed: confirm, child: confirmText),
            FilledButton(autofocus: true, onPressed: cancel, child: cancelText),
          ]
        : [
            if (!acknowledgeOnly)
              TextButton(autofocus: true, onPressed: cancel, child: cancelText),
            FilledButton(
              key: confirmKey,
              style: destructive
                  ? TenturaButtonStyles.destructive(context)
                  : null,
              onPressed: confirm,
              child: confirmText,
            ),
          ];

    final title = this.title;
    final content = this.content;
    final titleWidget = title == null ? null : Text(title);
    final text = content == null
        ? null
        : Text(content, style: theme.textTheme.bodyMedium);
    final contentWidget = text == null || extraContent == null
        ? text ?? extraContent
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [text, ?extraContent],
          );
    const constraints = BoxConstraints(
      maxWidth: TenturaSpacing.dialogMaxWidth,
    );
    // Call the constructors directly so their optional defaults are retained
    // on Flutter web (DDC loses the defaults on the conditional tear-off).
    final identifiers = acknowledgeOnly
        ? [confirmIdentifier]
        : keepEmphasized
        ? [confirmIdentifier, cancelIdentifier]
        : [cancelIdentifier, confirmIdentifier];
    final actions = [
      for (final (index, button) in buttons.indexed)
        if (identifiers[index] case final identifier?)
          Semantics(identifier: identifier, child: button)
        else
          button,
    ];
    return _useAdaptive
        ? AlertDialog.adaptive(
            constraints: constraints,
            // A long content, like a quoted text, can be read to its end.
            scrollable: true,
            title: titleWidget,
            content: contentWidget,
            actions: actions,
          )
        : AlertDialog(
            constraints: constraints,
            scrollable: true,
            title: titleWidget,
            content: contentWidget,
            semanticLabel: semanticLabel,
            actions: actions,
          );
  }
}
