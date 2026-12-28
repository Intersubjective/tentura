import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_cover_source.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura_server/domain/attention/activity_target.dart';

/// How the viewer relates to a readable Request, closest first.
enum AgentBeaconRelation {
  author,
  helper,
  forwarded,
  steward,

  /// The viewer has a pending help offer on it.
  offered,

  /// Readable through a parent or child Request the viewer is a member of.
  context,
}

typedef AgentBeaconListItem = ({
  String id,
  String title,
  String? authorId,
  String? authorName,
  BeaconStatus status,
  AgentBeaconRelation relation,
});

/// Narrows the viewer's Requests to a search; the search also covers the
/// viewer's own drafts.
typedef AgentRequestSearch = ({
  /// Folded words that must each occur in the title or description.
  List<String> words,
  BeaconStatus? status,
  AgentBeaconRelation? relation,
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
  String? heroIconId,
  String? heroColorId,
  String? coverImageId,
  BeaconCoverSource coverSource,
  ({int epoch, DateTime closesAt, int extensionsUsed})? finalCheck,
  DateTime createdAt,
  DateTime updatedAt,
  DateTime? statusChangedAt,
  DateTime? startAt,
  DateTime? endAt,

  /// Calendar date (`YYYY-MM-DD`), not an instant.
  String? deadlineDate,

  /// Capability slugs in stored order; [primaryNeedSlug] is one of them.
  List<String> needs,
  String? primaryNeedSlug,
});

/// Keyset position of a Request image: its gallery position, then its id.
typedef AgentRequestImageKey = ({int position, String id});

typedef AgentRequestImage = ({
  AgentRequestImageKey key,
  int width,
  int height,
});

/// An unsettled receipt that requires the viewer's action.
typedef AgentObligation = ({
  String receiptId,
  String event,
  String? stepId,
  ActivityTarget? target,
});

/// A Request on the viewer's My Work with the attention its card shows.
typedef AgentWorkItem = ({
  String id,
  String title,
  String? authorId,
  String? authorName,
  BeaconStatus status,
  int unseenCount,
  List<AgentObligation> obligations,
});

abstract interface class AgentBeaconReadRepositoryPort {
  /// The [targets] that [viewerId] can open now, each mapped to itself, or to
  /// its Post when the Request it names is one. [discussions] tells whether
  /// the caller may read Discussion messages at all.
  Future<Map<ActivityTarget, ActivityTarget>> openTargets({
    required String viewerId,
    required bool discussions,
    required Iterable<ActivityTarget> targets,
  });

  /// The viewer's My Work by Request id. The active list holds their own
  /// Requests and drafts, the ones with their active offer, and every Request
  /// that still asks something of them; [archived] holds the other archived
  /// ones. Writes nothing. Targets are not access-checked.
  Future<List<AgentWorkItem>> listWork({
    required String viewerId,
    required bool archived,
    required String? after,
    required int limit,
  });

  /// Everything a Request still asks of [viewerId]. Writes nothing. Targets
  /// are not access-checked.
  Future<List<AgentObligation>> liveObligations({
    required String viewerId,
    required String beaconId,
  });

  /// Visible Hasura participant projections. Null means no access; an empty
  /// list is an authorized page with no matching people.
  Future<List<String>?> admittedHelpers({
    required String viewerId,
    required String beaconId,
    required String? after,
    required int limit,
    bool acquaintancesOnly = false,
  });

  Future<List<({String userId, int status})>?> helpOffers({
    required String viewerId,
    required String beaconId,
    required String? after,
    required int limit,
  });

  /// A former addressee can still see their own participation, not the Post.
  Future<bool> hasLeftPost({required String viewerId, required String postId});

  /// PostFirstResponsesFetch, restricted to the author. Null means unavailable.
  Future<List<String>?> firstResponders({
    required String viewerId,
    required String postId,
    required String? after,
    required int limit,
  });

  /// Readable Requests [viewerId] relates to, by id. With [search], only
  /// matches, plus the viewer's own matching drafts.
  Future<List<AgentBeaconListItem>> listRequests({
    required String viewerId,
    required String? after,
    required int limit,
    AgentRequestSearch? search,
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

  /// Images of a Request in gallery order, after [after]; none when
  /// [viewerId] cannot read the Request (same rule as [readRequest]).
  Future<List<AgentRequestImage>> listRequestImages({
    required String beaconId,
    required String viewerId,
    required AgentRequestImageKey? after,
    required int limit,
  });

  /// The Post holding draft attachment [attachmentId], if any. Who may read
  /// it is the Post's own rule.
  Future<String?> postOfDraftAttachment(String attachmentId);
}
