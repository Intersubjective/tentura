part of 'mcp_request_writes.dart';

const _createChild = 'tentura_request_create_child';

/// What the caller writes for a Request that starts from another object.
final _newRequestFields = {
  'operation_id': _string,
  for (final MapEntry(:key, :value) in _draftFields.entries)
    if (key != 'request_id' && key != 'deadline_date') key: value,
  ...mcpHeroFields,
  'fact_ids': _ids,
};
final _childFields = {
  ..._newRequestFields,
  'parent_request_id': _string,
  'source_message_id': _string,
};

typedef _NewRequest = ({
  String title,
  String description,
  String? needs,
  String? primary,
  BeaconHeroPatch hero,
  DateTime? startAt,
  DateTime? endAt,
  List<String> facts,
});

_NewRequest _readNewRequest(_Json args) {
  final title = _title(args['title']);
  final description = args['description'];
  final (:needs, :primary) = _readNeeds(args);
  final timing = _readTiming(args);
  if (description is! String) {
    throw const FormatException('Expected description');
  }
  return (
    title: title,
    description: description,
    needs: needs,
    primary: primary,
    hero: readMcpHero(args),
    startAt: timing?.startAt,
    endAt: timing?.endAt,
    facts: _readFactIds(args),
  );
}

List<String> _readFactIds(_Json args) {
  final facts = args['fact_ids'] ?? const <Object?>[];
  if (facts is! List<Object?> || !facts.every((id) => id is String)) {
    throw const FormatException('Invalid fact_ids');
  }
  return facts.whereType<String>().toList();
}

extension _ChildWrites on McpRequestWrites {
  Map<String, McpPrincipalTool> get _childWrites => {
    _createChild: _tool(
      'Save a private draft of a child Request, with copies of selected Facts',
      _childFields,
      const ['operation_id', 'parent_request_id', 'title', 'description'],
      _saveChildDraft,
      outward: false,
      resultFields: const {'copied_fact_ids': _ids},
    ),
  };

  Future<_Json> _saveChildDraft(AuthenticatedAgent agent, _Json args) async {
    final parent = args['parent_request_id'];
    final message = args['source_message_id'];
    final request = _readNewRequest(args);
    if (!args.keys.every(_childFields.containsKey) ||
        parent is! String ||
        message is! String? ||
        (message == null && args.containsKey('source_message_id')) ||
        (message != null && message.trim().isEmpty)) {
      throw const FormatException('Invalid child Request');
    }
    return _saveCopy(agent, _createChild, args, (commandId) async {
      final child = await _children.createChild(
        actorUserId: agent.principal.userId,
        parentBeaconId: parent,
        sourceMessageId: message,
        clientCommandId: commandId,
        title: request.title,
        description: request.description,
        hero: request.hero,
        needs: request.needs,
        primaryNeedSlug: request.primary,
        primaryNeedSlugProvided: request.primary != null,
        startAt: request.startAt,
        endAt: request.endAt,
        factIds: request.facts,
        draft: true,
      );
      return (id: child.beaconId, facts: child.copiedFactIds);
    });
  }

  /// Copying files must not hold a transaction open, so the draft and the
  /// operation commit separately. [save] gets a derived command id, and makes
  /// a rerun after a crash between the two answer with the same draft.
  Future<_Json> _saveCopy(
    AuthenticatedAgent agent,
    String tool,
    _Json args,
    Future<({String? id, List<String> facts})> Function(String commandId) save,
  ) async {
    final operation = args['operation_id'];
    if (operation is! String) {
      throw const FormatException('Expected operation_id');
    }
    final key = AgentOperationKey(
      grantId: agent.principal.grantId,
      tool: tool,
      operationId: operation,
    );
    final result = await runMcpPrivateWrite(_operations, key, args, (
      claim,
    ) async {
      try {
        final draft = await save(_commandId(key));
        return AgentOperationResult({
          'request_id': draft.id,
          'copied_fact_ids': draft.facts,
        });
      } catch (_) {
        await _operations.withdraw(key, claim.fence);
        rethrow;
      }
    });
    // JSONB does not preserve key order. Render the same text on replay.
    return {
      for (final field in const ['request_id', 'copied_fact_ids'])
        field: result.fields[field],
    };
  }
}

String _commandId(AgentOperationKey key) =>
    deriveAgentOperationKey(key.grantId, key.tool, key.operationId, 0, 64);
