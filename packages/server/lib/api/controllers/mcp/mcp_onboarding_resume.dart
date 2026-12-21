import 'dart:async';
import 'dart:convert';

import 'package:tentura_server/consts/people_tag_consts.dart';
import 'package:tentura_server/domain/entity/onboarding_run.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/use_case/agent_onboarding_resume.dart';
import 'package:tentura_server/domain/util/email_auth_util.dart';

import 'mcp_invites_prepare.dart';
import 'mcp_registry.dart';
import 'mcp_tool_call.dart';

const mcpOnboardingResumeName = 'tentura_onboarding_resume';

/// A test harness may interrupt a run after a step commits. Only Shelf
/// context supplies the hook; it has no HTTP input.
const mcpOnboardingFailAfterKey = #tentura.test.onboardingFailAfter;

/// The harness hook asked to abort the request before its response.
final class McpTestCrash implements Exception {
  const McpTestCrash(this.step);
  final OnboardingStep step;
}

/// What only the dispatcher supplies: the operation this call writes under
/// and the first chunk index an earlier call of it did not commit.
typedef McpOnboardingDispatch = ({
  AgentOperationKey operation,
  int fence,
  int firstChunk,
});

const _maxItems = 200;
const _defaultLimit = 20;
const _maxLimit = 100;
const _maxTags = 10;
const _maxNote = 4000;
const _string = {'type': 'string'};
final _key = RegExp(r'^[A-Za-z0-9_.:-]{1,128}$');
final _personId = RegExp(r'^(PH|U)[0-9a-f]{12}$');

const _statuses = ['done', 'pending', 'changed', 'conflict', 'unavailable'];
const _interventions = [
  'confirmation_required',
  'conflict',
  'person_unavailable',
  'check_external_draft',
];
const _code = {
  'type': 'string',
  'enum': OnboardingCode.all,
  'description':
      'The existing limit that refused the item: retry after '
      'retry_after_seconds when given.',
};
const _intervention = {
  'type': 'string',
  'enum': _interventions,
  'description':
      'The user must decide before you go on: conflict (they changed what '
      'the run planned; their change is kept), person_unavailable (unknown, '
      'deleted or not their person), check_external_draft (you reported an '
      'unknown external draft outcome: check it before retrying) or '
      'confirmation_required (approve the call).',
};
const _retry = {'type': 'integer', 'minimum': 1};

