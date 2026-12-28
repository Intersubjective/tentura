part of 'mcp_request_writes.dart';

const _reuse = 'tentura_request_reuse';
const mcpPostCreateRequestName = 'tentura_post_create_request';

const _reuseFields = {
  'operation_id': _string,
  'source_request_id': _string,
  'copy_plan': {'type': 'boolean'},
  'step_times': {
    'type': 'array',
    'maxItems': BeaconPlanConsts.maxSteps,
    'items': {
      'type': 'object',
      'properties': _stepTimeFields,
      'required': ['step_id'],
      'additionalProperties': false,
    },
  },
  'fact_ids': _ids,
};
const _stepTimeFields = {
  'step_id': _string,
  'start_at': {'type': 'string', 'format': 'date-time'},
  'end_at': {'type': 'string', 'format': 'date-time'},
};
const _inviteeFields = {
  'user_id': _string,
  'note': {'type': 'string', 'maxLength': kForwardNoteMaxLength},
};
final _growthFields = {
  ..._newRequestFields,
  'post_id': _string,
  'invitees': {
    'type': 'array',
    'items': {
      'type': 'object',
      'properties': _inviteeFields,
      'required': ['user_id'],
      'additionalProperties': false,
    },
  },
  'close_post': {'type': 'boolean'},
};

/// Starting a Request from existing work: a copy of another Request, or one
/// grown from a Post.
extension _RequestGrowth on McpRequestWrites {
  Map<String, McpPrincipalTool> get _growthWrites => {
    _reuse: _tool(
      'Save a private draft that reuses a Request, optionally with its Plan and selected Facts',
      _reuseFields,
      const ['operation_id', 'source_request_id'],
      _reuseRequest,
      outward: false,
      resultFields: const {'copied_fact_ids': _ids},
    ),
    mcpPostCreateRequestName: _tool(
      'Publish a Request grown from a Post and invite selected Post members',
      {
        ..._growthFields,
        'confirm': const {'type': 'boolean'},
      },
      const ['operation_id', 'post_id', 'title', 'description'],
      _growFromPost,
      resultFields: {
        'invitees': {
          'type': 'array',
          'items': {
            'type': 'object',
            'properties': {
              'user_id': _string,
              'outcome': {
                'enum': [for (final o in PostBudInviteOutcome.values) o.name],
              },
            },
            'required': const ['user_id', 'outcome'],
          },
        },
      },
    ),
  };

  Future<_Json> _reuseRequest(AuthenticatedAgent agent, _Json args) async {
    final source = args['source_request_id'];
    final copyPlan = args['copy_plan'] ?? false;
    final facts = _readFactIds(args);
    final times = _readStepTimes(args['step_times'] ?? const <Object?>[]);
    if (!args.keys.every(_reuseFields.containsKey) ||
        source is! String ||
        copyPlan is! bool) {
      throw const FormatException('Invalid Request reuse');
    }
    if (facts.toSet().length > kMaxFactCopySourcesPerCall) {
      throw const McpPrivateWriteRefusal({'code': 'invalid_request'});
    }
    final owner = agent.principal.userId;
    return _saveCopy(agent, _reuse, args, (commandId) async {
      try {
        final id =
            await _ownRequestByClientOp(owner, commandId) ??
            (await _beacons.forkRequest(
              sourceId: source,
              userId: owner,
              copyPlan: copyPlan,
              planStepTimes: times,
              factIds: facts,
              clientOpId: commandId,
            )).id;
        return (
          id: id,
          facts: await _facts.copiedSources(
            destinationBeaconId: id,
            sourceFactCardIds: facts.toSet().toList(),
          ),
        );
      } on BeaconCreateException {
        // The input is checked above: the caller cannot read the source.
        throw _unavailable;
      }
    });
  }

