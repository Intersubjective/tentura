enum AgentOperationUndoStatus { available, unavailable, undone }

typedef AgentOperationPage = ({List<AgentOperation> items, String? nextCursor});

final class AgentOperationEffect {
  const AgentOperationEffect(this.name) : removed = false;
  const AgentOperationEffect.removedPerson() : name = null, removed = true;

  final String? name;
  final bool removed;
}

/// One entry in a grant's activity log. The ID is the server's undo handle.
final class AgentOperation {
  const AgentOperation({
    required this.id,
    required this.effects,
    required this.undoStatus,
  });

  final String id;
  final List<AgentOperationEffect> effects;
  final AgentOperationUndoStatus undoStatus;

  AgentOperation markUndone() => AgentOperation(
    id: id,
    effects: effects,
    undoStatus: AgentOperationUndoStatus.undone,
  );
}
