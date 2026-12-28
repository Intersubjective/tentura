import 'package:tentura_root/consts.dart';
import 'package:tentura_root/domain/entity/beacon_post_lifetime.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/forward/forward_constants.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';
import 'package:tentura_server/domain/port/post_lock_port.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';
import 'package:tentura_server/domain/use_case/notification_preference_case.dart';
import 'package:tentura_server/domain/use_case/post_case.dart';
import 'package:tentura_server/domain/util/agent_operation_digest.dart';

import 'mcp_beacon_hero.dart';
import 'mcp_registry.dart';
import 'mcp_tool_call.dart';

const mcpPostPublishName = 'tentura_post_publish';

/// Set by the dispatcher, never by a caller: the draft attachments a
/// publication sends. It is part of what a confirmation approves.
const mcpPostAttachmentIds = 'attachment_ids';
const _draft = 'tentura_post_draft';
const _string = {'type': 'string'};
const _common = {
  'operation_id': _string,
  'post_id': _string,
  'body': {'type': 'string', 'maxLength': kBeaconDescriptionMaxLength},
};
const _draftFields = {
  ...mcpEditableHeroFields,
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

typedef SetPostPinned =
    Future<void> Function(String user, String post, {required bool pinned});

Map<String, McpPrincipalTool> mcpPostWrites(
  NotificationPreferenceCase preferences,
  PostLockPort locks,
  BeaconCase beacons,
  PostCase posts,
  ForwardCase forwards,
  MutatingUnitOfWorkPort work,
  AgentOperationPort operations,
  SetPostPinned setPinned,
) => {
  for (final change in McpPostChange.values)
    change.tool: _lifecycle(
      change,
      posts,
      preferences,
      locks,
      setPinned,
    ),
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
      final hero = readMcpHero(args, editable: true);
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
              hero: hero,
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
      final attachments = args[mcpPostAttachmentIds] ?? const <Object?>[];
      final rawNotes = args['notes'] ?? const <String, String>{};
      if (!args.keys.every(
            const {
              'post_id',
              'body',
              'recipient_ids',
              'notes',
              'operation',
              mcpPostAttachmentIds,
            }.contains,
          ) ||
          id is! String ||
          body is! String ||
          key is! AgentOperationKey ||
          ids is! List<Object?> ||
          attachments is! List<Object?> ||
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
          attachmentIds: attachments.whereType<String>().toSet(),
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
        final output = {
          'post_id': result.beaconId,
          'root_message_id': result.rootMessageId,
          'expires_at': result.expiresAt?.toUtc().toIso8601String(),
          'performed_count': result.alreadyPublished ? 0 : recipients.length,
        };
        return {
          'batch': (
            output: output,
            // Publishing empties the draft, so the audit keeps the IDs that
            // identify a repeat of this call.
            audit: AgentOperationResult.fromToolOutput({
              ...output,
              if (attachments.isNotEmpty) mcpPostAttachmentIds: attachments,
            }),
            units: recipients.length,
            effects: const <AgentOperationEffect>[],
          ),
        };
      } on PostDraftChangedException {
        throw const McpPrivateWriteRefusal({'code': 'draft_changed'});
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

/// Membership and lifetime affect the conversation. Only notification
/// preferences and pins are private; none of these operations deletes history.
enum McpPostChange {
  leave('leave', 'Leave an addressed Post'),
  returnTo('return', 'Return to a Post I left'),
  mute('mute', 'Mute my Post notifications', private: true),
  unmute('unmute', 'Clear my Post mute', private: true),
  pin('pin', 'Pin a Post in my list', private: true),
  unpin('unpin', 'Remove my Post pin', private: true),
  shorten('shorten', 'End my open Post earlier'),
  close('close', 'Close my open Post now');

  const McpPostChange(this.suffix, this.title, {this.private = false});
  final String suffix;
  final String title;
  final bool private;
  String get tool => 'tentura_post_$suffix';
}

final mcpPostChanges = {
  for (final change in McpPostChange.values) change.tool: change,
};

McpPrincipalTool _lifecycle(
  McpPostChange change,
  PostCase posts,
  NotificationPreferenceCase preferences,
  PostLockPort locks,
  SetPostPinned setPinned,
) {
  const instant = {'type': 'string', 'format': 'date-time'};
  final fields = {
    'post_id': _string,
    if (change == McpPostChange.shorten) 'expires_at': instant,
    if (change == McpPostChange.mute) 'muted_until': instant,
  };
  return (
    title: change.title,
    requiredScopes: const ['requests.write'],
    readOnlyHint: false,
    openWorldHint: !change.private,
    destructiveHint: false,
    inputSchema: {
      'type': 'object',
      'properties': {
        ...fields,
        'operation_id': _string,
        if (!change.private) 'confirm': const {'type': 'boolean'},
      },
      'required': [
        'operation_id',
        'post_id',
        if (change == McpPostChange.shorten) 'expires_at',
      ],
      'additionalProperties': false,
    },
    outputSchema: const {
      'type': 'object',
      'properties': {'post_id': _string},
      'required': ['post_id'],
    },
    invoke: (agent, args) async {
      final id = args['post_id'];
      if (id is! String || id.isEmpty || !args.keys.every(fields.containsKey)) {
        throw const FormatException('Invalid Post arguments');
      }
      final user = agent.principal.userId;
      try {
        switch (change) {
          case McpPostChange.leave:
            await posts.leave(userId: user, beaconId: id);
          case McpPostChange.returnTo:
            await posts.returnTo(userId: user, beaconId: id);
          case McpPostChange.shorten:
            await posts.shorten(
              userId: user,
              beaconId: id,
              expiresAt: mcpInstant(args['expires_at']),
            );
          case McpPostChange.close:
            await posts.close(userId: user, beaconId: id);
          case McpPostChange.mute:
          case McpPostChange.unmute:
          case McpPostChange.pin:
          case McpPostChange.unpin:
            // Mutes and pins also serve Requests. Recheck Post access under
            // the same lock as leave before changing either.
            await locks.lockForPostMutation(id);
            if (await posts.postSummary(viewerId: user, beaconId: id) == null) {
              throw postUnavailable;
            }
            if (change == McpPostChange.mute) {
              await preferences.setBeaconMute(
                accountId: user,
                beaconId: id,
                mutedUntil: args.containsKey('muted_until')
                    ? mcpInstant(args['muted_until'])
                    : null,
              );
            } else if (change == McpPostChange.unmute) {
              await preferences.clearBeaconMute(accountId: user, beaconId: id);
            } else {
              await setPinned(user, id, pinned: change == McpPostChange.pin);
            }
        }
      } on IdNotFoundException {
        throw postUnavailable;
      } on UnauthorizedException {
        throw postUnavailable;
      } on PostNotOpenException {
        if (change != McpPostChange.shorten && change != McpPostChange.close) {
          throw postUnavailable;
        }
        throw const McpPrivateWriteRefusal({'code': 'post_not_open'});
      } on PostLifetimeInvalidException {
        throw const McpPrivateWriteRefusal({'code': 'invalid_lifetime'});
      } on PostLifetimeExtendException {
        throw const McpPrivateWriteRefusal({'code': 'lifetime_extension'});
      }
      final output = {'post_id': id};
      return {
        'batch': (
          output: output,
          audit: AgentOperationResult(output),
          units: change.private ? 0 : 1,
          effects: [
            AgentOperationEffect(
              kind: AgentEffectKind.post,
              entityId: id,
              outcome: AgentEffectOutcome.updated,
            ),
          ],
        ),
      };
    },
  );
}

DateTime mcpInstant(Object? value) {
  final time = value is String ? DateTime.tryParse(value) : null;
  if (time == null || !time.isUtc) {
    throw const FormatException('Expected timestamp with offset');
  }
  return time;
}
