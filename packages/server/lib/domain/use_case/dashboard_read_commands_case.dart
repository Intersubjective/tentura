import 'package:injectable/injectable.dart';
import 'package:tentura_server/domain/port/constellation_field_events_port.dart';

@Singleton(order: 2)
final class DashboardReadCommandsCase {
  const DashboardReadCommandsCase(this._events);

  final ConstellationFieldEventsPort _events;

  Future<DashboardReadResult> readEvent({
    required String eventKey,
    required String operationId,
  }) => _events.applyDashboardRead(ReadDashboardEvent(eventKey), operationId);

  Future<DashboardReadResult> openRequest({
    required String beaconId,
    required String selection,
    required String operationId,
  }) => _events.applyDashboardRead(
    ReadDashboardSelection(selection, beaconId: beaconId),
    operationId,
  );

  Future<DashboardReadResult> markAll({
    required String selection,
    required String operationId,
  }) => _events.applyDashboardRead(
    ReadDashboardSelection(selection),
    operationId,
  );

  Future<DashboardReadResult> undo({
    required String receipt,
    required String operationId,
  }) => _events.applyDashboardRead(UndoDashboardRead(receipt), operationId);
}
