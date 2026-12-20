import 'package:tentura_root/consts.dart';
import 'package:tentura_root/domain/entity/beacon_post_lifetime.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/forward/forward_constants.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';
import 'package:tentura_server/domain/use_case/post_case.dart';
import 'package:tentura_server/domain/util/agent_operation_digest.dart';

import 'mcp_registry.dart';
import 'mcp_tool_call.dart';

const mcpPostPublishName = 'tentura_post_publish';
const _draft = 'tentura_post_draft';
const _string = {'type': 'string'};
const _common = {
  'operation_id': _string,
  'post_id': _string,
  'body': {'type': 'string', 'maxLength': kBeaconDescriptionMaxLength},
};
const _draftFields = {
  ..._common,
  'forward_policy': {
    'type': 'integer',
    'enum': [0, 1],
  },
  'lifetime_hours': {
    'type': 'integer',
    'minimum': BeaconPostLifetime.minHours,
    'maximum': BeaconPostLifetime.maxHours,
  },
};
const postUnavailable = McpPrivateWriteRefusal({'code': 'post_unavailable'});

Map<String, McpPrincipalTool> mcpPostWrites(
  BeaconCase beacons,
  PostCase posts,
  ForwardCase forwards,
  MutatingUnitOfWorkPort work,
  AgentOperationPort operations,
) => {
  _draft: (
    title: 'Save a private text Post draft',
    requiredScopes: const ['requests.write'],
    readOnlyHint: false,
    openWorldHint: false,
    destructiveHint: false,
    inputSchema: const {
      'type': 'object',
      'properties': _draftFields,
      'required': ['operation_id', 'body'],
      'additionalProperties': false,
    },
    outputSchema: const {
      'type': 'object',
      'properties': {'post_id': _string},
      'required': ['post_id'],
    },
    invoke: (agent, args) async {
      final operation = args['operation_id'];
      final id = args['post_id'];
      final body = args['body'];
      final hours = args['lifetime_hours'];
      if (!args.keys.every(_draftFields.containsKey) ||
          operation is! String ||
          id is! String? ||
          body is! String ||
          hours is! int?) {
        throw const FormatException('Invalid Post draft');
      }
      final policy = switch (args['forward_policy']) {
        0 => BeaconForwardPolicyValue.closed,
        1 => BeaconForwardPolicyValue.open,
        null => null,
        _ => throw const FormatException('Invalid forward_policy'),
      };
      final owner = agent.principal.userId;
      final key = AgentOperationKey(
        grantId: agent.principal.grantId,
        tool: _draft,
        operationId: operation,
      );
      try {
        final result = await work.run(
          actorUserId: owner,
          action: () => runMcpPrivateWrite(operations, key, args, (_) async {
            // Posts start empty. Save their composer fields in the same commit.
            final postId =
                id ??
                (await beacons.create(
                  userId: owner,
                  title: '',
                  kind: BeaconKind.post,
                  clientOpId: deriveAgentOperationKey(
                    key.grantId,
                    key.tool,
                    operation,
                    0,
                    64,
                  ),
                )).id;
            final settings = id != null && (policy == null || hours == null)
                ? await posts.draftSettings(authorId: owner, beaconId: postId)
                : null;
            await posts.updatePostDraft(
              authorId: owner,
              beaconId: postId,
              body: body,
              forwardPolicy:
                  policy ?? settings?.policy ?? BeaconForwardPolicyValue.open,
              lifetimeHours: hours ?? settings?.hours,
            );
            return AgentOperationResult({'post_id': postId});
          }),
        );
        return result.fields;
      } on IdNotFoundException {
        throw postUnavailable;
      } on UnauthorizedException {
        throw postUnavailable;
      } on BeaconCreateException {
        throw postUnavailable;
      } on PostLifetimeInvalidException {
        throw const McpPrivateWriteRefusal({'code': 'invalid_lifetime'});
      }
    },
  ),
  mcpPostPublishName: (
    title: 'Publish a text Post to the selected recipients',
    requiredScopes: const ['requests.write'],
    readOnlyHint: false,
    openWorldHint: true,
    destructiveHint: false,
    inputSchema: const {
      'type': 'object',
      'properties': {
        ..._common,
        'confirm': {'type': 'boolean'},
        'recipient_ids': {
          'type': 'array',
          'items': _string,
          'uniqueItems': true,
        },
        'notes': {
          'type': 'object',
          'additionalProperties': {
            'type': 'string',
            'maxLength': kForwardNoteMaxLength,
          },
        },
      },
      'required': ['post_id', 'body', 'recipient_ids'],
      'additionalProperties': false,
    },
    outputSchema: const {
      'type': 'object',
      'properties': {
        'post_id': _string,
        'root_message_id': _string,
        'expires_at': {'type': 'string', 'format': 'date-time'},
        'performed_count': {'type': 'integer'},
      },
      'required': ['post_id', 'root_message_id', 'expires_at'],
    },
    invoke: (agent, args) async {
      final id = args['post_id'];
      final body = args['body'];
      final ids = args['recipient_ids'];
      final key = args['operation'];
      final rawNotes = args['notes'] ?? const <String, String>{};
      if (!args.keys.every(
            const {
              'post_id',
              'body',
              'recipient_ids',
              'notes',
              'operation',
            }.contains,
          ) ||
          id is! String ||
          body is! String ||
          key is! AgentOperationKey ||
          ids is! List<Object?> ||
          rawNotes is! Map<String, Object?>) {
        throw const McpPrivateWriteRefusal({'code': 'invalid_post'});
      }
      final recipients = ids.whereType<String>().toSet();
      if (recipients.length != ids.length) {
        throw const McpPrivateWriteRefusal({'code': 'invalid_recipients'});
      }
      final notes = <String, String>{};
      for (final MapEntry(key: recipient, value: note) in rawNotes.entries) {
        if (!recipients.contains(recipient) ||
            note is! String ||
            note.runes.length > kForwardNoteMaxLength) {
          throw const McpPrivateWriteRefusal({'code': 'invalid_note'});
        }
        notes[recipient] = note;
      }
      final owner = agent.principal.userId;
      try {
        final post = await posts.postForPublication(
          authorId: owner,
          beaconId: id,
        );
        if (recipients.isNotEmpty && post.postRootMessageId == null) {
          final eligible = await forwards.eligiblePostRecipients(
            senderId: owner,
            beaconId: id,
            recipientIds: recipients,
          );
          final refused = recipients.difference(eligible);
          if (refused.isNotEmpty) {
            throw McpPrivateWriteRefusal({
              'code': 'recipients_unavailable',
              'items': [
                for (final recipient in refused)
                  {'recipient_id': recipient, 'reason': 'unavailable'},
              ],
            });
          }
        }
        final publication = PostCase.forAgentPublication(
          posts,
          grantId: key.grantId,
          clientMessageId: deriveAgentOperationKey(
            key.grantId,
            key.tool,
            key.operationId,
            0,
            64,
          ),
        );
        final result = await publication.publish(
          authorId: owner,
          beaconId: id,
          body: body,
          recipientIds: recipients.toList(),
          notes: notes,
          mentionUserIds: const [],
          mentionOffsets: const [],
          mentionLengths: const [],
        );
        return {
          'post_id': result.beaconId,
          'root_message_id': result.rootMessageId,
          'expires_at': result.expiresAt?.toUtc().toIso8601String(),
          'performed_count': result.alreadyPublished ? 0 : recipients.length,
        };
      } on IdNotFoundException {
        throw postUnavailable;
      } on UnauthorizedException {
        throw postUnavailable;
      } on BeaconCreateException {
        throw postUnavailable;
      } on PostNotOpenException {
        throw postUnavailable;
      }
    },
  ),
};
