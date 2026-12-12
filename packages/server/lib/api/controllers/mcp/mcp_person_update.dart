import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/use_case/agent_person_update.dart';

import '../phantom_import_input.dart';
import 'mcp_registry.dart';
import 'mcp_tool_call.dart';

const mcpPersonUpdateName = 'tentura_person_update';
const _string = {'type': 'string'};
const _strings = {'type': 'array', 'items': _string};
const _shared = {
  'operation_id': _string,
  'person_id': _string,
  'note': _string,
};
const _phantom = {
  'name': _string,
  'emoji': _string,
  'emails': _strings,
  'capabilities': _strings,
};
const _contact = {'contact_name': _string};
final _personId = RegExp(r'^(PH|U)[0-9a-f]{12}$');

McpPrincipalTool mcpPersonUpdate(
  AgentPersonUpdate updates,
  AgentOperationPort operations,
) => (
  title: 'Update a person in my Field',
  requiredScopes: const ['people.write'],
  readOnlyHint: false,
  openWorldHint: false,
  destructiveHint: false,
  inputSchema: const {
    'type': 'object',
    'properties': {..._shared, ..._phantom, ..._contact},
    'required': ['operation_id', 'person_id'],
    'additionalProperties': false,
  },
  outputSchema: const {
    'type': 'object',
    'properties': {'person_id': _string},
    'required': ['person_id'],
  },
  invoke: (agent, arguments) async {
    final operation = arguments['operation_id'];
    final id = arguments['person_id'];
    if (operation is! String || id is! String || !_personId.hasMatch(id)) {
      throw const FormatException('Expected operation_id and person_id');
    }
    final key = AgentOperationKey(
      grantId: agent.principal.grantId,
      tool: mcpPersonUpdateName,
      operationId: operation,
    );
    try {
      final edit = _readEdit(id, arguments);
      final result = await runMcpPrivateWrite(
        operations,
        key,
        arguments,
        (claim) => updates.commit(agent.user.id, edit, operations, key, claim),
      );
      return result.fields;
    } on ExceptionBase catch (error) {
      throw McpPrivateWriteRefusal({'code': '${error.code.codeNumber}'});
    }
  },
);

PersonEdit _readEdit(String id, Map<String, Object?> fields) {
  final phantom = id.startsWith('PH');
  final allowed = phantom ? _phantom : _contact;
  if (fields.length <= 2 ||
      fields.entries.any(
        (entry) =>
            entry.value == null ||
            (!_shared.containsKey(entry.key) &&
                !allowed.containsKey(entry.key)),
      )) {
    throw const IdWrongException(description: 'Invalid person edit');
  }
  final note = readContactText(fields['note']);
  if (!phantom) {
    return ContactEdit(
      id,
      contactName: readContactText(fields['contact_name']),
      note: note,
    );
  }
  return PhantomEdit(
    id,
    name: readContactText(fields['name']),
    emoji: readContactText(fields['emoji']),
    emails: fields.containsKey('emails')
        ? readContactValues(fields['emails'])
        : null,
    capabilities: fields.containsKey('capabilities')
        ? readContactValues(fields['capabilities'])
        : null,
    note: note,
  );
}
