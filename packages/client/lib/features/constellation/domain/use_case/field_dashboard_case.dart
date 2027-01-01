import 'package:injectable/injectable.dart';
import 'package:tentura_root/domain/constellation/constellation_field_event.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import '../entity/constellation_field.dart';
import '../entity/field_dashboard.dart';
import '../port/dashboard_read_port.dart';

/// The command covers a whole selection or Request, including unloaded rows.
/// The captured keys still apply if a refresh brings a newer selection.
typedef PendingDashboardRead = ({DashboardCommand command, Set<String> keys});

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
    List<PendingDashboardRead> pending = const [],
    bool canUndo = false,
    bool loaded = false,
  }) {
    var visible = snapshot;
    final keys = <String>{};
    final opened = <String>{};
    for (final read in pending) {
      keys.addAll(read.keys);
      switch (read.command) {
        case ReadSelection(:final selection)
            when selection == visible?.selection:
          visible = null;
        case OpenDashboardRequest(:final selection, :final beaconId)
            when selection == visible?.selection:
          opened.add(beaconId);
        default:
          break;
      }
    }
    final hidden = <String>{};
    final news = <DashboardEvent>[];
    var removed = 0;
    if (visible != null) {
      for (final event in visible.events) {
        if (keys.contains(event.key) || opened.contains(event.beaconId)) {
          removed++;
          if (event.type == ConstellationFieldEventType.newRequest) {
            hidden.add(event.beaconId);
          }
        } else {
          news.add(DashboardEvent(event, visible.selection));
        }
      }
      // A displayed card can be new even if its event is on a later page.
      for (final id in opened) {
        if (visible.unreadRequestIds.contains(id) && hidden.add(id)) removed++;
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
                visible != null &&
                visible.unreadRequestIds.contains(request.id) &&
                !hidden.contains(request.id),
          ),
    ];
    return FieldDashboard(
      entries: entries,
      news: news,
      totalUnread: (visible?.totalUnread ?? 0) - removed,
      newCount: (visible?.openNew ?? 0) - hidden.length,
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
