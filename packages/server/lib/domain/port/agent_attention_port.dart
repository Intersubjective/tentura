import '../attention/activity_target.dart';
import '../entity/agent_auth.dart';

typedef AgentAttentionCursor = ({String windowId, String cursor});

typedef AgentAttentionEvent = ({
  String id,
  DateTime createdAt,
  String kind,
  String surface,
  String? requestId,
  String? userId,
  String? targetId,
  String? excerpt,

  /// Requires the viewer's action and is not settled; otherwise information.
  bool obligation,

  /// Null when the viewer cannot open what the event is about.
  ActivityTarget? target,
});

typedef AgentAttentionPage = ({
  String windowId,
  DateTime upper,
  String? nextCursor,
  List<AgentAttentionEvent> changes,
  List<AgentAttentionEvent> outstanding,
});

final class AgentAttentionInvalidCursor implements Exception {
  const AgentAttentionInvalidCursor();
}

abstract interface class AgentAttentionPort {
  /// Throws [AgentAttentionInvalidCursor] when the window cannot be resumed.
  Future<AgentAttentionPage> page(
    AgentPrincipal principal,
    AgentAttentionCursor? after,
    int limit,
  );

  /// Returns false for an unknown or not fully fetched window.
  Future<bool> acknowledge(String grantId, String windowId);

  /// Whether [operationId] is a Dismiss all this person started. Continuing
  /// any other id would start a new sweep under it.
  Future<bool> ownsSweep(String userId, String operationId);
}