McpPrincipalTool mcpOnboardingResume(
  AgentOnboardingResume onboarding,
  Uri origin,
) => (
  title:
      'Resume onboarding the selected people: create, invite, tag, note, '
      'draft and arrange only what is still missing. Nothing is sent.',
  requiredScopes: const [
    'people.write',
    'field.write',
    'requests.write',
  ],
  readOnlyHint: false,
  openWorldHint: true,
  destructiveHint: false,
  inputSchema: const {
    'type': 'object',
    'properties': {
      'operation_id': _string,
      'confirm': {'type': 'boolean'},
      'run_key': {
        'type': 'string',
        'pattern': r'^[A-Za-z0-9_.:-]{1,128}$',
        'description':
            'Your opaque key for this onboarding run. Repeat it with the same '
            'item_keys in any later session, also after 24 hours: the run is '
            'reconciled with the current state, never redone.',
      },
      'items': {
        'type': 'array',
        'minItems': 1,
        'maxItems': _maxItems,
        'items': {
          'type': 'object',
          'properties': {
            'item_key': {
              'type': 'string',
              'pattern': r'^[A-Za-z0-9_.:-]{1,128}$',
            },
            'person_id': _string,
            'name': _string,
            'email': _string,
            'invite': {'type': 'boolean'},
            'tags': {
              'type': 'array',
              'maxItems': _maxTags,
              'items': {
                'type': 'string',
                'minLength': 1,
                'maxLength': kPersonTagMaxNameLength,
              },
            },
            'note': {'type': 'string', 'maxLength': _maxNote},
            'external_draft': {
              'type': 'object',
              'description':
                  'Your own connector draft for this person. Tentura keeps '
                  'none of it; an unknown outcome asks you to check first.',
              'properties': {
                'key': _string,
                'outcome': {
                  'enum': ['created', 'unknown', 'none'],
                },
              },
              'required': ['outcome'],
              'additionalProperties': false,
            },
          },
          'required': ['item_key'],
          'oneOf': [
            {
              'required': ['person_id'],
            },
            {
              'required': ['name'],
            },
          ],
          'additionalProperties': false,
        },
      },
      'post': {
        'type': 'object',
        'properties': {'body': _string},
        'required': ['body'],
        'additionalProperties': false,
      },
      'arrange': {'type': 'boolean'},
      'since': {
        'type': 'string',
        'description': "A previous response's revision: report only changes.",
      },
      'limit': {
        'type': 'integer',
        'minimum': 1,
        'default': _defaultLimit,
        'maximum': _maxLimit,
      },
      'cursor': _string,
    },
    'required': ['run_key', 'items'],
    'additionalProperties': false,
  },
  outputSchema: const {
    'type': 'object',
    'properties': {
      'run_key': _string,
      'revision': _string,
      'unchanged': {'type': 'integer', 'minimum': 0},
      'next_cursor': {
        'type': ['string', 'null'],
      },
      'post': {
        'type': 'object',
        'properties': {
          'post_id': _string,
          'status': {
            'enum': ['draft', 'pending', 'changed', 'conflict', 'unavailable'],
          },
          'performed': {'type': 'boolean'},
          'code': _code,
          'retry_after_seconds': _retry,
          'intervention': _intervention,
          'reason': _string,
        },
        'required': ['status'],
      },
      'items': {
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': {
            'item_key': _string,
            'status': {'type': 'string', 'enum': _statuses},
            'person_id': _string,
            'person_state': {
              'enum': ['private_person', 'account', 'joining', 'merged'],
            },
            'link': {
              'type': 'string',
              'description':
                  'The personal link to pair with this person. Share it only '
                  'after the user approves.',
            },
            'tag_ids': {'type': 'array', 'items': _string},
            'note': {'type': 'boolean'},
            'performed': {
              'type': 'array',
              'items': {
                'enum': ['person', 'invite', 'tags', 'note', 'arrange'],
              },
            },
            'code': _code,
            'retry_after_seconds': _retry,
            'intervention': _intervention,
            'reason': _string,
          },
          'required': ['item_key', 'status'],
        },
      },
    },
    'required': ['run_key', 'revision', 'unchanged', 'items'],
  },
  invoke: (agent, arguments) async {
    final dispatch = arguments['onboarding'];
    final plan = _readPlan({...arguments}..remove('onboarding'));
    if (dispatch is AgentOperationDone) {
      final report = await onboarding.replay(plan, agent.principal.userId);
      return _output(plan, report, origin);
    }
    if (dispatch is! McpOnboardingDispatch) {
      throw StateError('The onboarding resume needs its operation');
    }
    final failAfter = Zone.current[mcpOnboardingFailAfterKey];
    final OnboardingReport report;
    try {
      report = await onboarding.resume(plan, (
        principal: agent.principal,
        operation: dispatch.operation,
        fence: dispatch.fence,
        firstChunk: dispatch.firstChunk,
        afterStep: (step) async {
          if (failAfter is FutureOr<bool> Function(String) &&
              await failAfter(step.name)) {
            throw McpTestCrash(step);
          }
        },
      ));
    } on AgentOperationStaleFence catch (error) {
      // Another call took the run over: it, not this one, finishes it.
      throw McpPrivateWriteRefusal({'code': error.code});
    }
    return _output(plan, report, origin);
  },
);

OnboardingPlan _readPlan(Map<String, Object?> arguments) {
  const fields = {
    'run_key',
    'items',
    'post',
    'arrange',
    'since',
    'limit',
    'cursor',
  };
  final runKey = arguments['run_key'];
  final items = arguments['items'];
  if (!arguments.keys.every(fields.contains) ||
      runKey is! String ||
      !_key.hasMatch(runKey) ||
      items is! List<Object?> ||
      items.isEmpty ||
      items.length > _maxItems) {
    throw const FormatException('Expected run_key and items');
  }
  final plans = [for (final item in items) _readItem(item)];
  if (plans.map((p) => p.itemKey).toSet().length != plans.length) {
    throw const FormatException('Each item_key may appear once');
  }
  final limit = arguments['limit'] ?? _defaultLimit;
  if (limit is! int || limit < 1 || limit > _maxLimit) {
    throw const FormatException('Invalid limit');
  }
  return OnboardingPlan(
    runKey: runKey,
    items: plans,
    limit: limit,
    postBody: switch (arguments['post']) {
      null => null,
      {'body': final String body} && final Map<String, Object?> post
          when post.length == 1 && body.trim().isNotEmpty =>
        body,
      _ => throw const FormatException('Invalid post'),
    },
    arrange: switch (arguments['arrange']) {
      null => false,
      final bool arrange => arrange,
      _ => throw const FormatException('Invalid arrange'),
    },
    since: switch (arguments['since']) {
      null => null,
      final String since => _readRevision(since),
      _ => throw const FormatException('Invalid since'),
    },
    offset: switch (arguments['cursor']) {
      null => 0,
      final String cursor => _readCursor(cursor),
      _ => throw const FormatException('Invalid cursor'),
    },
  );
}

