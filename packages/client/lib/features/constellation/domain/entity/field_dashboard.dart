import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura_root/domain/constellation/constellation_field_event.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'constellation_field.dart';
import 'dashboard_friend.dart';
import 'dashboard_result.dart';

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

enum DashboardEventType { created, closure, enoughHelp }

/// The identity used for the read mark is independent of its destination.
final class DashboardEvent {
  const DashboardEvent._({
    required this.id,
    required this.beaconId,
    required this.type,
    required this.title,
    required this.authorId,
    this.authorName,
    this.authorImage,
    this.occurredAt,
  });

  DashboardEvent.created(DashboardEntry entry)
    : this._(
        id: entry.id, // Retain the on-device marks from the new-only queue.
        beaconId: entry.id,
        type: DashboardEventType.created,
        title: entry.request.title,
        authorId: entry.request.authorId,
        authorName: entry.author?.displayName,
        authorImage: entry.author?.image,
      );

  static DashboardEvent? transition(
    ConstellationFieldEvent<ImageEntity> event,
  ) {
    final type = switch (event.type) {
      ConstellationFieldEventType.closure => DashboardEventType.closure,
      ConstellationFieldEventType.enoughHelp => DashboardEventType.enoughHelp,
      // Publications are for Dashboard V2. Field already projects them from
      // its Requests with the original on-device read IDs.
      ConstellationFieldEventType.newRequest => null,
    };
    if (type == null) return null;
    return DashboardEvent._(
      id: event.key,
      occurredAt: event.occurredAt,
      beaconId: event.beaconId,
      type: type,
      title: event.title,
      authorId: event.authorId,
      authorName: event.authorName,
      authorImage: event.authorImage,
    );
  }

  final String id;
  final String beaconId;
  final DateTime? occurredAt;
  final DashboardEventType type;
  final String title;
  final String authorId;
  final String? authorName;
  final ImageEntity? authorImage;
}

/// A projection of the Field and its authorized transition events.
final class FieldDashboard {
  FieldDashboard({
    required Iterable<DashboardEntry> entries,
    required ConstellationFieldEvents<ImageEntity> events,
    required Set<String>? readIds,
    required Set<String> undoIds,
    required this.capped,
    required this.today,
    required this.selectedDay,
    required this.filter,
    required this.cardIndex,
    required this.ready,
    this.results = const DashboardSection(),
    this.friends = const DashboardSection(),
    this.friendRequests = const DashboardSection(),
    this.selectedFriend,
  }) : all = List.unmodifiable(entries),
       _transitions = List.unmodifiable(events.events),
       _readIds = readIds == null ? null : Set.unmodifiable(readIds),
       _undoIds = Set.unmodifiable(undoIds),
       _eventsCapped = events.capped;

  final bool ready;
  final DashboardSection<DashboardResult> results;
  final DashboardSection<DashboardFriend> friends;
  final DashboardSection<DashboardFriendRequest> friendRequests;
  final Profile? selectedFriend;
  final bool capped;
  final List<DashboardEntry> all;
  final List<ConstellationFieldEvent<ImageEntity>> _transitions;
  final Set<String>? _readIds;
  final Set<String> _undoIds;
  final bool _eventsCapped;
  final DateTime today;
  final DateTime selectedDay;
  final DashboardFilter filter;
  final int cardIndex;
  String count(int n) => capped ? '$n+' : '$n';
  String get eventCount =>
      capped || _eventsCapped ? '${news.length}+' : '${news.length}';
  late final int newCount = all.where((e) => e.isNew).length;

  late final Set<String> undoableIds = Set.unmodifiable(
    _queue.map((e) => e.id).where(_undoIds.contains),
  );
  bool get canUndo => undoableIds.isNotEmpty;

  late final List<DashboardEvent> _queue = _alternate();
  late final List<DashboardEvent> news = List.unmodifiable(
    _queue.where((e) => _readIds?.contains(e.id) == false),
  );

  List<DashboardEvent> _alternate() {
    final groups = [
      for (final _ in DashboardEventType.values) <DashboardEvent>[],
    ];
    groups.first.addAll(all.map(DashboardEvent.created));
    for (final transition in _transitions) {
      final event = DashboardEvent.transition(transition);
      if (event != null) groups[event.type.index].add(event);
    }
    final longest = groups.fold(
      0,
      (n, group) => group.length > n ? group.length : n,
    );
    // Alternate before filtering read rows: dismissing an event must not
    // reorder the siblings that were already in the queue.
    return [
      for (var i = 0; i < longest; i++)
        for (final group in groups)
          if (i < group.length) group[i],
    ];
  }

  late final List<DashboardEntry> carousel = List.unmodifiable(all.take(5));
  List<DateTime> get week => dashboardWeek(selectedDay);

  // Keep one range per Request rather than expanding long ranges into dates.
  late final _ranges =
      [
        for (final entry in all)
          if (entry.request.status != BeaconStatus.enoughHelp.smallintValue)
            if (entry.start case final start?)
              (
                entry: entry,
                start: start,
                lastDay: _lastDay(start, entry.request.endAt),
              ),
      ]..sort((a, b) {
        final order = a.start.compareTo(b.start);
        return order == 0 ? a.entry.id.compareTo(b.entry.id) : order;
      });

  static DateTime _lastDay(DateTime start, DateTime? end) =>
      dashboardDay(end != null && !end.isBefore(start) ? end : start);

  Iterable<DashboardEntry> _overlapping(DateTime first, DateTime last) {
    final afterLast = dashboardDay(last, 1);
    return _ranges
        .takeWhile((range) => range.start.isBefore(afterLast))
        .where((range) => !range.lastDay.isBefore(first))
        .map((range) => range.entry);
  }

  final _days = <DateTime, List<DashboardEntry>>{};

  List<DashboardEntry> onDay(DateTime date) {
    final day = dashboardDay(date);
    return _days.putIfAbsent(
      day,
      () => List.unmodifiable(_overlapping(day, day)),
    );
  }

  bool hasNews(DateTime date) => onDay(date).any((e) => e.isNew);

  /// Filters refer to the current Monday–Sunday, not the browsed calendar.
  List<DashboardEntry> filtered(DashboardFilter selection) {
    if (selection == DashboardFilter.all) return all;
    final dates = dashboardWeek(today);
    return _overlapping(
      selection == DashboardFilter.weekend ? dates[5] : dates.first,
      dates.last,
    ).toList(growable: false);
  }
}
