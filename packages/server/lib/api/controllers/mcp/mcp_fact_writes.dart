import 'dart:convert';

import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/entity/fact_copy_outcome.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/use_case/beacon_fact_card_case.dart';
import 'package:tentura_server/domain/use_case/saved_fact_case.dart';

import 'mcp_media.dart';
import 'mcp_registry.dart';
import 'mcp_request_share.dart' show requestShareUnavailable;
import 'mcp_tool_call.dart';

const _string = {'type': 'string'};
const _seq = {'type': 'integer', 'minimum': 1, 'maximum': 0x7fffffff};
const _visibility = {
  'type': 'integer',
  'enum': [0, 1],
};
const _edit = {'fact_id': _string, 'base_revision_seq': _seq};

enum FactWrite {
  pin(
    'tentura_fact_pin',
    'Pin a Fact, optionally from a discussion message',
    {'text': _string, 'visibility': _visibility},
    {'source_message_id': _string},
  ),
  correct(
    'tentura_fact_correct',
    'Correct a Fact, optionally selecting its attachments in order',
    {..._edit, 'text': _string},
    {
      'attachment_ids': {
        'type': 'array',
        'items': _string,
        'maxItems': kMaxRoomMessageAttachments,
        'uniqueItems': true,
      },
    },
  ),
  visibility(
    'tentura_fact_set_visibility',
    'Set Fact visibility: 0 with the Request, 1 discussion only',
    {'fact_id': _string, 'visibility': _visibility},
  ),
  remove('tentura_fact_remove', 'Permanently remove a Fact', {
    'fact_id': _string,
  }),
  restore('tentura_fact_restore', 'Restore a Fact revision as a new revision', {
    ..._edit,
    'from_seq': _seq,
  }),
  copy('tentura_fact_copy', 'Copy a Fact into a Request, Post or own draft', {
    'fact_id': _string,
  }),
  save('tentura_fact_save', 'Save a personal pointer to a Fact', {
    'fact_id': _string,
  }),
  unsave('tentura_fact_unsave', 'Drop a personal Fact pointer', {
    'fact_id': _string,
  }),
  attach('tentura_fact_attachment_add', 'Append an image to a Fact', {
    ..._edit,
    'file': mcpInlineFileSchema,
  });

  const FactWrite(
    this.name,
    this.title,
    this.inputs, [
    this.optional = const {},
  ]);
  final String name;
  final String title;
  final Map<String, Object?> inputs;
  final Map<String, Object?> optional;

  bool get private => this == save || this == unsave;

