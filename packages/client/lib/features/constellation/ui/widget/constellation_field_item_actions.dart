import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/show_anchored_popup_menu.dart';
import 'package:tentura/ui/widget/undo_snack_bar.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../../domain/constellation_field_patches.dart';
import '../../domain/entity/constellation_field_target_kind.dart';
import '../bloc/constellation_cubit.dart';
import 'constellation_anchor_controls.dart';

/// Pin and «Hide from Field» actions in preview sheets.
class ConstellationFieldItemFooterActions extends StatelessWidget {
  const ConstellationFieldItemFooterActions({
    required this.targetKind,
    required this.beaconId,
    this.stack = false,
    super.key,
  });

  final ConstellationFieldTargetKind targetKind;
  final String beaconId;
  final bool stack;

  @override
  Widget build(BuildContext context) {
    final pin = ConstellationAnchorTargetButton(
      target: ConstellationAnchorTarget.beacon(beaconId),
    );
    final hide = ConstellationFieldHideButton(
      targetKind: targetKind,
      beaconId: beaconId,
    );
    final stackVertically =
        stack ||
        (context.windowClass == WindowClass.compact &&
            MediaQuery.textScalerOf(context).scale(1) >= 1.3);
    if (stackVertically) {
      final showAgain = context
          .read<ConstellationCubit>()
          .isSearchRevealedHiddenBeacon(beaconId);
      // Restore is the priority for a hidden item; keep it above the bottom
      // edge where the Hide undo snackbar can still be showing.
      return TenturaActionGroup(
        children: showAgain ? [hide, pin] : [pin, hide],
      );
    }
    return Row(
      spacing: context.tt.rowGap,
      children: [
        Expanded(child: pin),
        Expanded(child: hide),
      ],
    );
  }
}

/// «Hide from Field» control for sheets and toolbars.
class ConstellationFieldHideButton extends StatelessWidget {
  const ConstellationFieldHideButton({
    required this.targetKind,
    required this.beaconId,
    this.compact = false,
    super.key,
  });

  final ConstellationFieldTargetKind targetKind;
  final String beaconId;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    return BlocBuilder<ConstellationCubit, ConstellationState>(
      buildWhen: (previous, current) =>
          previous.selectedRequestId != current.selectedRequestId ||
          previous.graphRevision != current.graphRevision,
      builder: (context, _) {
        final cubit = context.read<ConstellationCubit>();
        final showAgain = cubit.isSearchRevealedHiddenBeacon(beaconId);
        if (showAgain) {
          void onShowAgain() =>
              unawaited(cubit.unhideSearchHiddenBeacon(beaconId));
          if (compact) {
            return Tooltip(
              message: l10n.constellationShowAgain,
              child: IconButton(
                key: TestIds.key(TestIds.constellationShowAgain),
                onPressed: onShowAgain,
                icon: const Icon(Icons.visibility_outlined),
              ),
            );
          }
          return OutlinedButton.icon(
            key: TestIds.key(TestIds.constellationShowAgain),
            onPressed: onShowAgain,
            icon: const Icon(Icons.visibility_outlined),
            label: Text(l10n.constellationShowAgain),
          );
        }
        void onPressed() => unawaited(
          _hideFromField(
            context,
            targetKind: targetKind,
            beaconId: beaconId,
          ),
        );
        if (compact) {
          return Tooltip(
            message: l10n.constellationHideFromField,
            child: IconButton(
              key: TestIds.key(TestIds.constellationHideFromField),
              onPressed: onPressed,
              icon: const Icon(Icons.visibility_off_outlined),
            ),
          );
        }
        return OutlinedButton.icon(
          key: TestIds.key(TestIds.constellationHideFromField),
          onPressed: onPressed,
          icon: const Icon(Icons.visibility_off_outlined),
          label: Text(l10n.constellationHideFromField),
        );
      },
    );
  }
}

