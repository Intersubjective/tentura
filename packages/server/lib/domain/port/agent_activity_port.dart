import '../util/agent_operation_digest.dart';

typedef ActivityEffect = ({String entityId, String? name, bool removed});
typedef AgentActivityPage = ({List<AgentActivity> items, String? nextCursor});

/// The same closed set determines both which buttons to offer and which
/// commands the server will execute. No target is supplied by the caller.
sealed class AgentUndo {
  const AgentUndo();
}

final class RestoreLayout extends AgentUndo {
  const RestoreLayout(this.snapshotId);
  final String snapshotId;
}

final class RestoreTags extends AgentUndo {
  const RestoreTags(this.handle);
  final String handle;
}

final class DeleteDraft extends AgentUndo {
  const DeleteDraft(this.beaconId);
  final String beaconId;
}

final class CancelShare extends AgentUndo {
  const CancelShare(this.count);
  final int count;
}

final class Disconnect extends AgentUndo {
  const Disconnect(this.personId);
  final String personId;
}

typedef AgentActivity = ({
  String id,
  String tool,
  String operationId,
  String createdAt,
  bool undone,
  AgentUndo? undo,
  List<ActivityEffect> effects,
});

AgentUndo? activityUndo({
  required String grantId,
  required String tool,
  required String operationId,
  required Map<String, Object?> result,
  required String? handle,
  required String? draftCreationKey,
  required String? connectedPerson,
}) => switch ((tool, result)) {
  (
    'tentura_field_arrange' || 'tentura_field_pin' || 'tentura_field_unpin',
    {'snapshot_id': final String id},
  ) =>
    RestoreLayout(
      id,
    ),
  ('tentura_tags_apply', _) when handle != null => RestoreTags(handle),
  // The draft tool also edits existing Requests. Only undo creation.
  ('tentura_request_draft', {'request_id': final String id})
      when draftCreationKey ==
          deriveAgentOperationKey(grantId, tool, operationId, 0, 64) =>
    DeleteDraft(id),
  ('tentura_request_share', {'performed_count': final int n}) when n > 0 =>
    CancelShare(n),
  ('tentura_connect', _) when connectedPerson != null => Disconnect(
    connectedPerson,
  ),
  _ => null,
};

typedef ShareWithdrawal = ({
  int pending,
  List<({String id, bool created})> edges,
});

abstract interface class AgentActivityPort {
  Future<AgentActivityPage> list(String owner, String grantId, String? cursor);
  Future<AgentActivity?> lock(String owner, String id);
  Future<ShareWithdrawal> withdrawShare(String owner, String id);
  Future<void> markUndone(String id);
}
