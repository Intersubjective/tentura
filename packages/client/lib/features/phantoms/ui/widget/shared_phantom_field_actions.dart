import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tentura/app/di/phantom_actions.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/undo_snack_bar.dart';

import '../../domain/entity/phantom.dart';

Future<void> hideSharedPhantomFromField(
  BuildContext context, {
  required ConstellationCubit cubit,
  required SharedPhantom person,
  required Future<void> Function() onChanged,
  VoidCallback? onClose,
}) async {
  final l10n = L10n.of(context)!;
  final messenger =
      ScaffoldMessenger.maybeOf(context) ?? snackbarKey.currentState;
  final undoLabel = l10n.peopleTagsUndo;
  final hiddenSnackText = l10n.constellationHiddenFromFieldSnack;
  final actions = PhantomActions();
  try {
    await actions.hideSharedEntry(person.id);
    cubit.noteHiddenSharedPhantomCountDelta(1);
    showUndoSnackBar(
      null,
      messenger: messenger,
      undoLabel: undoLabel,
      text: hiddenSnackText,
      onUndo: () => unawaited(
        _undoHideShared(
          cubit,
          actions: actions,
          phantomId: person.id,
          onChanged: onChanged,
          errorText: l10n.errorGenericAction,
          messenger: messenger,
        ),
      ),
    );
    if (context.mounted) {
      onClose?.call();
    }
    await onChanged();
  } on Object {
    showSnackBarOn(messenger, text: l10n.errorGenericAction, isError: true);
  }
}

Future<void> _undoHideShared(
  ConstellationCubit cubit, {
  required PhantomActions actions,
  required String phantomId,
  required Future<void> Function() onChanged,
  required String errorText,
  ScaffoldMessengerState? messenger,
}) async {
  cubit.noteHiddenSharedPhantomCountDelta(-1);
  try {
    await actions.unhideSharedEntry(phantomId);
    await onChanged();
  } on Object {
    cubit.noteHiddenSharedPhantomCountDelta(1);
    showSnackBarOn(messenger, text: errorText, isError: true);
  }
}
