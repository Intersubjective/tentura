import 'package:tentura_root/domain/mention_span_validation.dart';

import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/entity/beacon_room_record.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/domain/util/agent_operation_digest.dart';

import 'mcp_registry.dart';
import 'mcp_tool_call.dart';

const mcpDiscussionPostName = 'tentura_discussion_post';
const _string = {'type': 'string'};
final _scopes = RoomHistoryScope.values.asNameMap();

Map<String, McpPrincipalTool> mcpDiscussionWrites(BeaconRoomCase room) => {
  mcpDiscussionPostName: _write(room, delete: false),
  'tentura_discussion_delete': _write(room, delete: true),
};

McpPrincipalTool _write(BeaconRoomCase room, {required bool delete}) => (
  title: delete
      ? 'Delete my discussion message'
      : 'Post to a discussion or Questions, or edit my message by message_id',
  requiredScopes: const ['discussions.write'],
  readOnlyHint: false,
  openWorldHint: !delete,
  destructiveHint: delete,
  inputSchema: {
    'type': 'object',
    'properties': {
      'request_id': _string,
      'message_id': _string,
      if (!delete) ...{
        'scope': {'enum': _scopes.keys.toList()},
        'body': const {
          'type': 'string',
          'maxLength': kMaxRoomMessageBodyLength,
        },
        'reply_to_message_id': _string,
        'quoted_fact_id': _string,
        'quoted_fact_revision_seq': const {'type': 'integer', 'minimum': 1},
        'mentions': const {
          'type': 'array',
          'maxItems': kMaxExplicitMentionsPerRoomMessage,
          'items': {
            'type': 'object',
            'properties': {
              'user_id': _string,
              'offset': {'type': 'integer', 'minimum': 0},
              'length': {'type': 'integer', 'minimum': 1},
            },
            'required': ['user_id', 'offset', 'length'],
            'additionalProperties': false,
          },
        },
      },
      'operation_id': _string,
      'confirm': const {'type': 'boolean'},
    },
    'required': [
      'request_id',
      if (delete) 'message_id' else ...['scope', 'body'],
    ],
    'additionalProperties': false,
  },
  outputSchema: const {
    'type': 'object',
    'properties': {'message_id': _string},
    'required': ['message_id'],
  },
  invoke: (agent, args) async {
    final userId = agent.principal.userId;
    final request = args['request_id'];
    if (request is! String || request.isEmpty) {
      throw const FormatException('Expected request_id');
    }
    final message = _optionalId(args, 'message_id');
    try {
      if (delete) {
        if (message == null || args.length != 2) {
          throw const FormatException('Expected request_id and message_id');
        }
        await room.deleteMessage(
          beaconId: request,
          userId: userId,
          messageId: message,
        );
      } else {
        final scope = _scopes[args['scope']];
        final body = args['body'];
        final key = args['operation'];
        // A reply target belongs to a new message only.
        final replyTo = _optionalId(
          args,
          'reply_to_message_id',
          allowed: message == null,
        );
        final quote = switch ((
          args['quoted_fact_id'],
          args['quoted_fact_revision_seq'],
        )) {
          (null, null)
              when !args.containsKey('quoted_fact_id') &&
                  !args.containsKey('quoted_fact_revision_seq') =>
            null,
          (final String id, final int seq)
              when id.isNotEmpty &&
                  seq > 0 &&
                  seq <= 0x7fffffff &&
                  message == null &&
                  scope == RoomHistoryScope.discussion =>
            (id: id, seq: seq),
          _ => throw const FormatException('Invalid Fact quote'),
        };
        final mentions = _mentions(args['mentions']);
        if (scope == null ||
            body is! String ||
            key is! AgentOperationKey ||
            args.keys.any((name) => !_postArguments.contains(name))) {
          throw const FormatException('Invalid discussion post');
        }
        if (message == null) {
          final id = await room.createAgentMessage(
            beaconId: request,
            userId: userId,
            scope: scope,
            body: body,
            replyToMessageId: replyTo,
            quotedFact: quote,
            mentions: mentions ?? const [],
            grantId: key.grantId,
            clientMessageId: deriveAgentOperationKey(
              key.grantId,
              key.tool,
              key.operationId,
              0,
              64,
            ),
          );
          return {'message_id': id};
        }
        await room.editAgentMessage(
          beaconId: request,
          userId: userId,
          messageId: message,
          newBody: body,
          scope: scope,
          mentions: mentions,
          grantId: key.grantId,
        );
      }
      return {'message_id': message};
    } on RateLimitedException catch (error) {
      throw McpPrivateWriteRefusal({
        'code': 'rate_limited',
        'retry_after_seconds': error.retryAfterSeconds ?? 1,
      });
    } on ExceptionBase {
      throw const McpPrivateWriteRefusal({'code': 'discussion_unavailable'});
    }
  },
);

const _postArguments = {
  'request_id',
  'scope',
  'body',
  'operation',
  'message_id',
  'reply_to_message_id',
  'quoted_fact_id',
  'quoted_fact_revision_seq',
  'mentions',
};

/// An optional message id argument: null when absent; when present it must
/// be a non-empty id, and [allowed] in this call.
String? _optionalId(
  Map<String, Object?> args,
  String name, {
  bool allowed = true,
}) => switch (args[name]) {
  null when !args.containsKey(name) => null,
  final String id when allowed && id.isNotEmpty => id,
  _ => throw FormatException('Unexpected $name'),
};

/// Explicit mentions as the app sends them; null when none were given, so an
/// edit keeps the mentions already stored.
List<ExplicitMentionProposal>? _mentions(Object? raw) => switch (raw) {
  null => null,
  final List<Object?> items
      when items.length <= kMaxExplicitMentionsPerRoomMessage =>
    [
      for (final item in items)
        switch (item) {
          {
            'user_id': final String userId,
            'offset': final int offset,
            'length': final int length,
          }
              when item.length == 3 &&
                  userId.isNotEmpty &&
                  offset >= 0 &&
                  length > 0 =>
            (userId: userId, offset: offset, length: length),
          _ => throw const FormatException('Invalid mention'),
        },
    ],
  _ => throw const FormatException('Invalid mentions'),
};
