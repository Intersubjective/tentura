import 'package:injectable/injectable.dart';

import '../entity/constellation_field_hidden_item.dart';
import '../entity/constellation_field_target_kind.dart';
import '../port/constellation_field_hide_port.dart';
import 'constellation_field_store_case.dart';

@lazySingleton
final class ConstellationFieldHideCase {
  ConstellationFieldHideCase(this._port, this._store);

  final ConstellationFieldHidePort _port;
  final ConstellationFieldStoreCase _store;

  Future<void> hide({
    required int targetKind,
    required String targetId,
  }) => _port.hide(targetKind: targetKind, targetId: targetId);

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
