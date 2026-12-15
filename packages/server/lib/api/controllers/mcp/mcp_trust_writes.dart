import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/use_case/user_block_case.dart';
import 'package:tentura_server/domain/use_case/user_trust_edge_case.dart';

import 'mcp_registry.dart';
import 'mcp_tool_call.dart';

enum _TrustAction {
  connect('Connect to a person'),
  disconnect('Disconnect from a person', destructive: true),
  block('Block a person', destructive: true),
  unblock('Unblock a person');

  const _TrustAction(this.title, {this.destructive = false});

  final String title;
  final bool destructive;

  String get toolName => 'tentura_$name';
}

const _string = {'type': 'string'};
const _properties = {
  'person_id': _string,
  'operation_id': _string,
  'confirm': {'type': 'boolean'},
};
final _userId = RegExp(r'^U[0-9a-f]{12}$');
const _unavailable = McpPrivateWriteRefusal({'code': 'person_unavailable'});

final _trustToolNames = _TrustAction.values
    .map((action) => action.toolName)
    .toSet();

bool isMcpTrustWrite(String name) => _trustToolNames.contains(name);

/// Refuse malformed targets before creating a claim or asking for confirmation.
void validateMcpTrustArguments(Map<String, Object?> arguments) {
  final person = arguments['person_id'];
  final operation = arguments['operation_id'];
  if (person is! String ||
      !_userId.hasMatch(person) ||
      operation is! String ||
      operation.isEmpty ||
      (arguments.containsKey('confirm') && arguments['confirm'] is! bool) ||
      !arguments.keys.every(_properties.containsKey)) {
    throw const FormatException(
      'Expected one person_id and operation controls',
    );
  }
}

Map<String, McpPrincipalTool> mcpTrustWrites(
  UserTrustEdgeCase trust,
  UserBlockCase blocks,
  Future<bool> Function(String viewer, String person) isVisible,
) => {
  for (final action in _TrustAction.values)
    action.toolName: (
      title: action.title,
      requiredScopes: const ['trust.write'],
      readOnlyHint: false,
      openWorldHint: !action.destructive,
      destructiveHint: action.destructive,
      inputSchema: const {
        'type': 'object',
        'properties': _properties,
        'required': ['person_id', 'operation_id'],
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
            case _TrustAction.connect:
            case _TrustAction.disconnect:
              final connecting = action == _TrustAction.connect;
              if (connecting && !await isVisible(owner, person)) {
                throw _unavailable;
              }
              await trust.setUserVote(
                subjectUserId: owner,
                objectUserId: person,
                amount: connecting ? 1 : 0,
              );
            case _TrustAction.block:
              await blocks.block(
                blockerId: owner,
                blockedId: person,
                cascadeMode: 0,
              );
            case _TrustAction.unblock:
              await blocks.unblock(blockerId: owner, blockedId: person);
          }
        } on IdNotFoundException {
          throw _unavailable;
        }
        return {'person_id': person};
      },
    ),
};
