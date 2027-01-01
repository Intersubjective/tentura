import 'package:injectable/injectable.dart';
import 'package:tentura_root/domain/constellation/constellation_field_event.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import '../entity/constellation_field.dart';
import '../entity/field_dashboard.dart';
import '../port/dashboard_read_port.dart';

@lazySingleton
final class FieldDashboardCase {
  const FieldDashboardCase(this._marks);

  final DashboardReadPort _marks;

  Future<DashboardSnapshot> fetchEvents({
    String? viewerId,
    List<DashboardEntry> displayed = const [],
    String? continuation,
  }) => _marks.fetch(
    viewerId: viewerId,
    displayed: displayed,
    continuation: continuation,
  );

  Future<DashboardReceipt> apply(
    String viewerId,
    DashboardCommand command,
    String operationId,
  ) => _marks.apply(viewerId, command, operationId);

  FieldDashboard project({
    required ConstellationField? field,
    required DateTime today,
    required DateTime selectedDay,
    DashboardSnapshot? snapshot,
    DashboardFilter filter = DashboardFilter.all,
    int cardIndex = 0,
    Set<String> pending = const {},
    bool canUndo = false,
    bool loaded = false,
  }) {
    final hidden = <String>{};
    final news = <DashboardEvent>[];
    var removed = 0;
    if (snapshot != null) {
      for (final event in snapshot.events) {
        if (pending.contains(event.key)) {
          removed++;
          if (event.type == ConstellationFieldEventType.newRequest) {
            hidden.add(event.beaconId);
          }
        } else {
          news.add(DashboardEvent(event, snapshot.selection));
        }
      }
    }
    final authors = {
      for (final p in field?.peers ?? const <ConstellationPerson>[]) p.id: p,
    };
    final seen = <String>{};
    final entries = [
      for (final request in [
        ...?field?.requests,
        ...?field?.resolvedAnchorProjection.pinnedRequests,
      ])
        if (!request.isPlaceholder &&
            BeaconStatus.openFamilyValues.contains(request.status) &&
            seen.add(request.id))
          DashboardEntry(
            request: request,
            author: authors[request.authorId],
            isNew:
                snapshot != null &&
                snapshot.unreadRequestIds.contains(request.id) &&
                !hidden.contains(request.id),
          ),
    ];
    return FieldDashboard(
      entries: entries,
      news: news,
      totalUnread: (snapshot?.totalUnread ?? 0) - removed,
      newCount: (snapshot?.openNew ?? 0) - hidden.length,
      canUndo: canUndo,
      capped: field?.requestsCapped ?? false,
      today: dashboardDay(today),
      selectedDay: dashboardDay(selectedDay),
      filter: filter,
      cardIndex: cardIndex.clamp(0, (entries.length - 1).clamp(0, 4)),
      ready: loaded,
    );
  }
}
