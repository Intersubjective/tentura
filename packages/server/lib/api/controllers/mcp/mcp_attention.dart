import 'package:tentura_server/domain/attention/activity_target.dart';
import 'package:tentura_server/domain/port/agent_attention_port.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/use_case/agent_attention_case.dart';

import 'mcp_registry.dart';
import 'mcp_tool_call.dart';

const _ack = 'tentura_attention_ack';
const _string = {'type': 'string'};
const _scope = ['tentura.read'];

Map<String, McpPrincipalTool> mcpAttention(
  AgentAttentionCase attention,
  AgentOperationPort operations,
) => {
  'tentura_attention': (
    title: 'Check outstanding tasks and changes since my last acknowledgment',
    requiredScopes: _scope,
    readOnlyHint: true,
    openWorldHint: false,
    destructiveHint: false,
    inputSchema: const {
      'type': 'object',
      'properties': {
        'limit': {'type': 'integer', 'minimum': 1, 'maximum': 100},
        'window_id': _string,
        'cursor': _string,
      },
      'additionalProperties': false,
    },
    outputSchema: const {
      'type': 'object',
      'required': ['window_id', 'upper', 'changes', 'outstanding'],
    },
    invoke: (agent, args) async {
      final limit = args['limit'] ?? 50;
      if (limit is! int ||
          limit < 1 ||
          limit > 100 ||
          args.keys.any(
            (key) => !const {'limit', 'cursor', 'window_id'}.contains(key),
          )) {
        throw const FormatException('Invalid attention page');
      }
      final after = switch ((args['window_id'], args['cursor'])) {
        (null, null) => null,
        (final String windowId, final String cursor) => (
          windowId: windowId,
          cursor: cursor,
        ),
        _ => throw const FormatException('Expected window_id and cursor'),
      };
      final AgentAttentionPage page;
      try {
        page = await attention.page(agent.principal, after, limit);
      } on AgentAttentionInvalidCursor {
        throw const McpPrivateWriteRefusal({'code': 'invalid_window_cursor'});
      }
      return {
        'window_id': page.windowId,
        'upper': page.upper.toIso8601String(),
        'next_cursor': page.nextCursor,
        'changes': page.changes.map(_event).toList(),
        'outstanding': page.outstanding.map(_event).toList(),
      };
    },
  ),
  _ack: (
    title:
        'Acknowledge a fully fetched window and optionally mark receipts seen',
    requiredScopes: _scope,
    readOnlyHint: false,
    openWorldHint: false,
    destructiveHint: false,
    inputSchema: const {
      'type': 'object',
      'properties': {
        'operation_id': _string,
        'window_id': _string,
        'receipt_ids': {'type': 'array', 'items': _string},
      },
      'required': ['operation_id', 'window_id'],
      'additionalProperties': false,
    },
    outputSchema: const {
      'type': 'object',
      'required': ['window_id'],
    },
    invoke: (agent, args) async {
      final operation = args['operation_id'];
      final window = args['window_id'];
      final ids = args['receipt_ids'] ?? const [];
      if (operation is! String ||
          window is! String ||
          ids is! List<Object?> ||
          args.keys.any(
            (key) => !const {
              'operation_id',
              'window_id',
              'receipt_ids',
            }.contains(key),
          )) {
        throw const FormatException('Invalid attention acknowledgment');
      }
      final receipts = <String>[];
      for (final id in ids) {
        if (id is! String || id.isEmpty) {
          throw const McpPrivateWriteRefusal({'code': 'invalid_receipt_id'});
        }
        receipts.add(id);
      }
      final key = AgentOperationKey(
        grantId: agent.principal.grantId,
        tool: _ack,
        operationId: operation,
      );
      try {
        final result = await runMcpPrivateWrite(operations, key, args, (
          claim,
        ) async {
          final result = await attention.acknowledge(
            userId: agent.user.id,
            windowId: window,
            receiptIds: receipts,
            operations: operations,
            key: key,
            claim: claim,
          );
          if (result == null) {
            throw const McpPrivateWriteRefusal({'code': 'window_not_complete'});
          }
          return result;
        }, completesInTransaction: true);
        return result.fields;
      } on AgentOperationStaleFence catch (error) {
        throw McpPrivateWriteRefusal({'code': error.code});
      }
    },
  ),
};

Map<String, Object?> _event(AgentAttentionEvent event) => {
  'id': event.id,
  'kind': event.kind,
  'created_at': event.createdAt.toIso8601String(),
  'surface': event.surface,
  'requestId': ?event.requestId,
  'userId': ?event.userId,
  'targetId': ?event.targetId,
  if (event.excerpt case final String text)
    'excerpt': {'text': text, 'authorId': event.userId, 'author': null},
  'obligation': event.obligation,
  'target': activityTargetJson(event.target),
};

/// `{kind, id, requestId}` of the object an event leads to, or null.
Map<String, Object?>? activityTargetJson(ActivityTarget? target) =>
    switch (target) {
      null => null,
      (:final kind, :final id, :final requestId) => {
        'kind': kind.name,
        'id': id,
        'requestId': requestId,
      },
    };
