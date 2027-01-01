import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/image_entity.dart';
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

/// Membership, order, totals and badges all come from one server selection.
final class DashboardSnapshot {
  const DashboardSnapshot({
    required this.events,
    required this.totalUnread,
    required this.openNew,
    required this.unreadRequestIds,
    required this.selection,
    this.continuation,
    this.loadedPages = 1,
  });

  final List<ConstellationFieldEvent<ImageEntity>> events;
  final int totalUnread;
  final int openNew;
  final Set<String> unreadRequestIds;
  final String selection;
  final String? continuation;
  final int loadedPages;

  DashboardSnapshot append(DashboardSnapshot page) {
    if (selection != page.selection) {
      throw StateError('Dashboard selection changed');
    }
    return DashboardSnapshot(
      events: [...events, ...page.events],
      totalUnread: page.totalUnread,
      openNew: page.openNew,
      unreadRequestIds: page.unreadRequestIds,
      selection: selection,
      continuation: page.continuation,
      loadedPages: loadedPages + 1,
    );
  }
}

/// Identity and selection are captured together so retry never targets arrivals.
final class DashboardEvent {
  DashboardEvent(ConstellationFieldEvent<ImageEntity> event, this.selection)
    : id = event.key,
      occurredAt = event.occurredAt,
      beaconId = event.beaconId,
      type = switch (event.type) {
        ConstellationFieldEventType.closure => DashboardEventType.closure,
        ConstellationFieldEventType.enoughHelp => DashboardEventType.enoughHelp,
        ConstellationFieldEventType.newRequest => DashboardEventType.created,
      },
      title = event.title,
      authorId = event.authorId,
      authorName = event.authorName,
      authorImage = event.authorImage;

  final String selection;
  final String id;
  final DateTime occurredAt;
  final String beaconId;
  final DashboardEventType type;
  final String title;
  final String authorId;
  final String? authorName;
  final ImageEntity? authorImage;
}

/// A projection of the Field and its authorized unread events.
final class FieldDashboard {
  FieldDashboard({
    required Iterable<DashboardEntry> entries,
    required Iterable<DashboardEvent> news,
    required this.totalUnread,
    required this.newCount,
    required this.canUndo,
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
       news = List.unmodifiable(news);

  static const previewLength = 3;
  bool get needsSpare =>
      news.length <= previewLength && news.length < totalUnread;

  final bool ready;
  final DashboardSection<DashboardResult> results;
  final DashboardSection<DashboardFriend> friends;
  final DashboardSection<DashboardFriendRequest> friendRequests;
  final Profile? selectedFriend;
  final bool capped;
  final List<DashboardEntry> all;
  final List<DashboardEvent> news;
  final int totalUnread;
  final int newCount;
  final bool canUndo;
  final DateTime today;
  final DateTime selectedDay;
  final DashboardFilter filter;
  final int cardIndex;
  String count(int n) => capped ? '$n+' : '$n';
  String get eventCount => '$totalUnread';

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
