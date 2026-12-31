import 'package:tentura_root/domain/constellation/constellation_field_event.dart';
import 'package:tentura_server/domain/entity/gql_public/image_public_record.dart';

import 'dashboard_read_storage_port.dart';

const kDashboardReadStringLimit = 1024;

const dashboardSnapshotPolicy = (
  lifetime: Duration(minutes: 30),
  maxSnapshotsPerViewer: 8,
);

typedef DashboardEventSnapshot = ({
  List<ConstellationFieldEvent<ImagePublicRecord>> events,
  int totalUnread,
  int openNew,
  Set<String> unreadRequestIds,
  String selection,
  String? continuation,
});

typedef DashboardReadResult = ({String receipt, int revision});

sealed class DashboardReadCommand {
  const DashboardReadCommand();
}

final class ReadDashboardEvent extends DashboardReadCommand {
  const ReadDashboardEvent(this.eventKey);
  final String eventKey;
}

/// A null beaconId means the whole frozen selection, never the live queue.
final class ReadDashboardSelection extends DashboardReadCommand {
  const ReadDashboardSelection(this.selection, {this.beaconId});
  final String selection;
  final String? beaconId;
}

final class UndoDashboardRead extends DashboardReadCommand {
  const UndoDashboardRead(this.receipt, {this.requireUnexpiredReceipt = false});
  final String receipt;
  final bool requireUnexpiredReceipt;
}

/// Public events on Requests still available to the viewer.
abstract interface class ConstellationFieldEventsPort {
  static const window = Duration(days: 7);

  /// Legacy rolling, capped transitions, independent of Dashboard marks.
  Future<ConstellationFieldEvents<ImagePublicRecord>> fetchFieldEvents({
    required String viewerId,
  });

  /// All unread joinable publications and eligible transitions for the actor.
  Future<List<ConstellationFieldEvent<ImagePublicRecord>>>
  fetchUnreadDashboardEvents();

  Future<DashboardEventSnapshot> readDashboardSnapshot({
    required List<String> displayedRequestIds,
    required String? continuation,
    String? viewerId,
  });

  Future<List<DashboardEventIdentity>> resolveSelection(String reference);

  Future<void> cleanupExpiredSnapshots();

  Future<DashboardReadResult> applyDashboardRead(
    DashboardReadCommand command,
    String operationId, {
    String? viewerId,
  });
}
