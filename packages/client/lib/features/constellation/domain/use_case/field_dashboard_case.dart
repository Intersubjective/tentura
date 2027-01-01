import 'package:injectable/injectable.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura_root/domain/constellation/constellation_field_event.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import '../entity/constellation_field.dart';
import '../entity/field_dashboard.dart';
import '../port/constellation_field_events_port.dart';
import '../port/dashboard_read_port.dart';

@lazySingleton
final class FieldDashboardCase {
  const FieldDashboardCase(this._marks) : _events = null;

  @factoryMethod
  const FieldDashboardCase.withEvents(
    this._marks,
    ConstellationFieldEventsPort events,
  ) : _events = events;

  final DashboardReadPort _marks;
  final ConstellationFieldEventsPort? _events;

  Future<ConstellationFieldEvents<ImageEntity>> fetchEvents() async =>
      await _events?.fetch() ??
      (events: const <ConstellationFieldEvent<ImageEntity>>[], capped: false);

  Future<Set<String>> read(String viewerId) => _marks.read(viewerId);
  Future<void> update(String viewerId, Set<String> ids, {required bool read}) =>
      _marks.update(viewerId, ids, read: read);

  FieldDashboard project({
    required ConstellationField? field,
    required Set<String>? readIds,
    required DateTime today,
    required DateTime selectedDay,
    DashboardFilter filter = DashboardFilter.all,
    int cardIndex = 0,
    ConstellationFieldEvents<ImageEntity> events = (
      events: const [],
      capped: false,
    ),
    Set<String> hiddenRequestIds = const {},
    Set<String> undoIds = const {},
  }) {
    final authors = {
      for (final p in field?.peers ?? const <ConstellationPerson>[]) p.id: p,
    };
    final seen = <String>{};
    final entries = [
      for (final request in [
        ...?field?.requests,
        ...?field?.resolvedAnchorProjection.pinnedRequests,
      ])
        if (!hiddenRequestIds.contains(request.id) &&
            !request.isPlaceholder &&
            BeaconStatus.openFamilyValues.contains(request.status) &&
            seen.add(request.id))
          DashboardEntry(
            request: request,
            author: authors[request.authorId],
            isNew: readIds != null && !readIds.contains(request.id),
          ),
    ];
    return FieldDashboard(
      entries: entries,
      events: (
        capped: events.capped,
        events: [
          for (final event in events.events)
            if (!hiddenRequestIds.contains(event.beaconId)) event,
        ],
      ),
      readIds: readIds,
      undoIds: undoIds,
      capped: field?.requestsCapped ?? false,
      today: dashboardDay(today),
      selectedDay: dashboardDay(selectedDay),
      filter: filter,
      cardIndex: cardIndex.clamp(0, (entries.length - 1).clamp(0, 4)),
      ready: readIds != null,
    );
  }
}
