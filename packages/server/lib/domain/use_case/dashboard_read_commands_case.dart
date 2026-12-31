import 'package:injectable/injectable.dart';
import 'package:tentura_server/domain/port/constellation_field_events_port.dart';

@Singleton(order: 2)
final class DashboardReadCommandsCase {
  const DashboardReadCommandsCase(this._events);

  final ConstellationFieldEventsPort _events;

  Future<DashboardReadResult> readEvent({
    required String eventKey,
    required String operationId,
    String? viewerId,
  }) => _events.applyDashboardRead(
    ReadDashboardEvent(eventKey),
    operationId,
    viewerId: viewerId,
  );

  Future<DashboardReadResult> openRequest({
    required String beaconId,
    required String selection,
    required String operationId,
    String? viewerId,
  }) => _events.applyDashboardRead(
    ReadDashboardSelection(selection, beaconId: beaconId),
    operationId,
    viewerId: viewerId,
  );

  Future<DashboardReadResult> markAll({
    required String selection,
    required String operationId,
    String? viewerId,
  }) => _events.applyDashboardRead(
    ReadDashboardSelection(selection),
    operationId,
    viewerId: viewerId,
  );

  /// The wire contract enforces a receipt lifetime. Internal callers can
  /// still undo a durable operation independently of its selection's expiry.
  Future<DashboardReadResult> undo({
    required String receipt,
    required String operationId,
    String? viewerId,
    bool requireUnexpiredReceipt = false,
  }) => _events.applyDashboardRead(
    UndoDashboardRead(
      receipt,
      requireUnexpiredReceipt: requireUnexpiredReceipt,
    ),
    operationId,
    viewerId: viewerId,
  );
}
