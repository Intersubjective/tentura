part of 'mcp_people_reads.dart';

const _planNullableString = {
  'type': ['string', 'null'],
};
const _planRows = {
  'type': 'array',
  'items': {'type': 'object'},
};

extension _PlanReads on McpPeopleReads {
  Map<String, McpPrincipalTool> get _planReads => {
    'tentura_request_plan': _planTool(
      'Read the current Plan or one step, with visible links',
      (agent, id, args) async {
        final page = _pageRequest(
          agent,
          args,
          'mcp-plan-links:$id',
          prefix: 'links_',
        );
        final step = _stringArgument(args, 'step_id');
        final viewer = agent.user.id;
        final plan = await _plans.view(beaconId: id, viewerId: viewer);
        if (step != null) {
          final matches = [
            if (plan['steps'] case final List<_Json> steps)
              for (final row in steps)
                if (row['id'] == step) row,
          ];
          if (matches.isEmpty) throw requestShareUnavailable;
          plan['steps'] = matches;
        }
        plan['links'] = await _requestLinks(
          id,
          viewer,
          page,
          includeBatons: agent.principal.effectiveScopes.contains(
            mcpDiscussionReadScope,
          ),
        );
        return plan;
      },
      inputs: {
        'step_id': const {'type': 'string'},
        for (final entry in McpPeopleReads._pageProperties.entries)
          'links_${entry.key}': entry.value,
      },
      output: const {
        'revisionSeq': {'type': 'integer'},
        'changeSeq': {'type': 'integer'},
        'lastEditedById': _planNullableString,
        'lastEditedAt': _planNullableString,
        'editable': {'type': 'boolean'},
        'tickable': {'type': 'boolean'},
        'steps': _planRows,
        'members': _planRows,
        'names': {'type': 'object'},
        'viewerPending': {
          'type': ['object', 'null'],
        },
        'links': {
          'type': 'object',
          'required': ['items', 'nextCursor'],
        },
      },
    ),
    'tentura_request_plan_revisions': _planTool(
      'Page Plan revisions newest first',
      (agent, id, args) async {
        final page = _pageRequest(agent, args, 'mcp-plan-revisions:$id');
        final history = await _plans.revisions(
          beaconId: id,
          viewerId: agent.user.id,
          limit: page.limit,
          beforeSeq: switch (page.after) {
            null => null,
            final String seq => int.parse(seq),
          },
        );
        final next = history['nextBeforeSeq'];
        history['nextCursor'] = next == null
            ? null
            : _cursor(page.cursorDomain, page.grantId, next.toString());
        return history;
      },
      inputs: McpPeopleReads._pageProperties,
      output: const {
        'items': _planRows,
        'names': {'type': 'object'},
        'nextCursor': _planNullableString,
      },
    ),
    'tentura_request_plan_revision': _planTool(
      'Read a Plan revision snapshot',
      (agent, id, args) {
        final seq = args['seq'];
        if (seq is! int || seq < 1) throw const FormatException('Expected seq');
        return _plans.revision(beaconId: id, viewerId: agent.user.id, seq: seq);
      },
      inputs: const {
        'seq': {'type': 'integer', 'minimum': 1},
      },
      output: const {
        'seq': {'type': 'integer'},
        'kind': {'type': 'integer'},
        'createdAt': {'type': 'string'},
        'steps': _planRows,
      },
    ),
  };

  McpPrincipalTool _planTool(
    String title,
    Future<_Json> Function(AuthenticatedAgent, String, _Json) read, {
    required _Json inputs,
    required _Json output,
  }) => _readTool(
    title,
    (agent, args) async {
      try {
        final result = await read(agent, _requestId(args), args);
        // Unlike named text fields, names are keyed by user ID.
        if (result['names'] case final Map<String, String> names) {
          result['names'] = {
            for (final entry in names.entries)
              entry.key: _authored(entry.value, entry.key, entry.value),
          };
        }
        return {for (final key in output.keys) key: result[key]};
      } on UnauthorizedException {
        throw requestShareUnavailable;
      } on BeaconNotRequestException {
        throw requestShareUnavailable;
      } on PlanRestoreSourceMissingException {
        throw requestShareUnavailable;
      }
    },
    properties: {
      'request_id': const {'type': 'string'},
      ...inputs,
    },
    requiredFields: ['request_id', if (inputs.containsKey('seq')) 'seq'],
    closed: true,
    outputFields: output.keys.toList(),
    outputProperties: output,
  );

  Future<_Json> _planObligations(
    String beaconId,
    String viewerId,
    _PageRequest page,
  ) async {
    final receipts = await _planAttention.obligationsFor(
      beaconId: beaconId,
      viewerId: viewerId,
    );
    final (:items, :nextCursor) = _page(page, receipts, (r) => r.receiptId);
    return {
      'items': [
        for (final receipt in items)
          {'kind': receipt.eventType.name, 'stepId': receipt.stepId},
      ],
      'nextCursor': nextCursor,
    };
  }
}
