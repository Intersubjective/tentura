part of 'mcp_request_writes.dart';

const mcpPlanWritePrefix = 'tentura_request_plan_';
const _seq = {'type': 'integer', 'minimum': 0};
const _planTime = {
  'type': ['string', 'null'],
  'format': 'date-time',
};
final _stepFields = {
  'id': {'type': 'string', 'pattern': BeaconPlanConsts.stepIdPattern.pattern},
  'title': {'type': 'string', 'maxLength': BeaconPlanConsts.maxTitleLength},
  'description': {
    'type': 'string',
    'maxLength': BeaconPlanConsts.maxDescriptionLength,
  },
  'assigneeId': {
    'type': ['string', 'null'],
  },
  'startAt': _planTime,
  'endAt': _planTime,
};
const _ids = {'type': 'array', 'items': _string};
const _invalidPlan = McpPrivateWriteRefusal({'code': 'invalid_plan'});

extension _PlanWrites on McpRequestWrites {
  Map<String, McpPrincipalTool> get _planWrites => {
    '${mcpPlanWritePrefix}save': _planTool(
      'Save the complete ordered Plan; omitted steps are removed',
      {
        'base_revision_seq': _seq,
        'steps': {
          'type': 'array',
          'maxItems': BeaconPlanConsts.maxSteps,
          'items': {
            'type': 'object',
            'properties': _stepFields,
            'required': ['id'],
            'additionalProperties': false,
          },
        },
        'comment': {
          'type': 'string',
          'maxLength': BeaconPlanConsts.maxCommentLength,
        },
      },
      const ['base_revision_seq', 'steps'],
      (actor, id, args) async {
        final steps = args['steps'];
        if (steps is! List<Object?> ||
            steps.length > BeaconPlanConsts.maxSteps) {
          throw _invalidPlan;
        }
        return _plans.saveDraft(
          actorId: actor,
          beaconId: id,
          baseSeq: _sequence(args, 'base_revision_seq'),
          comment: _planText(args, 'comment') ?? '',
          draftFrom: (base) =>
              PlanSnapshot([for (final step in steps) _readStep(step, base)]),
        );
      },
    ),
    '${mcpPlanWritePrefix}restore': _planTool(
      'Restore a previous Plan as a new revision',
      const {'base_revision_seq': _seq, 'from_seq': _seq},
      const ['base_revision_seq', 'from_seq'],
      (actor, id, args) => _plans.restore(
        actorId: actor,
        beaconId: id,
        baseSeq: _sequence(args, 'base_revision_seq'),
        fromSeq: _sequence(args, 'from_seq'),
      ),
    ),
    '${mcpPlanWritePrefix}step_done': _planTool(
      'Mark a Plan step done or undo its completion',
      const {
        'step_id': _string,
        'done': {'type': 'boolean'},
      },
      const ['step_id', 'done'],
      (actor, id, args) async {
        if (args case {'step_id': final String step, 'done': final bool done}) {
          await _plans.setDone(
            actorId: actor,
            expectedBeaconId: id,
            stepId: step,
            done: done,
          );
          return null;
        }
        throw _invalidPlan;
      },
      reportsRevision: false,
    ),
    '${mcpPlanWritePrefix}step_cant_make': _planTool(
      'Report that I cannot make my Plan step; the "chat" option does not send a discussion message',
      const {
        'step_id': _string,
        'base_revision_seq': _seq,
        'option': {
          'enum': [
            PlanCantMakeOption.reschedule,
            PlanCantMakeOption.handover,
            PlanCantMakeOption.chat,
          ],
        },
        'newStartAt': _planTime,
        'newEndAt': _planTime,
        'toUserId': _string,
      },
      const ['step_id', 'base_revision_seq', 'option'],
      (actor, id, args) async {
        if (args case {
          'step_id': final String step,
          'option': final String option,
        }) {
          return _plans.cantMake(
            actorId: actor,
            expectedBeaconId: id,
            stepId: step,
            baseSeq: _sequence(args, 'base_revision_seq'),
            option: option,
            newStartAt: _planInstant(
              _planText(args, 'newStartAt', nullable: true),
            ),
            newEndAt: _planInstant(_planText(args, 'newEndAt', nullable: true)),
            toUserId: _planText(args, 'toUserId'),
          );
        }
        throw _invalidPlan;
      },
      destructive: true,
    ),
    '${mcpPlanWritePrefix}ack': _planTool(
      'Acknowledge Plan changes through a revision without completing steps',
      const {'upto_seq': _seq},
      const ['upto_seq'],
      (actor, id, args) async {
        await _plans.ack(
          actorId: actor,
          beaconId: id,
          uptoSeq: _sequence(args, 'upto_seq'),
        );
        return null;
      },
      reportsRevision: false,
    ),
  };