  Future<_Json> _growFromPost(AuthenticatedAgent agent, _Json args) async {
    final post = args['post_id'];
    final closePost = args['close_post'] ?? false;
    final key = args['operation'];
    final replay = args['replay'] is AgentOperationDone;
    final scannedFacts = args[mcpScannedFactTexts] ?? const <String>[];
    final request = _readNewRequest(args);
    final invitees = mcpPostInvitees(args['invitees']);
    if (!args.keys.every(
          (field) =>
              _growthFields.containsKey(field) ||
              const {
                'operation',
                'replay',
                mcpScannedFactTexts,
              }.contains(field),
        ) ||
        post is! String ||
        closePost is! bool ||
        key is! AgentOperationKey ||
        scannedFacts is! List<String>) {
      throw const FormatException('Invalid Request from a Post');
    }
    final owner = agent.principal.userId;
    if (!replay && invitees.isNotEmpty) {
      final mode = agent.principal.policy.admissionMode;
      if (mode == AgentAdmissionMode.off ||
          mode == AgentAdmissionMode.knownOnly &&
              !await _allKnown(owner, [for (final i in invitees) i.userId])) {
        throw _admissionDenied;
      }
    }
    final PostBudResult grown;
    try {
      // A repeat finds the stored result under the same command id.
      grown = await _growth.budFromPost(
        actorUserId: owner,
        postId: post,
        clientCommandId: _commandId(key),
        title: request.title,
        description: request.description,
        hero: request.hero,
        needs: request.needs,
        primaryNeedSlug: request.primary,
        primaryNeedSlugProvided: request.primary != null,
        startAt: request.startAt,
        endAt: request.endAt,
        factIds: request.facts,
        invitees: invitees,
        closePost: closePost,
      );
    } on BeaconChildCreateForbiddenException {
      throw postUnavailable;
    } on IdNotFoundException {
      throw postUnavailable;
    } on PostNotOpenException {
      throw postUnavailable;
    } on PostCloseForbiddenException {
      throw postUnavailable;
    }
    final id = grown.childBeaconId;
    if (id == null) throw _unavailable;
    final output = {
      'request_id': id,
      'invitees': [
        for (final person in grown.invitees)
          {'user_id': person.userId, 'outcome': person.outcome.name},
      ],
    };
    if (replay) return output;
    // The Request is live at once. Roll it back if a Fact was corrected
    // after its text was checked.
    final published = await _copiedFactTextsForPublication(id);
    if (!published.every(scannedFacts.contains)) {
      throw const McpPrivateWriteRefusal({'code': 'draft_changed'});
    }
    return {
      'batch': (
        output: output,
        audit: AgentOperationResult({'request_id': id}),
        units: mcpPostGrowthUnits(invitees),
        effects: [
          AgentOperationEffect(
            kind: AgentEffectKind.request,
            entityId: id,
            outcome: AgentEffectOutcome.created,
          ),
          for (final person in grown.invitees)
            if (person.outcome == PostBudInviteOutcome.invited)
              AgentOperationEffect(
                kind: AgentEffectKind.user,
                entityId: person.userId,
                outcome: AgentEffectOutcome.created,
              ),
        ],
      ),
    };
  }
}

/// Set by the dispatcher, never by a caller: the Fact texts it checked.
const mcpScannedFactTexts = 'scanned_fact_texts';

/// The people selected in [value], once each: the first entry wins, as in
/// PostBudCase.
List<PostBudInvitee> mcpPostInvitees(Object? value) {
  const invalid = FormatException('Invalid invitees');
  if (value == null) return const [];
  if (value is! List<Object?>) throw invalid;
  final selected = <String, PostBudInvitee>{};
  for (final entry in value) {
    if (entry is! _Json || !entry.keys.every(_inviteeFields.containsKey)) {
      throw invalid;
    }
    final id = entry['user_id'];
    final note = entry['note'];
    if (id is! String ||
        id.isEmpty ||
        id.trim() != id ||
        note is! String? ||
        (note != null && note.runes.length > kForwardNoteMaxLength)) {
      throw invalid;
    }
    selected.putIfAbsent(id, () => PostBudInvitee(userId: id, note: note));
  }
  return selected.values.toList();
}

bool mcpSelectsInvitees(Object? value) =>
    value is List<Object?> && value.isNotEmpty;

/// Publishing reaches somebody even when nobody is invited.
int mcpPostGrowthUnits(List<PostBudInvitee> invitees) =>
    invitees.isEmpty ? 1 : invitees.length;

Map<String, ({DateTime? startAt, DateTime? endAt})> _readStepTimes(
  Object? value,
) {
  const invalid = FormatException('Invalid step_times');
  if (value is! List<Object?> || value.length > BeaconPlanConsts.maxSteps) {
    throw invalid;
  }
  final times = <String, ({DateTime? startAt, DateTime? endAt})>{};
  for (final entry in value) {
    if (entry is! _Json || !entry.keys.every(_stepTimeFields.containsKey)) {
      throw invalid;
    }
    final step = entry['step_id'];
    if (step is! String || times.containsKey(step)) throw invalid;
    final timing = _readTiming(entry);
    final (startAt, endAt) = (timing?.startAt, timing?.endAt);
    if (startAt != null && endAt != null && endAt.isBefore(startAt)) {
      throw invalid;
    }
    times[step] = (startAt: startAt, endAt: endAt);
  }
  return times;
}
