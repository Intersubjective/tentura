enum AgentOperationUndoStatus { available, unavailable, undone }

/// One entry in a grant's activity log. The ID is the server's undo handle.
final class AgentOperation {
  const AgentOperation({
    required this.id,
    required this.effectNames,
    required this.undoStatus,
  });

  final String id;
  final List<String?> effectNames;
  final AgentOperationUndoStatus undoStatus;

  AgentOperation markUndone() => AgentOperation(
    id: id,
    effectNames: effectNames,
    undoStatus: AgentOperationUndoStatus.undone,
  );
}