  McpPrincipalTool _planTool(
    String title,
    _Json fields,
    List<String> requiredFields,
    Future<PlanSaveOutcome?> Function(String, String, _Json) action, {
    bool destructive = false,
    bool reportsRevision = true,
  }) => _tool(
    title,
    {..._outward, ...fields},
    ['operation_id', 'request_id', ...requiredFields],
    (agent, args) async {
      final id = args['request_id'];
      if (id is! String) throw _unavailable;
      // Confirmation is independent of membership. Before disclosing any
      // result (even replayed merge IDs), check current admission. The case
      // checks again under the Request lock when applying the write.
      await _plans.requireReadable(beaconId: id, viewerId: agent.user.id);
      if (args['replay'] case AgentOperationDone(:final result)) {
        return result.fields;
      }
      try {
        final outcome = await action(agent.user.id, id, args);
        return {'request_id': id, ...?outcome?.toJson()};
      } on PlanEditConflictException catch (error) {
        throw McpPrivateWriteRefusal({
          'code': 'conflict',
          'revisionSeq': error.currentSeq,
          'stepIds': error.conflictStepIds,
        });
      } on PlanNotEditableException {
        throw const McpPrivateWriteRefusal({'code': 'plan_not_editable'});
      } on PlanDisabledException {
        throw const McpPrivateWriteRefusal({'code': 'plan_not_editable'});
      } on PlanStepNotFoundException {
        throw const McpPrivateWriteRefusal({'code': 'step_unavailable'});
      } on PlanActionStaleException {
        // In save this is the domain's rejection of a bad or foreign id.
        if (fields.containsKey('steps')) throw _invalidPlan;
        throw const McpPrivateWriteRefusal({'code': 'plan_action_stale'});
      } on PlanRestoreSourceMissingException {
        throw const McpPrivateWriteRefusal({'code': 'revision_not_found'});
      } on PlanAssigneeNotAdmittedException {
        throw const McpPrivateWriteRefusal({'code': 'assignee_unavailable'});
      } on PlanRateLimitedException {
        throw const McpPrivateWriteRefusal({'code': 'rate_limited'});
      } on PlanInvalidException {
        throw _invalidPlan;
      } on PlanTooLargeException {
        throw _invalidPlan;
      }
    },
    destructive: destructive,
    resultFields: reportsRevision
        ? {
            'outcome': {
              'enum': PlanSaveOutcomeKind.values.map((e) => e.name).toList(),
            },
            'revisionSeq': _seq,
            'theirStepIds': _ids,
            'theirActorIds': _ids,
          }
        : const {},
  );
}

int _sequence(_Json args, String key) => switch (args[key]) {
  final int seq when seq >= 0 => seq,
  _ => throw _invalidPlan,
};

String? _planText(_Json args, String key, {bool nullable = false}) =>
    switch (args[key]) {
      final String value => value,
      null when !args.containsKey(key) || nullable => null,
      _ => throw _invalidPlan,
    };

DateTime? _planInstant(String? value) {
  try {
    return _instant(value);
  } on FormatException {
    throw _invalidPlan;
  }
}

PlanStepSnapshot _readStep(Object? value, PlanSnapshot base) {
  if (value is! _Json || !value.keys.every(_stepFields.containsKey)) {
    throw _invalidPlan;
  }
  final id = value['id'];
  if (id is! String) throw _invalidPlan;
  final previous = base[id] ?? PlanStepSnapshot(id: id, title: '');
  return previous.copyWith(
    title: _planText(value, 'title'),
    description: _planText(value, 'description'),
    assigneeId: value.containsKey('assigneeId')
        ? () => _planText(value, 'assigneeId', nullable: true)
        : null,
    startAt: value.containsKey('startAt')
        ? () => _planInstant(_planText(value, 'startAt', nullable: true))
        : null,
    endAt: value.containsKey('endAt')
        ? () => _planInstant(_planText(value, 'endAt', nullable: true))
        : null,
  );
}