OnboardingItemPlan _readItem(Object? value) {
  const fields = {
    'item_key',
    'person_id',
    'name',
    'email',
    'invite',
    'tags',
    'note',
    'external_draft',
  };
  if (value is! Map<String, Object?> || !value.keys.every(fields.contains)) {
    throw const FormatException('Invalid item');
  }
  final key = value['item_key'];
  final tags = value['tags'] ?? const <Object?>[];
  final note = switch (value['note']) {
    null => null,
    final String note when note.trim().isNotEmpty && note.length <= _maxNote =>
      note,
    _ => throw const FormatException('Invalid note'),
  };
  final target = switch ((
    value['person_id'],
    value['name'],
    value['email'],
  )) {
    (final String id, null, null) when _personId.hasMatch(id) =>
      OnboardingKnownPerson(id),
    (null, final String name, null) when name.trim().isNotEmpty =>
      OnboardingNewPerson(name),
    (null, final String name, final String email)
        when name.trim().isNotEmpty &&
            isValidAuthEmailFormat(normalizeAuthEmail(email)) =>
      OnboardingNewPerson(name, email: normalizeAuthEmail(email)),
    _ => throw const FormatException('Expected person_id or name'),
  };
  if (key is! String ||
      !_key.hasMatch(key) ||
      tags is! List<Object?> ||
      tags.length > _maxTags ||
      !tags.every(
        (tag) =>
            tag is String &&
            tag.trim().isNotEmpty &&
            tag.length <= kPersonTagMaxNameLength,
      )) {
    throw const FormatException('Invalid item');
  }
  return OnboardingItemPlan(
    itemKey: key,
    target: target,
    invite: switch (value['invite']) {
      null => false,
      final bool invite => invite,
      _ => throw const FormatException('Invalid invite'),
    },
    tags: [for (final tag in tags) '$tag'],
    note: note,
    // The assistant's key is never read, stored or returned.
    external: switch (value['external_draft']) {
      null => null,
      {'outcome': final String outcome} && final Map<String, Object?> draft
          when draft.keys.every(const {'key', 'outcome'}.contains) &&
              (draft['key'] == null || draft['key'] is String) =>
        switch (outcome) {
          'created' => OnboardingExternalOutcome.created,
          'unknown' => OnboardingExternalOutcome.unknown,
          'none' => OnboardingExternalOutcome.none,
          _ => throw const FormatException('Invalid external draft outcome'),
        },
      _ => throw const FormatException('Invalid external_draft'),
    },
  );
}

int _readRevision(String value) => switch (int.tryParse(value)) {
  final int revision when revision >= 0 && '$revision' == value => revision,
  _ => throw const FormatException('Invalid since'),
};

int _readCursor(String cursor) {
  try {
    final decoded = jsonDecode(utf8.decode(base64Url.decode(cursor)));
    if (decoded case {'o': final int offset} when offset >= 0) return offset;
  } on FormatException {
    // Reported below.
  }
  throw const FormatException('Invalid cursor');
}

String _cursor(int offset) =>
    base64Url.encode(utf8.encode(jsonEncode({'o': offset})));

Map<String, Object?> _output(
  OnboardingPlan plan,
  OnboardingReport report,
  Uri origin,
) => {
  'run_key': plan.runKey,
  'revision': '${report.revision}',
  'unchanged': report.unchanged,
  'next_cursor': switch (report.nextOffset) {
    final int offset => _cursor(offset),
    null => null,
  },
  if (report.post case final post?)
    'post': {
      'status': post.status,
      'post_id': ?post.postId,
      'performed': post.performed,
      ..._refusal(post.refusal),
      'intervention': ?_name(post.intervention),
      'reason': ?post.reason,
    },
  'items': [
    for (final item in report.items)
      {
        'item_key': item.itemKey,
        'status': item.status.name,
        if (item.status != OnboardingStatus.unavailable) ...{
          'person_id': ?item.personId,
          'person_state': ?switch (item.personState) {
            OnboardingPersonState.privatePerson => 'private_person',
            final OnboardingPersonState state => state.name,
            null => null,
          },
          'link': ?switch (item.inviteCode) {
            final String code => inviteLink(origin, code, null),
            null => null,
          },
          'tag_ids': item.tagIds,
          'note': item.note,
        },
        'performed': [for (final step in item.performed) step.name],
        ..._refusal(item.refusal),
        'intervention': ?_name(item.intervention),
        'reason': ?item.reason,
      },
  ],
};

Map<String, Object?> _refusal(OnboardingRefusal? refusal) => {
  if (refusal != null) ...{
    'code': refusal.code,
    'retry_after_seconds': ?refusal.retryAfterSeconds,
  },
};

String? _name(OnboardingIntervention? intervention) => switch (intervention) {
  OnboardingIntervention.confirmationRequired => 'confirmation_required',
  OnboardingIntervention.conflict => 'conflict',
  OnboardingIntervention.personUnavailable => 'person_unavailable',
  OnboardingIntervention.checkExternalDraft => 'check_external_draft',
  null => null,
};
