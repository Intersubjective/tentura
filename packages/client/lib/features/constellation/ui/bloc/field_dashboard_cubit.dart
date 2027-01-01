import 'dart:async';
import 'package:flutter_bloc/flutter_bloc.dart';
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
    ready = _refreshEvents();
    _scheduleMidnight();
  }
  final FieldDashboardCase _case;
  final String viewerId;
  final DateTime Function() _now;
  ConstellationField? _field;
  DashboardSnapshot? _snapshot;
  int _eventsGeneration = 0;
  bool _loadingPage = false;
  late final Future<void> ready;
  Timer? _midnight;
  final _pending = <Set<String>>[];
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
    _snapshot = null;
    _refresh();
    unawaited(_refreshEvents());
  }

  Future<void> _refreshEvents() async {
    final generation = ++_eventsGeneration;
    if (isClosed || _field == null) return;
    DashboardSnapshot? snapshot;
    try {
      snapshot = await _case.fetchEvents(
        viewerId: viewerId,
        displayed: state.all,
      );
    } on Object {
      // A failed snapshot has no authorized events or unread badges.
    }
    if (isClosed || generation != _eventsGeneration) return;
    _snapshot = snapshot;
    _refresh(loaded: true);
  }

  Future<void> loadMore() async {
    final current = _snapshot;
    if (_loadingPage ||
        isClosed ||
        current == null ||
        current.continuation == null) {
      return;
    }
    _loadingPage = true;
    try {
      final page = await _case.fetchEvents(
        viewerId: viewerId,
        displayed: state.all,
        continuation: current.continuation,
      );
      if (isClosed || current != _snapshot) return;
      _snapshot = current.append(page);
      _refresh();
    } on Object {
      // Keep the loaded page and its cursor for another attempt.
    } finally {
      _loadingPage = false;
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
      pending: _pending.expand((ids) => ids).toSet(),
      canUndo: _undo != null || _pending.isNotEmpty,
    );
    emit(next);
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
    _pending.add(ids);
    _refresh();
    final result = _writes.then((_) async {
      final operation = _retryIds.putIfAbsent(key, () => const Uuid().v4());
      try {
        final result = await _case.apply(viewerId, command, operation);
        _retryIds.remove(key);
        if (isClosed) return false;
        if (undoable) _undo = result;
        if (command is UndoDashboardRead) _undo = null;
        await _refreshEvents();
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
    _midnight?.cancel();
    return super.close();
  }
}
