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

import '../../domain/entity/constellation_field_hidden_item.dart';
import '../../domain/use_case/constellation_field_hide_case.dart';
import '../../domain/entity/constellation_field_target_kind.dart';
import '../bloc/constellation_cubit.dart';
import 'constellation_anchor_controls.dart';

/// Pin and «Hide from Field» actions in preview sheets.
class ConstellationFieldItemFooterActions extends StatelessWidget {
  const ConstellationFieldItemFooterActions({
    required this.targetKind,
    required this.beaconId,
    this.stack = false,
    this.canHide = true,
    super.key,
  });

  final ConstellationFieldTargetKind targetKind;
  final String beaconId;
  final bool stack;
  final bool canHide;

  @override
  Widget build(BuildContext context) {
    final pin = ConstellationAnchorTargetButton(
      target: ConstellationAnchorTarget.beacon(beaconId),
    );
    if (!canHide &&
        !context.read<ConstellationCubit>().isSearchRevealedHiddenBeacon(
          beaconId,
        )) {
      return pin;
    }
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
              unawaited(_restoreSearch(context, cubit, beaconId));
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
        final request = targetKind == ConstellationFieldTargetKind.request;
        if (request && !cubit.canHideRequest(beaconId)) {
          return const SizedBox.shrink();
        }
        final label = request
            ? l10n.hideRequest
            : l10n.constellationHideFromField;
        void onPressed() => unawaited(
          hideFieldItem(
            context,
            hideCase: cubit.fieldHideCase,
            targetKind: targetKind,
            beaconId: beaconId,
          ),
        );
        if (compact) {
          return Tooltip(
            message: label,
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
          label: Text(label),
        );
      },
    );
  }
}

Future<void> _restoreSearch(
  BuildContext context,
  ConstellationCubit cubit,
  String id,
) async {
  final messenger = resolveSnackBarMessenger(context);
  final error = L10n.of(context)!.errorGenericAction;
  try {
    await cubit.unhideSearchHiddenBeacon(id);
  } on Object {
    showSnackBarOn(messenger, text: error, isError: true);
  }
}

/// Shared by Field, Requests and dashboard routes. Capture the messenger and
/// account before the menu opens: the triggering row may already be gone.
Future<void> hideFieldItem(
  BuildContext context, {
  required ConstellationFieldHideCase? hideCase,
  required String beaconId,
  ConstellationFieldTargetKind targetKind =
      ConstellationFieldTargetKind.request,
  bool restore = false,
  VoidCallback? onChanged,
}) async {
  final kind = targetKind.wireValue;
  if (hideCase == null || hideCase.pending(kind, beaconId)) return;
  final viewer = hideCase.generation;
  final l10n = L10n.of(context)!;
  final messenger = resolveSnackBarMessenger(context);
  final request = targetKind == ConstellationFieldTargetKind.request;
  FieldHideDuration? duration;
  if (request && !restore) {
    duration = await showAnchoredPopupMenu<FieldHideDuration>(
      anchorContext: context,
      items: [
        PopupMenuItem(
          value: FieldHideDuration.day,
          child: Text(l10n.hideRequestDay),
        ),
        PopupMenuItem(
          value: FieldHideDuration.week,
          child: Text(l10n.hideRequestWeek),
        ),
        PopupMenuItem(
          value: FieldHideDuration.forever,
          child: Text(l10n.hideRequestForever),
        ),
      ],
    );
    if (duration == null ||
        hideCase.generation != viewer ||
        hideCase.pending(kind, beaconId)) {
      return;
    }
  }
  void error() =>
      showSnackBarOn(messenger, text: l10n.errorGenericAction, isError: true);
  Future<void> show() async {
    if (viewer != hideCase.generation) return;
    try {
      await hideCase.unhide(targetKind: kind, targetId: beaconId);
      if (viewer == hideCase.generation) onChanged?.call();
    } on Object {
      if (viewer == hideCase.generation) error();
    }
  }

  if (restore) return show();
  try {
    await hideCase.hide(
      targetKind: kind,
      targetId: beaconId,
      duration: duration,
    );
  } on Object {
    if (viewer == hideCase.generation) error();
    return;
  }
  if (viewer != hideCase.generation) return;
  onChanged?.call();
  showUndoSnackBar(
    null,
    messenger: messenger,
    undoLabel: l10n.peopleTagsUndo,
    text: request
        ? l10n.requestHiddenSnack
        : l10n.constellationHiddenFromFieldSnack,
    onUndo: () => unawaited(show()),
  );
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
    final request = targetKind == ConstellationFieldTargetKind.request;
    final restore = cubit.isSearchRevealedHiddenBeacon(beaconId);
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
          if (restore || !request || cubit.canHideRequest(beaconId))
            PopupMenuItem<void>(
              onTap: () => unawaited(
                restore
                    ? _restoreSearch(context, cubit, beaconId)
                    : hideFieldItem(
                        context,
                        hideCase: cubit.fieldHideCase,
                        targetKind: targetKind,
                        beaconId: beaconId,
                      ),
              ),
              child: Text(
                restore
                    ? l10n.constellationShowAgain
                    : request
                    ? l10n.hideRequest
                    : l10n.constellationHideFromField,
              ),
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
