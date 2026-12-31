import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/dashboard_read_storage_port.dart';
import 'package:tentura_server/domain/request_context.dart';

import '../database/tentura_db.dart';
import 'constellation_field_repository.dart' show readCustomSelectTimestamptz;

@LazySingleton(as: DashboardReadStoragePort)
final class DashboardReadStorageRepository implements DashboardReadStoragePort {
  const DashboardReadStorageRepository(this._database);

  final TenturaDb _database;

  String get _viewer =>
      RequestContext.current?.actor ?? (throw const UnauthorizedException());

  @override
  Future<DateTime> transitionLowerBound([String? viewerId]) async {
    final row = await _database
        .customSelect(
          r'SELECT public.ensure_dashboard_activation($1) AS activated_at',
          variables: [Variable.withString(viewerId ?? _viewer)],
          readsFrom: {_database.dashboardActivations},
        )
        .getSingle();
    final activatedAt = _timestamp(row, 'activated_at');
    return activatedAt.subtract(const Duration(hours: 168));
  }

  @override
  Future<void> markRead(DashboardEventIdentity event, String operationId) =>
      _database
          .into(_database.dashboardEventReads)
          .insert(
            DashboardEventReadsCompanion.insert(
              viewerId: _viewer,
              beaconId: event.beaconId,
              eventKey: event.key,
              operationId: operationId,
            ),
            onConflict: DoNothing(),
          );

  @override
  Future<Map<String, DashboardEventRead>> readMarks(
    Iterable<DashboardEventIdentity> events,
  ) async {
    final viewer = _viewer;
    final keys = events.map((event) => event.key).toSet();
    if (keys.isEmpty) return const {};
    final rows = await _database.managers.dashboardEventReads
        .filter((row) => row.viewerId.id(viewer) & row.eventKey.isIn(keys))
        .get();
    return {
      for (final row in rows)
        row.eventKey: (
          operationId: row.operationId,
          readAt: row.readAt.dateTime.toUtc(),
        ),
    };
  }

  static DateTime _timestamp(QueryRow row, String column) =>
      readCustomSelectTimestamptz(row.data[column]) ??
      (throw FormatException('Missing $column'));
}