  McpPrincipalTool tool(BeaconFactCardCase facts, SavedFactCase saved) {
    final properties = {
      if (this != unsave) 'request_id': _string,
      ...inputs,
      ...optional,
    };
    final output = {
      'fact_id': _string,
      if (this == copy)
        'outcome': {
          'type': 'string',
          'enum': [for (final value in FactCopyOutcome.values) value.name],
        },
      if (inputs.containsKey('base_revision_seq')) 'revisionSeq': _seq,
    };
    return (
      title: title,
      requiredScopes: const ['discussions.write'],
      readOnlyHint: false,
      openWorldHint: !private && this != remove,
      destructiveHint: this == remove,
      inputSchema: {
        'type': 'object',
        'properties': {
          ...properties,
          'operation_id': _string,
          if (!private) 'confirm': const {'type': 'boolean'},
        },
        'required': [
          'operation_id',
          if (this != unsave) 'request_id',
          ...inputs.keys,
        ],
        'additionalProperties': false,
      },
      outputSchema: {
        'type': 'object',
        'properties': output,
        'required': output.keys.toList(),
      },
      invoke: (agent, args) async {
        if (args.keys.any(
          (key) =>
              !properties.containsKey(key) &&
              !((this == copy || this == visibility) && key == 'revisionSeq') &&
              !(this == remove && key == 'afterCommit'),
        )) {
          throw const FormatException('Unexpected Fact argument');
        }
        final owner = agent.principal.userId;
        late final request = _stringArg(args, 'request_id');
        try {
          late final id = _stringArg(args, 'fact_id');
          final int? seq;
          switch (this) {
            case copy:
              final result = await facts.copy(
                sourceFactCardId: id,
                destinationBeaconId: request,
                actorUserId: owner,
                expectedSourceRevision: _revision(args, 'revisionSeq'),
              );
              return {
                'fact_id': result.factCardId,
                'outcome': result.outcome.name,
              };
            case save:
              await saved.save(
                beaconId: request,
                factCardId: id,
                userId: owner,
              );
              seq = null;
            case unsave:
              // The operation log keeps only well-formed IDs, so any other
              // text could not be answered again on a retry.
              if (!isAgentEntityId(id)) throw requestShareUnavailable;
              await saved.unsave(factCardId: id, userId: owner);
              seq = null;
            case pin:
              final result = await facts.pin(
                beaconId: request,
                factText: _stringArg(args, 'text'),
                userId: owner,
                visibility: _visibilityArg(args),
                sourceMessageId: args.containsKey('source_message_id')
                    ? _stringArg(args, 'source_message_id')
                    : null,
              );
              return {'fact_id': result['id']};
            case correct:
              seq = await facts.correct(
                beaconId: request,
                factCardId: id,
                actorUserId: owner,
                newText: _stringArg(args, 'text'),
                baseRevisionSeq: _revision(args, 'base_revision_seq'),
                attachmentsJson: _attachments(args),
              );
            case visibility:
              await facts.setVisibility(
                beaconId: request,
                factCardId: id,
                actorUserId: owner,
                visibility: _visibilityArg(args),
                expectedRevisionSeq: args.containsKey('revisionSeq')
                    ? _revision(args, 'revisionSeq')
                    : null,
              );
              seq = null;
            case remove:
              if (!await facts.remove(
                beaconId: request,
                factCardId: id,
                actorUserId: owner,
                afterCommit:
                    args['afterCommit']
                        as void Function(Future<void> Function())?,
              )) {
                throw requestShareUnavailable;
              }
              seq = null;
            case restore:
              seq = await facts.restore(
                beaconId: request,
                factCardId: id,
                actorUserId: owner,
                baseRevisionSeq: _revision(args, 'base_revision_seq'),
                fromSeq: _revision(args, 'from_seq'),
              );
            case attach:
              final file = args['file'];
              if (file is! McpInlineFile) {
                throw const FormatException('Expected an inline file');
              }
              seq = await facts.appendImage(
                beaconId: request,
                factCardId: id,
                actorUserId: owner,
                baseRevisionSeq: _revision(args, 'base_revision_seq'),
                bytes: file.bytes,
                name: file.name,
                mime: file.mime,
              );
          }
          return {'fact_id': id, 'revisionSeq': ?seq};
        } on ExceptionBase catch (error) {
          throw McpPrivateWriteRefusal(switch (error) {
            BeaconFactCardAlreadyPinnedException(:final existingFactCardId) => {
              'code': 'already_pinned',
              'fact_id': existingFactCardId,
            },
            BeaconFactCardEditConflictException(:final currentSeq) => {
              'code': 'conflict',
              'revisionSeq': currentSeq,
            },
            FactCopyAttachmentUnavailableException() => {
              'code': 'attachment_unavailable',
            },
            SavedFactLimitException() => {'code': 'saved_fact_limit_reached'},
            BeaconFactCardRemovedException() => {'code': 'fact_removed'},
            BeaconFactCardRateLimitedException() ||
            RateLimitedException() => {'code': 'rate_limited'},
            IdWrongException() when this == restore => {
              'code': 'revision_not_found',
            },
            AttachmentLimitReachedException() => {
              'code': 'attachment_limit_reached',
            },
            BeaconCreateException() ||
            BeaconNotRequestException() => {'code': 'fact_not_editable'},
            _ => requestShareUnavailable.output,
          });
        }
      },
    );
  }
}

final factWrites = {for (final write in FactWrite.values) write.name: write};

String _stringArg(Map<String, Object?> args, String key) => switch (args[key]) {
  final String value when value.trim().isNotEmpty => value,
  _ => throw FormatException('Expected $key'),
};

int _revision(Map<String, Object?> args, String key) => switch (args[key]) {
  final int seq when seq > 0 && seq <= 0x7fffffff => seq,
  _ => throw FormatException('Expected $key'),
};

int _visibilityArg(Map<String, Object?> args) => switch (args['visibility']) {
  final int value when value == 0 || value == 1 => value,
  _ => throw const FormatException('Expected visibility 0 or 1'),
};

String? _attachments(Map<String, Object?> args) {
  if (!args.containsKey('attachment_ids')) return null;
  final ids = args['attachment_ids'];
  if (ids is! List<Object?> ||
      ids.length > kMaxRoomMessageAttachments ||
      ids.any((id) => id is! String || id.isEmpty)) {
    throw const FormatException('Expected attachment_ids');
  }
  // Only ids cross this boundary. The app edit path resolves each against
  // the Fact's own revision history and rebuilds the ordered snapshot.
  return jsonEncode([
    for (final id in ids) {'id': id},
  ]);
}
