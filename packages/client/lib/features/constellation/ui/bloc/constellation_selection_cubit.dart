import 'dart:async';

import 'package:flutter/services.dart' show HardwareKeyboard;
import 'package:flutter/widgets.dart' show BuildContext;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/constellation/constellation_formation_arrangement.dart';

import '../util/field_arranging_browser_back.dart';
import '../../domain/constellation_multi_selection.dart';

export '../../domain/constellation_multi_selection.dart';

/// Screen-scoped Field multi-selection (#642) and the sector being edited for
/// «Arrange in sector» (#644). Kept apart from the field cubit so selecting
/// never recomposes or re-lays out the field.
class ConstellationSelectionCubit extends Cubit<ConstellationMultiSelection> {
  ConstellationSelectionCubit() : super(ConstellationMultiSelection.empty);

  Completer<Set<ConstellationAnchorTarget>?>? _choice;

  /// The map owns the preview (including any pending layout slices).
  bool Function()? cancelRearrangePreview;
  bool Function()? canStartLayoutPreview;

  /// Returns a snapshot only on explicit confirmation, otherwise null.
  Future<Set<ConstellationAnchorTarget>?> beginChoose(
    Set<ConstellationAnchorTarget> initial,
  ) {
    if (isClosed) return Future.value();
    if (_choice != null) throw StateError('A Choose is already in progress');
    final choice = _choice = Completer<Set<ConstellationAnchorTarget>?>();
    emit(state.withChooseTargets(initial));
    return choice.future;
  }

  void confirmChoose() => _finishChoose(state.chooseTargets);

  void _finishChoose([Set<ConstellationAnchorTarget>? result]) {
    final choice = _choice;
    if (choice == null) return;
    _choice = null;
    emit(state.withChooseTargets(null));
    choice.complete(result);
  }

  @override
  Future<void> close() {
    _finishChoose();
    return super.close();
  }

  /// Whether a pointer tap now adds to the selection on desktop: Shift, Ctrl
  /// or Cmd is held.
  static bool get modifierHeld {
    final keyboard = HardwareKeyboard.instance;
    return keyboard.isShiftPressed ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed;
  }

  /// Field «Arranging» (#938): touch node moves; pan on empty space.
  void enterArranging({bool selecting = false}) {
    if (isClosed) return;
    emit(state.withArranging(true).withSelecting(selecting || state.selecting));
  }

  /// Arrange Done and close dismiss the same layer as Escape.
  void exitArranging() {
    if (state.arranging) escape();
  }

  /// Leaves arranging when a route or tab change follows; drops the browser
  /// back sentinel without `history.back()` so navigation is not undone (#1062).
  void exitArrangingForNavigation() {
    if (isClosed || !state.handlesBack) return;
    cancelRearrangePreview?.call();
    onFieldArrangingExitForNavigation();
    if (state.choosing) {
      _finishChoose();
    } else {
      emit(ConstellationMultiSelection.empty);
    }
  }

  /// The select tool (toolbar toggle, «Done»). Turning it off keeps what
  /// is selected for the bulk actions.
  void setSelecting(bool selecting) {
    if (isClosed) return;
    emit(state.withSelecting(selecting));
  }

  void toggle(ConstellationAnchorTarget target) {
    if (isClosed) return;
    emit(state.toggle(target));
  }

  void addAll(Iterable<ConstellationAnchorTarget> targets) {
    if (isClosed) return;
    emit(state.addAll(targets));
  }

  /// [targets] left the Field: they are no longer selected, and a sector
  /// aimed at them closes.
  void removeAll(Iterable<ConstellationAnchorTarget> targets) {
    if (isClosed) return;
    emit(state.removeAll(targets));
  }

  /// A finished rubber-band box (#642).
  void applyBox(
    Iterable<ConstellationAnchorTarget> inside,
    ConstellationBoxMerge merge,
  ) {
    if (isClosed) return;
    emit(state.applyBox(inside, merge));
  }

  /// «Clear selection»: nothing selected; arranging stays on when active.
  void clear() {
    if (isClosed) return;
    _finishChoose();
    if (state.arranging) {
      emit(state.clearedTargets());
      return;
    }
    emit(ConstellationMultiSelection.empty);
  }

  /// Clears picked nodes during arranging and returns to the main toolbar row.
  void clearTargets() => clear();

  /// Starts editing «Arrange in sector» at [draft].
  void beginSector(ConstellationSectorDraft draft) {
    if (isClosed ||
        !ConstellationMultiSelection.canArrangeCount(
          draft.inputs == ConstellationShapeInputs.none ? state.count : draft.inputs.items.members.length,
        ) ||
        canStartLayoutPreview?.call() == false) {
      return;
    }
    emit(state.withSector(draft.copyWith()));
  }

  /// The sector being edited becomes [draft] (its centre was moved).
  void editSector(ConstellationSectorDraft draft) {
    if (isClosed || state.sector == null) return;
    emit(state.withSector(draft.copyWith()));
  }

  /// Turns or widens the sector being edited (the bar's buttons and slider).
  void aimSector({double? direction, double? span}) {
    final sector = state.sector;
    if (isClosed || sector == null) return;
    emit(state.withSector(sector.copyWith(direction: direction, span: span)));
  }

  /// Lays the arrangement being edited out as [formation]; the centre,
  /// direction and size stay.
  void formSector(ConstellationFormation formation) {
    final sector = state.sector;
    if (isClosed || sector == null) return;
    emit(state.withSector(sector.copyWith(formation: formation)));
  }

  /// Size: scales both radii of the sector being edited by [factor].
  void scaleSector(double factor) {
    final sector = state.sector;
    if (isClosed || sector == null) return;
    emit(state.withSector(sector.scaled(factor)));
  }

  /// Keep the proposal open until its history is ready. A replacement draft
  /// is never dismissed by the previous submission.
  Future<void> applySector(
    ConstellationSectorDraft draft,
    Future<bool> Function(bool Function() isCurrent) submit,
  ) async {
    bool current() => !isClosed && identical(state.sector, draft);
    if (!current() || state.submission == SectorSubmission.preparing) return;
    emit(state.withSector(draft, submission: SectorSubmission.preparing));
    final queued = await submit(current);
    if (isClosed || state.sector == null) return;
    if (queued) {
      if (current()) cancelSector();
    } else {
      emit(state.withSector(state.sector, submission: SectorSubmission.failed));
    }
  }

  void cancelSector() {
    if (isClosed || state.sector == null) return;
    emit(state.withSector(null));
  }

  /// Dismiss exactly one layer. Inspection is owned by the map body.
  bool escape() {
    if (isClosed) return false;
    switch (state.mode) {
      case ConstellationSelectionMode.choose:
        _finishChoose();
      case ConstellationSelectionMode.sector:
        cancelSector();
      case ConstellationSelectionMode.arrange:
        if (cancelRearrangePreview?.call() == true) return true;
        emit(ConstellationMultiSelection.empty);
      case ConstellationSelectionMode.select:
        emit(ConstellationMultiSelection.empty);
      case ConstellationSelectionMode.inspect:
        return false;
    }
    return true;
  }
}

/// The selection of this subtree, or null where none is provided.
ConstellationSelectionCubit? maybeConstellationSelection(BuildContext context) {
  try {
    return context.read<ConstellationSelectionCubit>();
  } on ProviderNotFoundException {
    return null;
  }
}
