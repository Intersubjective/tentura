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
    final message = switch (args['message_id']) {
      final String id when id.isNotEmpty => id,
      null when !delete && !args.containsKey('message_id') => null,
      _ => throw const FormatException('Expected message_id'),
    };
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
        if (scope == null ||
            body is! String ||
            key is! AgentOperationKey ||
            args.length != (message == null ? 4 : 5)) {
          throw const FormatException('Invalid discussion post');
        }
        if (message == null) {
          final id = await room.createAgentMessage(
            beaconId: request,
            userId: userId,
            scope: scope,
            body: body,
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
