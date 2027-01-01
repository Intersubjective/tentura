import 'dart:async';

import 'package:injectable/injectable.dart';
import 'package:tentura/domain/port/wake_up_port.dart';

import '../entity/constellation_field_hidden_item.dart';
import '../entity/constellation_field_target_kind.dart';
import '../port/constellation_field_hide_port.dart';
import 'constellation_field_store_case.dart';

typedef _Key = (int, String);

/// The viewer's last complete server projection, overlaid with writes until
/// acknowledged. The 25-row presentation window never limits this projection.
@lazySingleton
final class ConstellationFieldHideCase {
  ConstellationFieldHideCase(this._port, this._store) {
    _generation = generation;
    _invalidations = _store.hideInvalidations.listen((_) {
      _checkViewer();
      if (_store.hasViewer) unawaited(refresh());
    }, onDone: dispose);
    if (_store.hasViewer) unawaited(refresh());
  }

  final ConstellationFieldHidePort _port;
  final ConstellationFieldStoreCase _store;
  final _changes = StreamController<void>.broadcast();
  late final StreamSubscription<void> _invalidations;
  final _rows = <_Key, ConstellationFieldHiddenItem>{};
  final _pending = <_Key, Future<void>>{};
  final _adding = <_Key>{};
  late int _generation;
  int _revision = 0;
  WakeUpHandle? _timer;
  Future<void>? _reading;
  bool _ready = false;
  bool _failed = false;

  int get generation => _store.current.generation;
  DateTime get now => _store.now;
  Stream<void> get changes => _changes.stream;
  bool get failed => _failed;
  bool get ready => _ready;
  List<ConstellationFieldHiddenItem> get items =>
      List.unmodifiable(_rows.values);
  Set<_Key> get _keys => {..._rows.keys, ..._adding};
  int get count => _keys.length;
  Set<String> get confirmedRequestIds => {
    for (final (kind, id) in _rows.keys)
      if (kind == 0) id,
  };
  Set<String> get requestIds => {
    for (final (kind, id) in _keys)
      if (kind == 0) id,
  };
  Set<String> get personIds => {
    for (final (kind, id) in _keys)
      if (kind == 2) id,
  };
  bool pending(int kind, String id) => _pending.containsKey((kind, id));

  @disposeMethod
  void dispose() {
    if (_changes.isClosed) return;
    ++_revision;
    _timer?.cancel();
    unawaited(_invalidations.cancel());
    unawaited(_changes.close());
  }

  void _checkViewer() {
    if (_generation == generation) return;
    _generation = generation;
    ++_revision;
    _reading = null;
    _timer?.cancel();
    _ready = _failed = false;
    _rows.clear();
    _adding.clear();
    _pending.clear();
    _publish();
  }

  void _publish() {
    _store.updateHiddenBeacons({
      for (final (kind, id) in _keys)
        if (kind != 2) id,
    });
    _changes.add(null);
  }

  Future<void> ensureLoaded() {
    _checkViewer();
    return _reading ?? (_ready ? Future.value() : refresh());
  }

  Future<void> refresh() {
    _checkViewer();
    return _reading = _read(++_revision, generation);
  }

  Future<void> _read(int ticket, int viewer) async {
    try {
      final rows = await _port.fetchHiddenItems();
      if (ticket != _revision || viewer != generation) return;
      final previous = _rows.keys.toSet();
      final next = <_Key, ConstellationFieldHiddenItem>{
        for (final row in rows) (row.targetKind.wireValue, row.targetId): row,
      };
      for (final key in _pending.keys) {
        next.remove(key);
        if (_rows[key] case final item?) next[key] = item;
      }
      _rows
        ..clear()
        ..addAll(next);
      _ready = true;
      _failed = false;
      _publish();
      for (final (kind, id) in next.keys.toSet().difference(previous)) {
        if (kind != 2) _store.applyFieldHide(id);
      }
      final returned = previous.difference(next.keys.toSet());
      for (final (kind, id) in returned) {
        if (kind != 2) _store.takeRestorableHideSnapshot(id);
      }
      if (returned.isNotEmpty) _reloadField();
      _schedule();
    } on Object {
      if (ticket != _revision || viewer != generation) return;
      _failed = true;
      _publish();
      _schedule(retry: true);
    } finally {
      if (ticket == _revision) _reading = null;
    }
  }

