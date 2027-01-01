import 'dart:async';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura_root/domain/constellation/constellation_field_event.dart';
import '../../domain/entity/constellation_field.dart';
import '../../domain/entity/field_dashboard.dart';
import '../../domain/entity/dashboard_result.dart';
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
           readIds: null,
           today: now(),
           selectedDay: now(),
         ),
       ) {
    ready = _load();
    _scheduleMidnight();
    if (initial != null) {
      unawaited(_refreshEvents());
      unawaited(refreshResults());
    }
  }
  final FieldDashboardCase _case;
  final String viewerId;
  final DateTime Function() _now;
  ConstellationField? _field;
  static const _noEvents = (
    events: <ConstellationFieldEvent<ImageEntity>>[],
    capped: false,
  );
  ConstellationFieldEvents<ImageEntity> _events = _noEvents;
  int _eventsGeneration = 0;
  int _resultsGeneration = 0;
  DashboardSection<DashboardResult> _results = const DashboardSection();
  late final Future<void> ready;
  Timer? _midnight;
  Set<String>? _read;
  final _saved = <String>{};
  final _pending = <({Set<String> ids, bool read})>[];
  Set<String> _undo = const {};
  Future<void> _writes = Future.value();

  Future<void> _load() async {
    try {
      _saved.addAll(await _case.read(viewerId));
    } on Object {
      // Storage unavailable: keep discovery usable and retry on writes.
    }
    _read = {..._saved};
    if (!isClosed) _refresh();
  }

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
    if (field == null) {
      _eventsGeneration++;
      _resultsGeneration++;
      _results = const DashboardSection();
      _events = _noEvents;
    } else {
      unawaited(_refreshEvents());
      unawaited(refreshResults());
    }
    _refresh();
  }

  Future<void> refreshResults() => _loadResults(null);

  Future<void> moreResults() async {
    if (!_results.loading) await _loadResults(_results.continuation);
  }

  Future<void> _loadResults(String? after) async {
    if (_field == null || isClosed) return;
    if (after == null) {
      _resultsGeneration++;
      _results = const DashboardSection();
    }
    final generation = _resultsGeneration;
    _results = _results.update(_results.items, loading: true);
    _refresh();
    try {
      final page = await _case.fetchResults(after);
      if (isClosed || generation != _resultsGeneration) return;
      _results = _results.append(page, (r) => r.beaconId);
    } on Object {
      if (isClosed || generation != _resultsGeneration) return;
      _results = _results.update(_results.items, failed: true);
    }
    _refresh();
  }

  Future<void> moreHelpers(DashboardResult result) async {
    final roster = result.helpers;
    final cursor = roster.continuation;
    if (isClosed ||
        cursor == null ||
        roster.loading ||
        !_results.items.contains(result)) {
      return;
    }
    final generation = _resultsGeneration;
    void replace(DashboardSection<Profile>? helpers) {
      if (isClosed || generation != _resultsGeneration) return;
      _results = _results.update(
        [
          for (final row in _results.items)
            if (row.beaconId != result.beaconId)
              row
            else if (helpers != null)
              (
                beaconId: row.beaconId,
                title: row.title,
                author: row.author,
                closedAt: row.closedAt,
                total: helpers.continuation == null
                    ? helpers.items.length
                    : row.total,
                helpers: helpers,
              ),
        ],
        loading: _results.loading,
        failed: _results.failed,
      );
      _refresh();
    }

    replace(roster.update(roster.items, loading: true));
    try {
      final page = await _case.fetchHelpers(result.beaconId, cursor);
      replace(page == null ? null : roster.append(page, (p) => p.id));
    } on Object {
      replace(roster.update(roster.items, failed: true));
    }
  }

  Future<void> _refreshEvents() async {
    final generation = ++_eventsGeneration;
    final ConstellationFieldEvents<ImageEntity> events;
    try {
      events = await _case.fetchEvents();
    } on Object {
      // Transitions are supplementary. If this read is unavailable, no
      // previously visible transition should outlive the failed refresh.
      if (!isClosed && generation == _eventsGeneration) {
        _events = _noEvents;
        _refresh();
      }
      return;
    }
    if (isClosed || generation != _eventsGeneration) return;
    _events = events;
    _refresh();
  }

  void selectDay(DateTime day) => _refresh(day: day);
  void shiftWeek(int delta) =>
      selectDay(dashboardDay(state.selectedDay, 7 * delta));
  void setFilter(DashboardFilter filter) => _refresh(filter: filter);
  void selectCard(int index) => _refresh(index: index);
  void _refresh({
    DateTime? today,
    DateTime? day,
    DashboardFilter? filter,
    int? index,
  }) {
    final next = _case.project(
      field: _field,
      readIds: _read,
      today: today ?? state.today,
      selectedDay: day ?? state.selectedDay,
      filter: filter ?? state.filter,
      cardIndex: index ?? state.cardIndex,
      events: _events,
      results: _results,
      undoIds: _undo,
    );
    _undo = next.undoableIds;
    emit(next);
  }

  Future<bool> markRead(String id, {bool undoable = true}) => _change(
    {
      for (final e in state.news)
        if (e.id == id) id,
    },
    read: true,
    undoable: undoable,
  );

  /// On retry, pass the immutable news [batch] captured at the original tap.
  Future<bool> markAll({List<DashboardEvent>? batch}) =>
      _change({for (final e in batch ?? state.news) e.id}, read: true);
  Future<bool> undo() => _change(_undo, read: false);

  /// Freeze IDs at tap time. Serialize persistence, not gestures, and reverse
  /// only a failed delta (not the whole Field or a subsequent user action).
  Future<bool> _change(
    Set<String> ids, {
    required bool read,
    bool undoable = true,
  }) {
    if (ids.isEmpty || isClosed) return Future.value(true);
    void apply(Set<String> marks, Set<String> ids, {required bool read}) {
      if (read) {
        marks.addAll(ids);
      } else {
        marks.removeAll(ids);
      }
    }

    _pending.add((ids: ids, read: read));
    apply(_read!, ids, read: read);
    if (undoable) _undo = read ? ids : const {};
    _refresh();
    final result = _writes.then((_) async {
      _pending.removeAt(0);
      try {
        await _case.update(viewerId, ids, read: read);
        apply(_saved, ids, read: read);
        return true;
      } on Object {
        if (!isClosed) {
          // A later gesture may have touched the same ID (e.g. immediate
          // Undo). Replay remaining optimistic changes over committed marks.
          final marks = {..._saved};
          for (final change in _pending) {
            apply(marks, change.ids, read: change.read);
          }
          _read = marks;
          // A failed Undo is retryable unless another dismissal took its place.
          if (!read && _undo.isEmpty) _undo = ids;
          _undo = _undo.intersection(marks);
          _refresh();
        }
        return false;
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