Future<void> _hideFromField(
  BuildContext context, {
  required ConstellationFieldTargetKind targetKind,
  required String beaconId,
}) async {
  final cubit = context.read<ConstellationCubit>();
  final l10n = L10n.of(context)!;
  final messenger = resolveSnackBarMessenger(context);
  final undoLabel = l10n.peopleTagsUndo;
  final hiddenSnackText = l10n.constellationHiddenFromFieldSnack;
  final snapshot = cubit.beginHideFromField(
    targetKind: targetKind,
    beaconId: beaconId,
  );
  if (snapshot == null) {
    return;
  }
  final hideCase = cubit.fieldHideCase;
  if (hideCase == null) {
    cubit.cancelHideFromField(snapshot, beaconId: beaconId);
    return;
  }
  try {
    await hideCase.hide(
      targetKind: targetKind.wireValue,
      targetId: beaconId,
    );
    cubit.noteHiddenByYouCountDelta(1);
  } on Object {
    if (context.mounted) {
      cubit.cancelHideFromField(snapshot, beaconId: beaconId);
      showSnackBar(context, text: l10n.errorGenericAction, isError: true);
    } else {
      cubit.cancelHideFromField(snapshot, beaconId: beaconId);
      showSnackBarOn(messenger, text: l10n.errorGenericAction, isError: true);
    }
    return;
  }
  showUndoSnackBar(
    null,
    messenger: messenger,
    undoLabel: undoLabel,
    text: hiddenSnackText,
    onUndo: () => unawaited(
      _undoHideForCubit(
        cubit,
        targetKind: targetKind,
        beaconId: beaconId,
        snapshot: snapshot,
        errorText: l10n.errorGenericAction,
        messenger: messenger,
      ),
    ),
  );
}

Future<void> _undoHideForCubit(
  ConstellationCubit cubit, {
  required ConstellationFieldTargetKind targetKind,
  required String beaconId,
  required ConstellationFieldHideSnapshot snapshot,
  required String errorText,
  ScaffoldMessengerState? messenger,
}) async {
  cubit
    ..restoreHideFromField(snapshot, beaconId: beaconId)
    ..noteHiddenByYouCountDelta(-1);
  final hideCase = cubit.fieldHideCase;
  if (hideCase == null) {
    return;
  }
  try {
    await hideCase.unhide(
      targetKind: targetKind.wireValue,
      targetId: beaconId,
    );
  } on Object {
    cubit
      ..cancelHideFromField(snapshot, beaconId: beaconId)
      ..noteHiddenByYouCountDelta(1);
    showSnackBarOn(messenger, text: errorText, isError: true);
  }
}

/// Secondary tap opens Pin / Hide menu; actions also live on preview sheets
/// (#255, #1154 — no hover toolbar on map nodes).
class ConstellationFieldBeaconMapChrome extends StatelessWidget {
  const ConstellationFieldBeaconMapChrome({
    required this.targetKind,
    required this.beaconId,
    required this.child,
    super.key,
  });

  final ConstellationFieldTargetKind targetKind;
  final String beaconId;
  final Widget child;

  void _openMenuAt(BuildContext context, Offset globalPosition) {
    final l10n = L10n.of(context)!;
    final cubit = context.read<ConstellationCubit>();
    final target = ConstellationAnchorTarget.beacon(beaconId);
    final anchored = cubit.isAnchored(target);
    unawaited(
      showPointerPopupMenu<void>(
        context: context,
        globalPosition: globalPosition,
        items: [
          PopupMenuItem<void>(
            onTap: () => unawaited(cubit.pinFromText(target: target)),
            child: Text(
              anchored
                  ? l10n.constellationUnpinTarget
                  : l10n.constellationPinTarget,
            ),
          ),
          PopupMenuItem<void>(
            onTap: () => unawaited(
              _hideFromField(
                context,
                targetKind: targetKind,
                beaconId: beaconId,
              ),
            ),
            child: Text(l10n.constellationHideFromField),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    void open(TapUpDetails details) =>
        _openMenuAt(context, details.globalPosition);
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      gestures: {
        TapGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
              () => TapGestureRecognizer(
                allowedButtonsFilter: isGraphContextClick,
              ),
              (recognizer) => recognizer
                ..onTapUp = open
                ..onSecondaryTapUp = open,
            ),
      },
      child: child,
    );
  }
}