  void _schedule({bool retry = false}) {
    _timer?.cancel();
    var delay = retry ? const Duration(seconds: 30) : null;
    for (final item in _rows.values) {
      final remaining = item.expiresAt?.difference(now);
      if (remaining == null) continue;
      // A slow server clock must not spin on an already elapsed local date.
      final wait = remaining > Duration.zero
          ? remaining
          : const Duration(seconds: 30);
      if (delay == null || wait < delay) delay = wait;
    }
    if (delay != null) {
      _timer = _store.scheduleHideRefresh(delay, () => unawaited(refresh()));
    }
  }

  void _reloadField() {
    if (_store.current.field != null) {
      unawaited(_store.requestRefresh(ConstellationRefreshReason.localWrite));
    }
  }

  Future<void> hide({
    required int targetKind,
    required String targetId,
    FieldHideDuration? duration,
  }) => _command((targetKind, targetId), true, duration);

  Future<void> unhide({required int targetKind, required String targetId}) =>
      _command((targetKind, targetId), false, null);

  Future<void> _command(_Key key, bool hide, FieldHideDuration? duration) {
    _checkViewer();
    if (_pending[key] case final active?) return active;
    if (hide && _rows.containsKey(key)) return Future.value();
    final completer = Completer<void>();
    _pending[key] = completer.future;
    completer.complete(_write(key, hide, duration, generation));
    return completer.future;
  }

  Future<void> _write(
    _Key key,
    bool hide,
    FieldHideDuration? duration,
    int viewer,
  ) async {
    final (kind, id) = key;
    ++_revision;
    _reading = null;
    if (hide) _adding.add(key);
    _publish();
    if (hide && kind != 2) _store.applyFieldHide(id);
    var success = false;
    try {
      if (hide) {
        await _port.hide(
          targetKind: kind,
          targetId: id,
          duration: duration?.name.toUpperCase(),
        );
      } else {
        await _port.unhide(targetKind: kind, targetId: id);
      }
      success = true;
    } finally {
      if (viewer == generation && !_changes.isClosed) {
        unawaited(_pending.remove(key));
        _adding.remove(key);
        if (success && hide) {
          // Replaced with the authoritative title and server dates on read.
          _rows[key] = ConstellationFieldHiddenItem(
            targetKind: ConstellationFieldTargetKind.fromWireValue(kind),
            targetId: id,
            title: '',
            authorId: '',
            hiddenAt: now,
          );
        } else if (success) {
          _rows.remove(key);
        }
        _publish();
        if (kind != 2 && hide != success) {
          final snapshot = _store.takeRestorableHideSnapshot(id);
          if (snapshot != null) {
            _store.restoreFieldHide(snapshot);
          } else {
            _reloadField();
          }
        }
        unawaited(refresh());
      }
    }
  }

  /// Reporting succeeds independently of this optional, account-bound action.
  Future<void> Function()? prepareReportedEntryHide(String beaconId) {
    final snapshot = _store.hideSnapshotForBeacon(beaconId);
    if (snapshot == null) return null;
    final request = snapshot.request;
    if (request != null && !request.canHide) return null;
    final viewer = generation;
    return () async {
      if (viewer == generation) {
        await hide(targetKind: request == null ? 1 : 0, targetId: beaconId);
      }
    };
  }

  Future<void> showHiddenItemOnField(ConstellationFieldHiddenItem item) =>
      unhide(targetKind: item.targetKind.wireValue, targetId: item.targetId);
}
