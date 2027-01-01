import 'dart:async';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:uuid/uuid.dart';
import '../../domain/port/dashboard_read_port.dart';
import '../../domain/entity/constellation_field.dart';
import '../../domain/entity/field_dashboard.dart';
import '../../domain/use_case/field_dashboard_case.dart';

export '../../domain/entity/field_dashboard.dart';

/// One per Field session, shared by Overview and all its pushed pages.
final class FieldDashboardCubit extends Cubit<FieldDashboard> {
  FieldDashboardCubit({
    required FieldDashboardCase dashboardCase,
    required this.viewerId,
    required ConstellationField? initial,
    required DateTime Function() now,
  }) : _case = dashboardCase,
       _field = initial,
       _now = now,
       super(
         dashboardCase.project(
           field: initial,
           today: now(),
           selectedDay: now(),
         ),
       ) {
    _events = _case<DashboardSnapshot?>(viewerId, _fetchEvents, _publish);
    if (GetIt.I.isRegistered<RealtimeSyncCase>()) {
      _changes = _case
          .eventChanges(GetIt.I<RealtimeSyncCase>(), viewerId)
          .listen((_) => _events.hint());
    }
    ready = _events.reload();
    _scheduleMidnight();
  }
  final FieldDashboardCase _case;
  final String viewerId;
  final DateTime Function() _now;
  ConstellationField? _field;
  DashboardSnapshot? _snapshot;
  late final DashboardRefresh _events;
  StreamSubscription<void>? _changes;
  DashboardSnapshot? _loadingPage;
  late final Future<void> ready;
  Timer? _midnight;
  final _pending = <PendingDashboardRead>[];
  DashboardReceipt? _undo;
  Future<void> _writes = Future.value();
  final _retryIds = <(Type, String, String?), String>{};

  void _scheduleMidnight() {
    final now = _now();
    _midnight = Timer(dashboardDay(now, 1).difference(now), () {
      final today = dashboardDay(_now());
      _refresh(
        today: today,
        day: state.selectedDay == state.today ? today : null,
      );
      _scheduleMidnight();
    });
  }

  void replaceField(ConstellationField? field) {
    if (identical(_field, field)) return;
    _field = field;
    if (field == null) _snapshot = null;
    _refresh();
    unawaited(_events.reload());
  }

  Future<DashboardSnapshot> _fetchPage(
    String viewer, [
    DashboardSnapshot? previous,
  ]) async {
    final page = await _case.fetchEvents(
      viewerId: viewer,
      displayed: state.all,
      continuation: previous?.continuation,
    );
    return previous?.append(page) ?? page;
  }

  Future<DashboardSnapshot?> _fetchEvents(String viewer) async {
    if (_field == null) return null;
    // Reauthorize the loaded pages together. Publishing just page one would
    // clamp the scroll position for readers further down the list.
    final depth = _snapshot?.loadedPages ?? 1;
    DashboardSnapshot? snapshot;
    try {
      for (var i = 0; i < depth; i++) {
        snapshot = await _fetchPage(viewer, snapshot);
        if (isClosed || snapshot.continuation == null) break;
      }
      return snapshot;
    } on Object {
      // Keep the last complete selection. An initial failure still lets the
      // Field cards render without inventing unread badges.
      return null;
    }
  }

  void _publish(DashboardSnapshot? snapshot) {
    if (_field == null) return;
    if (snapshot == null) {
      if (!state.ready) _refresh(loaded: true);
      return;
    }
    _snapshot = snapshot;
    _retryIds.removeWhere(
      (key, _) =>
          key.$1 == ReadEvent &&
          !snapshot.events.any((event) => event.key == key.$2),
    );
    _refresh(loaded: true);
  }

  Future<void> loadMore() async {
    final current = _snapshot;
    if (isClosed ||
        current == null ||
        current.continuation == null ||
        _loadingPage == current) {
      return;
    }
    _loadingPage = current;
    try {
      final next = await _fetchPage(viewerId, current);
      if (isClosed || current != _snapshot) return;
      _snapshot = next;
      _refresh();
    } on Object {
      // Keep the loaded page and its cursor for another attempt.
    } finally {
      if (_loadingPage == current) _loadingPage = null;
    }
  }

  void selectDay(DateTime day) => _refresh(day: day);
  void shiftWeek(int delta) =>
      selectDay(dashboardDay(state.selectedDay, 7 * delta));
  void setFilter(DashboardFilter filter) => _refresh(filter: filter);
  void selectCard(int index) => _refresh(index: index);
  void _refresh({
    bool loaded = false,
    DateTime? today,
    DateTime? day,
    DashboardFilter? filter,
    int? index,
  }) {
    final next = _case.project(
      field: _field,
      snapshot: _snapshot,
      loaded: loaded || state.ready,
      today: today ?? state.today,
      selectedDay: day ?? state.selectedDay,
      filter: filter ?? state.filter,
      cardIndex: index ?? state.cardIndex,
      pending: _pending,
      canUndo: _undo != null || _pending.isNotEmpty,
    );
    final refill =
        next.needsSpare && (loaded || next.news.length < state.news.length);
    emit(next);
    if (refill) unawaited(loadMore());
  }

  Future<bool> markRead(String id, {bool undoable = true}) {
    if (!state.news.any((event) => event.id == id)) return Future.value(true);
    return _change(ReadEvent(id), {id}, undoable: undoable);
  }

  Future<bool> openRequest(String beaconId) {
    final current = _snapshot;
    if (current == null) return Future.value(false);
    return _change(OpenDashboardRequest(beaconId, current.selection), {
      for (final event in state.news)
        if (event.beaconId == beaconId) event.id,
    }, undoable: false);
  }

  Future<bool> markAll({List<DashboardEvent>? batch}) {
    final events = batch ?? state.news;
    if (events.isEmpty) return Future.value(true);
    return _change(ReadSelection(events.first.selection), {
      for (final e in events) e.id,
    });
  }

  Future<bool> undo() async {
    await _writes;
    final previous = _undo;
    if (isClosed || previous == null) return false;
    return _change(
      UndoDashboardRead(previous.receipt),
      const {},
      undoable: false,
    );
  }

  /// Serialize commands and reconcile each confirmed receipt with the server.
  /// Only in-flight gestures affect the projection, never saved device marks.
  Future<bool> _change(
    DashboardCommand command,
    Set<String> ids, {
    bool undoable = true,
  }) {
    if (isClosed) return Future.value(false);
    final key = switch (command) {
      ReadEvent(:final eventKey) => (ReadEvent, eventKey, null),
      ReadSelection(:final selection) => (ReadSelection, selection, null),
      OpenDashboardRequest(:final beaconId, :final selection) => (
        OpenDashboardRequest,
        beaconId,
        selection,
      ),
      UndoDashboardRead(:final receipt) => (UndoDashboardRead, receipt, null),
    };
    _pending.add((command: command, keys: ids));
    _refresh();
    final result = _writes.then((_) async {
      if (isClosed) return false;
      final operation = _retryIds.putIfAbsent(key, () => const Uuid().v4());
      try {
        final result = await _case.apply(viewerId, command, operation);
        _retryIds.remove(key);
        if (isClosed) return false;
        if (undoable) _undo = result;
        if (command is UndoDashboardRead) _undo = null;
        await _events.reload();
        return true;
      } on Object {
        return false;
      } finally {
        _pending.removeAt(0);
        if (!isClosed) _refresh();
      }
    });
    _writes = result.then((_) {});
    return result;
  }

  @override
  Future<void> close() {
    _events.close();
    unawaited(_changes?.cancel());
    _midnight?.cancel();
    return super.close();
  }
}
