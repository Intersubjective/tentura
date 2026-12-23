part of 'mcp_request_writes.dart';

const _createChild = 'tentura_request_create_child';

final _childFields = {
  'operation_id': _string,
  'parent_request_id': _string,
  for (final MapEntry(:key, :value) in _draftFields.entries)
    if (key != 'request_id' && key != 'deadline_date') key: value,
  'fact_ids': _ids,
};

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
    final operation = args['operation_id'];
    final parent = args['parent_request_id'];
    final title = _title(args['title']);
    final description = args['description'];
    final facts = args['fact_ids'] ?? const <Object?>[];
    final (:needs, :primary) = _readNeeds(args);
    final timing = _readTiming(args);
    if (!args.keys.every(_childFields.containsKey) ||
        operation is! String ||
        parent is! String ||
        description is! String ||
        facts is! List<Object?> ||
        !facts.every((id) => id is String)) {
      throw const FormatException('Invalid child Request');
    }
    final key = AgentOperationKey(
      grantId: agent.principal.grantId,
      tool: _createChild,
      operationId: operation,
    );
    // Copying Fact files must not hold a transaction open, so the child and
    // the operation commit separately. The derived command id makes a rerun
    // after a crash between the two answer with the same child.
    final result = await runMcpPrivateWrite(_operations, key, args, (
      claim,
    ) async {
      try {
        final child = await _children.createChild(
          actorUserId: agent.principal.userId,
          parentBeaconId: parent,
          clientCommandId: deriveAgentOperationKey(
            key.grantId,
            key.tool,
            operation,
            0,
            64,
          ),
          title: title,
          description: description,
          needs: needs,
          primaryNeedSlug: primary,
          primaryNeedSlugProvided: primary != null,
          startAt: timing?.startAt,
          endAt: timing?.endAt,
          factIds: facts.whereType<String>().toList(),
          draft: true,
        );
        return AgentOperationResult({
          'request_id': child.beaconId,
          'copied_fact_ids': child.copiedFactIds,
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
