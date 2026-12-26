import 'package:injectable/injectable.dart';

import '../constellation_field_patches.dart';
import '../entity/constellation_field_hidden_item.dart';
import '../entity/constellation_field_target_kind.dart';
import '../port/constellation_field_hide_port.dart';
import 'constellation_field_store_case.dart';

enum ConstellationPersonFieldHideOutcome {
  hidden,
  notOnField,
  failed,
  staleAccount,
}

@lazySingleton
final class ConstellationFieldHideCase {
  ConstellationFieldHideCase(this._port, this._store);

  final ConstellationFieldHidePort _port;
  final ConstellationFieldStoreCase _store;

  Future<void> hide({
    required int targetKind,
    required String targetId,
  }) => _port.hide(targetKind: targetKind, targetId: targetId);

  /// Whether «Hide from Field» can apply to [personId] for [viewerId].
  bool canHidePersonOnField({
    required String viewerId,
    required String personId,
  }) {
    if (personId.isEmpty || personId == viewerId) return false;
    if (_store.current.hiddenPersonIds.contains(personId)) return false;
    final field = _store.current.field;
    if (field == null) return true;
    return constellationFieldHasPerson(field, personId);
  }

  /// Optimistic Field hide from People; rolls back on failure (#1595).
  Future<({ConstellationPersonFieldHideOutcome outcome, int generation})>
  hidePersonFromField({
    required String viewerId,
    required String personId,
  }) async {
    final generation = _store.current.generation;
    if (!canHidePersonOnField(viewerId: viewerId, personId: personId)) {
      final field = _store.current.field;
      if (field != null &&
          !constellationFieldHasPerson(field, personId)) {
        return (outcome: ConstellationPersonFieldHideOutcome.notOnField, generation: generation);
      }
      return (outcome: ConstellationPersonFieldHideOutcome.failed, generation: generation);
    }
    _store.applyPersonHide(personId);
    try {
      await hide(
        targetKind: ConstellationFieldTargetKind.person.wireValue,
        targetId: personId,
      );
    } on Object {
      if (_store.current.generation == generation) {
        _store.restorePersonHide(personId);
      }
      return (outcome: ConstellationPersonFieldHideOutcome.failed, generation: generation);
    }
    if (_store.current.generation != generation) {
      return (
        outcome: ConstellationPersonFieldHideOutcome.staleAccount,
        generation: generation,
      );
    }
    return (outcome: ConstellationPersonFieldHideOutcome.hidden, generation: generation);
  }

  Future<bool> undoHidePersonFromField({
    required String personId,
    required int generationAtHide,
  }) async {
    if (_store.current.generation != generationAtHide) {
      return false;
    }
    _store.restorePersonHide(personId);
    try {
      await unhide(
        targetKind: ConstellationFieldTargetKind.person.wireValue,
        targetId: personId,
      );
    } on Object {
      if (_store.current.generation == generationAtHide) {
        _store.applyPersonHide(personId);
      }
      return false;
    }
    return _store.current.generation == generationAtHide;
  }

  /// Keep the Field mutation bound to the account that submitted the report.
  Future<void> Function()? prepareReportedEntryHide(String beaconId) {
    final field = _store.current.field;
    if (field == null || _store.hideSnapshotForBeacon(beaconId) == null) {
      return null;
    }
    final generation = _store.current.generation;
    final kind = ConstellationFieldTargetKind.forBeaconId(field, beaconId);
    return () async {
      if (_store.current.generation != generation) return;
      await hide(targetKind: kind.wireValue, targetId: beaconId);
      if (_store.current.generation == generation) {
        _store.applyFieldHide(beaconId);
      }
    };
  }

  Future<void> unhide({
    required int targetKind,
    required String targetId,
  }) => _port.unhide(targetKind: targetKind, targetId: targetId);

  Future<List<ConstellationFieldHiddenItem>> fetchHiddenItems({
    String? cursor,
  }) => _port.fetchHiddenItems(cursor: cursor);

  /// Restores a hidden item from a local snapshot or a fresh Field read.
  Future<void> showHiddenItemOnField(ConstellationFieldHiddenItem item) async {
    final generation = _store.current.generation;
    final beaconId = item.targetId;
    final snapshot = _store.takeRestorableHideSnapshot(beaconId);
    if (snapshot != null) {
      _store.restoreFieldHide(snapshot);
    }
    try {
      await _port.unhide(
        targetKind: item.targetKind.wireValue,
        targetId: beaconId,
      );
    } on Object {
      if (snapshot != null) {
        _store.applyFieldHide(beaconId);
      }
      rethrow;
    }
    if (snapshot == null &&
        item.targetKind == ConstellationFieldTargetKind.request &&
        _store.current.generation == generation &&
        _store.current.field != null) {
      // Field reads omit hidden items until unhide commits. The targeted
      // discoverable read also excludes the viewer's own Requests.
      await _store.requestRefresh(ConstellationRefreshReason.localWrite);
    }
  }
}
