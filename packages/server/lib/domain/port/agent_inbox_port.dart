import '../attention/attention_models.dart';

/// `inbox_item.status`: a value's index is the number the column stores.
enum AgentInboxStatus {
  needsMe,
  watching,
  rejected,
  closedBeforeResponse,
  deletedBeforeResponse,
}

typedef AgentInboxItem = ({
  String requestId,
  AgentInboxStatus status,
  DateTime latestForwardAt,

  /// The viewer's own words about a quiet rejection, for the viewer only.
  String privateNote,
  DateTime? tombstoneDismissedAt,
});

/// The person's own stance on Requests forwarded to them. Items follow the
/// app: a Request with the person's active help offer is not in the inbox,
/// and one they can no longer see is unavailable.
abstract interface class AgentInboxPort {
  /// Newest forward first, after [after].
  Future<List<AgentInboxItem>> list({
    required String userId,
    required AgentInboxStatus status,
    required AttentionCursor? after,
    required int limit,
  });

  /// Null when the Request is not in the person's inbox.
  Future<AgentInboxItem?> read({
    required String userId,
    required String requestId,
  });

  /// Moves the item between the person's own decisions. False, with nothing
  /// changed, when there is no such item or it has already ended.
  Future<bool> watch({required String userId, required String requestId});

  Future<bool> returnToNeedsMe({
    required String userId,
    required String requestId,
  });

  /// Tells nobody; [privateNote] stays with the person.
  Future<bool> rejectQuietly({
    required String userId,
    required String requestId,
    required String privateNote,
  });

  /// Puts an answered or ended card away; repeating it keeps the first time.
  /// False when the card still awaits an answer or is unavailable.
  Future<bool> dismissCard({
    required String userId,
    required String requestId,
  });
}
