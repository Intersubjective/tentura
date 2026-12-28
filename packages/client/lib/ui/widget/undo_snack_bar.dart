import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_tokens.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';

/// How long an Undo bar stays up unless the caller says otherwise.
const kUndoSnackBarDuration = Duration(seconds: 10);

/// What a person can press in a snack bar.
typedef SnackBarChoice = ({String label, VoidCallback onPressed});

/// Shows [text] with an Undo action that calls [onUndo] once.
///
/// Stays [duration] (10 s, longer than an ordinary bar so the person has time
/// to notice what happened and take it back).
ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? showUndoSnackBar(
  BuildContext? context, {
  required String text,
  required VoidCallback onUndo,
  Duration duration = kUndoSnackBarDuration,
  AnimationStyle? animationStyle,
  ScaffoldMessengerState? messenger,
  String? undoLabel,
}) {
  final resolved = messenger ?? resolveSnackBarMessenger(context);
  if (resolved == null) return null;
  final resolvedUndoLabel =
      undoLabel ?? (context == null ? null : L10n.of(context)?.peopleTagsUndo);
  if (resolvedUndoLabel == null) return null;
  resolved.clearSnackBars();
  return showChoicesSnackBar(
    resolved,
    text: text,
    choices: [(label: resolvedUndoLabel, onPressed: onUndo)],
    duration: duration,
    animationStyle: animationStyle,
  );
}

/// Shows [text] with [choices], of which one can be pressed, once. Waits for
/// the bar that is up, if any.
///
/// Several choices go below the text, on as many lines as they need.
ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showChoicesSnackBar(
  ScaffoldMessengerState messenger, {
  required String text,
  required List<SnackBarChoice> choices,
  Duration duration = kUndoSnackBarDuration,
  AnimationStyle? animationStyle,
}) {
  var chosen = false;
  final actions = [
    for (final choice in choices)
      SnackBarAction(
        label: choice.label,
        onPressed: () {
          if (chosen) return;
          chosen = true;
          choice.onPressed();
        },
      ),
  ];
  return messenger.showSnackBar(
    snackBarAnimationStyle: animationStyle,
    SnackBar(
      content: actions.length < 2
          ? Text(text)
          : Builder(
              builder: (context) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(text),
                  Wrap(spacing: context.tt.tightGap, children: actions),
                ],
              ),
            ),
      duration: duration,
      // Flutter pins any bar that has an action unless told otherwise (#470).
      persist: false,
      action: actions.length == 1 ? actions.single : null,
    ),
  );
}
