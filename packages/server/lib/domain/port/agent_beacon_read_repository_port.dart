import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

enum AgentBeaconRelation {
  author,
  helper,
  forwarded,
}

typedef AgentBeaconListItem = ({
  String id,
  String title,
  String? authorId,
  String? authorName,
  AgentBeaconRelation relation,
});

typedef AgentBeaconSummary = ({
  String id,
  String title,
  String description,
  String? authorId,
  String? authorName,
});

/// A readable Request's lifecycle, the viewer's relation and its timing.
typedef AgentRequestState = ({
  String id,
  BeaconStatus status,
  BeaconAccessLevel accessLevel,
  Set<BeaconAccessReason> accessReasons,
  bool viewerCanForward,
  DateTime createdAt,
  DateTime updatedAt,
  DateTime? statusChangedAt,
  DateTime? startAt,
  DateTime? endAt,

  /// Calendar date (`YYYY-MM-DD`), not an instant.
  String? deadlineDate,
});

/// Keyset position of a Request image: its gallery position, then its id.
typedef AgentRequestImageKey = ({int position, String id});

typedef AgentRequestImage = ({
  AgentRequestImageKey key,
  int width,
  int height,
});

abstract interface class AgentBeaconReadRepositoryPort {
  Future<List<AgentBeaconListItem>> listRequests({
    required String viewerId,
    required String? after,
    required int limit,
  });

  Future<AgentBeaconSummary?> readRequest({
    required String beaconId,
    required String viewerId,
  });

  /// Null when [viewerId] cannot read the Request (same rule as [readRequest]).
  Future<AgentRequestState?> readRequestState({
    required String beaconId,
    required String viewerId,
  });

  /// Images of a Request in gallery order, after [after]. The caller has
  /// already authorized the Request.
  Future<List<AgentRequestImage>> listRequestImages({
    required String beaconId,
    required AgentRequestImageKey? after,
    required int limit,
  });
}
