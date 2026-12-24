import 'package:tentura_server/domain/entity/phantom_invite.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';

import 'mcp_read_output.dart';
import 'mcp_registry.dart';
import 'mcp_tool_call.dart';

const mcpInvitesPrepareName = 'tentura_invites_prepare';
const _string = {'type': 'string'};

/// Replaying an operation_id reports the first call's outcome with each
/// person's current link, so a link rotated since then is never resurrected.
const inviteReplayKey = {
  'type': 'string',
  'description':
      'Replay with the same operation_id to repeat the first outcome without '
      'new effects; it returns the current link, even after a rotation.',
};
final _phantomId = RegExp(r'^PH[0-9a-f]{12}$');
final inviteRequestId = RegExp(r'^B[0-9a-f]{12}$');
const _requestUnavailable = McpPrivateWriteRefusal({
  'code': 'request_unavailable',
  'message':
      'This Request cannot be shared: it does not exist, is closed, or you '
      'cannot forward it. Prepare the invitations without request_id.',
});

McpPrincipalTool mcpInvitesPrepare(PhantomCase people, Uri origin) => (
  title: 'Prepare invitation links for me to share. Nothing is sent.',
  requiredScopes: const ['people.write'],
  readOnlyHint: false,
  openWorldHint: true,
  destructiveHint: false,
  inputSchema: const {
    'type': 'object',
    'properties': {
      'operation_id': inviteReplayKey,
      'confirm': {'type': 'boolean'},
      'person_ids': {
        'type': 'array',
        'items': _string,
        'minItems': 1,
        'maxItems': kPhantomInviteBatchLimit,
        'uniqueItems': true,
      },
      'request_id': _string,
    },
    'required': ['person_ids'],
    'additionalProperties': false,
  },
  outputSchema: const {
    'type': 'object',
    'properties': {
      'performed_count': {'type': 'integer'},
      'results': {
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': {
            'person_id': _string,
            'reason': {
              'type': 'string',
              'description':
                  'Why no link was returned: not_found (unknown or not your '
                  'person), joining (the link was accepted and the account '
                  'is being linked) or merged (the person is now on '
                  'Tentura).',
            },
            'created': {'type': 'boolean'},
            'link': {
              'type': 'string',
              'description':
                  "The person's personal link. While a Request share to them "
                  'is pending it is the same invite_link '
                  'tentura_request_share returned, with request_title.',
            },
            'inviter_name': {'type': 'object'},
            'request_title': {'type': 'object'},
            'what_happens_on_signup': _string,
          },
          'required': ['person_id', 'created'],
        },
      },
    },
    'required': ['performed_count', 'results'],
  },
  invoke: (agent, arguments) async {
    // Only the dispatcher can supply a typed replay, never a JSON caller.
    final replay = arguments['replay'];
    final ids = arguments['person_ids'];
    final request = arguments['request_id'];
    if (ids is! List<Object?> ||
        ids.length > kPhantomInviteBatchLimit ||
        arguments.keys.any(
          (key) =>
              key != 'person_ids' &&
              key != 'request_id' &&
              !(key == 'replay' && replay is AgentOperationDone),
        )) {
      throw const FormatException(
        'Expected person_ids and optional request_id',
      );
    }
    final owner = agent.user;
    final List<PhantomInvite> invites;
    try {
      invites = await people.phantomInviteEnsureBatch(
        ownerId: owner.id,
        createMissing: replay == null,
        ids: [
          for (final id in ids)
            if (id is String && _phantomId.hasMatch(id))
              id
            else
              throw const FormatException('Invalid person_id'),
        ],
        requestId: switch (request) {
          null => null,
          final String id when inviteRequestId.hasMatch(id) => id,
          _ => throw const FormatException('Invalid request_id'),
        },
      );
    } on IdWrongException {
      throw const FormatException('Expected distinct phantom IDs');
    } on UnauthorizedException {
      throw _requestUnavailable;
    } on IdNotFoundException {
      throw _requestUnavailable;
    } on BeaconNotRequestException {
      throw _requestUnavailable;
    } on PostNotOpenException {
      throw _requestUnavailable;
    }
    // A replay reports the first call's new links and Request shares.
    final (created, shared) = switch (replay) {
      AgentOperationDone(:final result) => (
        _recordedIds(result, 'created_ids'),
        _recordedIds(result, 'shared_ids'),
      ),
      _ => (
        {
          for (final row in invites)
            if (row.created) row.phantomId,
        },
        {
          for (final row in invites)
            if (row.shareQueued) row.phantomId,
        },
      ),
    };
    // Each new link and each newly queued Request share is one outward unit.
    final performed = created.length + shared.length;
    final output = encodeMcpReadOutput({
      'performed_count': performed,
      'results': [
        for (final row in invites)
          {
            'person_id': row.phantomId,
            'created': created.contains(row.phantomId),
            if (row.reason case final reason?)
              'reason': reason == PhantomInviteSkip.notFound
                  ? 'not_found'
                  : reason.name,
            if (row.code case final code?) ...{
              'link': inviteLink(origin, code, row.share?.id),
              'inviter_name': {
                'text': owner.displayName,
                'authorId': owner.id,
                'author': owner.displayName,
              },
              if (row.share case final share?)
                'request_title': {
                  'text': share.title,
                  'authorId': share.authorId,
                  'author': share.author,
                },
              'what_happens_on_signup': switch ((row.share, request)) {
                (null, null) =>
                  'Your saved person is linked to their new Tentura account.',
                // request_id named the caller's own unpublished draft.
                (null, _) =>
                  'Your saved person is linked to their new Tentura account. '
                      'The Request was not shared with them: a draft is '
                      'never delivered. Share it after you publish it.',
                _ =>
                  'Their new Tentura account is linked and they receive the shared Request if it is still available.',
              },
            },
          },
      ],
    }, agent.principal);
    // Record recipients, never links, names or Request titles.
    return {
      'batch': (
        output: output,
        audit: AgentOperationResult({
          'created_ids': created.toList(),
          'shared_ids': shared.toList(),
          'performed_count': performed,
        }),
        units: performed,
        effects: [
          for (final row in invites)
            if (row.reason != PhantomInviteSkip.notFound)
              AgentOperationEffect(
                kind: AgentEffectKind.phantom,
                entityId: row.phantomId,
                outcome: row.created
                    ? AgentEffectOutcome.created
                    : AgentEffectOutcome.skipped,
              ),
        ],
      ),
    };
  },
);

Set<Object?> _recordedIds(AgentOperationResult result, String field) =>
    switch (result.fields[field]) {
      final List<Object?> ids => ids.toSet(),
      _ => const {},
    };

String inviteLink(Uri origin, String code, String? request) => origin
    .resolve('/invite/$code')
    .replace(queryParameters: request == null ? null : {'r': request})
    .toString();

typedef McpBatch = ({
  Map<String, Object?> output,
  AgentOperationResult audit,
  int units,
  List<AgentOperationEffect> effects,
});

Future<McpBatch> invokeMcpBatch(
  McpTool tool,
  Map<String, Object?> arguments,
) async {
  final response = await tool.invoke(arguments);
  if (response['batch'] case final McpBatch batch) return batch;
  throw StateError('Expected an MCP batch');
}
