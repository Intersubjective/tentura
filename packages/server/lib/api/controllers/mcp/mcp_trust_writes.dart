import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/use_case/user_block_case.dart';
import 'package:tentura_server/domain/use_case/user_trust_edge_case.dart';

import 'mcp_registry.dart';
import 'mcp_tool_call.dart';

const _string = {'type': 'string'};
const _person = {'person_id': _string, 'operation_id': _string};
const _confirmed = {
  ..._person,
  'confirm': {'type': 'boolean'},
};

enum TrustWrite {
  connect('tentura_connect', 'Connect to a person', _confirmed),
  disconnect(
    'tentura_disconnect',
    'Disconnect from a person',
    {
      ..._confirmed,
      'confirm_trust_loss': {'type': 'boolean'},
    },
    destructive: true,
  ),
  block('tentura_block', 'Block a person', {
    ..._confirmed,
    'confirm_trust_loss': {'type': 'boolean'},
    'cascade': {
      'type': 'boolean',
      'description':
          'Also block people who joined through this person. Preview it with '
          'tentura_block_preview first.',
    },
  }, destructive: true),
  unblock('tentura_unblock', 'Unblock a person', _confirmed),

  /// Changes only which of the caller's own blocks outlives another.
  promote(
    'tentura_block_promote',
    'Keep someone blocked who is blocked only through another person',
    _person,
    private: true,
  );

  const TrustWrite(
    this.tool,
    this.title,
    this.properties, {
    this.destructive = false,
    this.private = false,
  });

  final String tool;
  final String title;
  final Map<String, Object?> properties;
  final bool destructive;
  final bool private;

  /// Refuse malformed targets before creating a claim or asking for
  /// confirmation.
  void validate(Map<String, Object?> arguments) {
    final person = arguments['person_id'];
    final operation = arguments['operation_id'];
    if (person is! String ||
        !_userId.hasMatch(person) ||
        operation is! String ||
        operation.isEmpty ||
        const ['confirm', 'cascade', 'confirm_trust_loss'].any(
          (key) => arguments.containsKey(key) && arguments[key] is! bool,
        ) ||
        !arguments.keys.every(properties.containsKey)) {
      throw const FormatException(
        'Expected one person_id and operation controls',
      );
    }
  }
}

final _userId = RegExp(r'^U[0-9a-f]{12}$');
const _unavailable = McpPrivateWriteRefusal({'code': 'person_unavailable'});

final trustWrites = {for (final write in TrustWrite.values) write.tool: write};

Map<String, McpPrincipalTool> mcpTrustWrites(
  UserTrustEdgeCase trust,
  UserBlockCase blocks,
  Future<bool> Function(String viewer, String person) isVisible,
) => {
  for (final action in TrustWrite.values)
    action.tool: (
      title: action.title,
      requiredScopes: const ['trust.write'],
      readOnlyHint: false,
      openWorldHint: !action.destructive && !action.private,
      destructiveHint: action.destructive,
      inputSchema: {
        'type': 'object',
        'properties': action.properties,
        'required': const ['person_id', 'operation_id'],
        'additionalProperties': false,
      },
      outputSchema: const {
        'type': 'object',
        'properties': {'person_id': _string},
        'required': ['person_id'],
      },
      invoke: (agent, arguments) async {
        final person = arguments['person_id'];
        if (person is! String) {
          throw const FormatException('Expected person_id');
        }
        final owner = agent.principal.userId;
        if (owner == person) throw _unavailable;
        try {
          switch (action) {
            case TrustWrite.connect:
            case TrustWrite.disconnect:
              final connecting = action == TrustWrite.connect;
              if (connecting && !await isVisible(owner, person)) {
                throw _unavailable;
              }
              await trust.setUserVote(
                subjectUserId: owner,
                objectUserId: person,
                amount: connecting ? 1 : 0,
                confirmTrustLoss: arguments['confirm_trust_loss'] == true,
              );
            case TrustWrite.block:
              await blocks.block(
                blockerId: owner,
                blockedId: person,
                cascadeMode: arguments['cascade'] == true ? 1 : 0,
                confirmTrustLoss: arguments['confirm_trust_loss'] == true,
              );
            case TrustWrite.unblock:
              await blocks.unblock(blockerId: owner, blockedId: person);
            case TrustWrite.promote:
              final promoted = await blocks.promoteToDirect(
                blockerId: owner,
                blockedId: person,
              );
              if (!promoted) throw _unavailable;
          }
        } on IdNotFoundException {
          throw _unavailable;
        }
        return {'person_id': person};
      },
    ),
};
