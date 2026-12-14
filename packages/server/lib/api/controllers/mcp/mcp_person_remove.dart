import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';

import 'mcp_registry.dart';
import 'mcp_tool_call.dart';

const mcpPersonRemoveName = 'tentura_person_remove';
const _string = {'type': 'string'};
final _phantomId = RegExp(r'^PH[0-9a-f]{12}$');

McpPrincipalTool mcpPersonRemove(PhantomCase people) => (
  title: 'Permanently remove a phantom from my Field',
  requiredScopes: const ['people.write'],
  readOnlyHint: false,
  openWorldHint: false,
  destructiveHint: true,
  inputSchema: const {
    'type': 'object',
    'properties': {
      'operation_id': _string,
      'person_id': _string,
      'confirm': {'type': 'boolean'},
    },
    'required': ['operation_id', 'person_id'],
    'additionalProperties': false,
  },
  outputSchema: const {
    'type': 'object',
    'properties': {
      'person_id': _string,
      'notice': {'type': 'string', 'const': 'This removal cannot be undone.'},
    },
    'required': ['person_id', 'notice'],
  },
  invoke: (agent, arguments) async {
    final id = arguments['person_id'];
    if (arguments.length != 1 || id is! String || !_phantomId.hasMatch(id)) {
      throw const FormatException('Expected a phantom person_id');
    }
    try {
      await people.delete(ownerId: agent.user.id, id: id);
      return {'person_id': id};
    } on IdNotFoundException {
      throw const McpPrivateWriteRefusal({'code': 'phantom_unavailable'});
    } on PhantomJoiningException {
      throw const McpPrivateWriteRefusal({'code': 'phantom_joining'});
    }
  },
);
