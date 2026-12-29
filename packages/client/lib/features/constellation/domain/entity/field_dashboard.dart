import 'constellation_field.dart';

enum DashboardFilter { all, week, weekend }

/// Civil dates, never fixed 24-hour durations (including across DST).
DateTime dashboardDay(DateTime instant, [int offset = 0]) {
  final local = instant.toLocal();
  return DateTime(local.year, local.month, local.day + offset);
}

List<DateTime> dashboardWeek(DateTime day) {
  final local = dashboardDay(day);
  return List.generate(7, (i) => dashboardDay(local, i + 1 - local.weekday));
}

final class DashboardEntry {
  const DashboardEntry({
    required this.request,
    required this.author,
    required this.isNew,
  });
  final ConstellationRequest request;
  final ConstellationPerson? author;
  final bool isNew;
  String get id => request.id;
  DateTime? get start => request.startAt?.toLocal();
}

/// A projection of one Field response; never combines stale and fresh rows.
final class FieldDashboard {
  FieldDashboard({
    required Iterable<DashboardEntry> entries,
    required this.capped,
    required this.today,
    required this.selectedDay,
    required this.filter,
    required this.cardIndex,
    required this.ready,
    required this.canUndo,
  }) : all = List.unmodifiable(entries);

  final bool ready;
  final bool capped;
  final bool canUndo;
  final List<DashboardEntry> all;
  final DateTime today;
  final DateTime selectedDay;
  final DashboardFilter filter;
  final int cardIndex;
  String count(int n) => capped ? '$n+' : '$n';
  late final List<DashboardEntry> news = List.unmodifiable(
    all.where((e) => e.isNew),
  );
  late final List<DashboardEntry> carousel = List.unmodifiable(all.take(5));
  List<DateTime> get week => dashboardWeek(selectedDay);

  late final _days = _byStart();
  Map<DateTime, List<DashboardEntry>> _byStart() {
    final days = <DateTime, List<DashboardEntry>>{};
    for (final entry in all) {
      if (entry.start case final start?) {
        (days[dashboardDay(start)] ??= []).add(entry);
      }
    }
    for (final rows in days.values) {
      rows.sort((a, b) {
        final order = a.start!.compareTo(b.start!);
        return order == 0 ? a.id.compareTo(b.id) : order;
      });
    }
    return days.map((key, value) => MapEntry(key, List.unmodifiable(value)));
  }

  List<DashboardEntry> onDay(DateTime date) =>
      _days[dashboardDay(date)] ?? const [];
  bool hasNews(DateTime date) => onDay(date).any((e) => e.isNew);

  /// Filters refer to the current Monday–Sunday, not the browsed calendar.
  List<DashboardEntry> filtered(DashboardFilter selection) =>
      switch (selection) {
        DashboardFilter.all => all,
        DashboardFilter.week => dashboardWeek(
          today,
        ).expand(onDay).toList(growable: false),
        DashboardFilter.weekend => dashboardWeek(
          today,
        ).skip(5).expand(onDay).toList(growable: false),
      };
}
