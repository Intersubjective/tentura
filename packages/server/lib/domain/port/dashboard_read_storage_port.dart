import 'package:tentura_root/domain/constellation/constellation_field_event.dart';

/// Canonical identity: one new event per Request, and one transition event
/// per Request, type, and instant at PostgreSQL's microsecond precision.
final class DashboardEventIdentity {
  const DashboardEventIdentity._(this.beaconId, this.key);

  DashboardEventIdentity.newRequest(String beaconId)
    : this._(beaconId, '$beaconId:newRequest');

  DashboardEventIdentity.transition(
    String beaconId,
    ConstellationFieldEventType type,
    DateTime at,
  ) : this._(beaconId, '$beaconId:${type.name}:${at.microsecondsSinceEpoch}');

  final String beaconId;
  final String key;
}

typedef DashboardEventRead = ({String operationId, DateTime readAt});

/// Server-only persistence scoped to the current authenticated viewer.
abstract interface class DashboardReadStoragePort {
  /// Inclusive cutoff for closure and enough-help, not for new Requests.
  Future<DateTime> transitionLowerBound([String? viewerId]);

  /// Repeats preserve the original operation and timestamp.
  Future<void> markRead(DashboardEventIdentity event, String operationId);

  /// Only read events are returned, keyed by their canonical identity string.
  Future<Map<String, DashboardEventRead>> readMarks(
    Iterable<DashboardEventIdentity> events,
  );
}
