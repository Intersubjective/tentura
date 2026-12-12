import 'package:tentura_root/domain/contact_import_limits.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/use_case/agent_people_import.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';

import '../phantom_import_input.dart';
import 'mcp_registry.dart';
import 'mcp_tool_call.dart';

const mcpPeopleAddName = 'tentura_people_add';
const _string = {'type': 'string'};
const _strings = {'type': 'array', 'items': _string};
const _fields = {
  'name': _string,
  'emails': _strings,
  'emoji': _string,
  'note': _string,
  'tagIds': _strings,
  'capabilities': _strings,
};
const _people = {
  'type': 'array',
  'items': {
    'type': 'object',
    'properties': {
      'rowIndex': {'type': 'integer'},
      'id': _string,
    },
    'required': ['rowIndex', 'id'],
  },
};

McpPrincipalTool mcpPeopleAdd(
  PhantomCase people,
  AgentOperationPort operations,
) => (
  title: 'Add people to my Field',
  requiredScopes: const ['people.write'],
  readOnlyHint: false,
  openWorldHint: false,
  destructiveHint: false,
  inputSchema: const {
    'type': 'object',
    'properties': {
      'operation_id': _string,
      'rows': {
        'type': 'array',
        'minItems': 1,
        'maxItems': kContactImportMaxRows,
        'items': {
          'type': 'object',
          'properties': _fields,
          'required': ['name'],
          'additionalProperties': false,
        },
      },
    },
    'required': ['operation_id', 'rows'],
    'additionalProperties': false,
  },
  outputSchema: const {
    'type': 'object',
    'properties': {'created': _people, 'existing': _people},
    'required': ['created', 'existing'],
  },
  invoke: (agent, arguments) async {
    final id = arguments['operation_id'];
    final rows = arguments['rows'];
    if (arguments.length != 2 ||
        id is! String ||
        rows is! List<Object?> ||
        rows.isEmpty ||
        rows.any(
          (row) =>
              row is! Map<String, Object?> ||
              row.keys.any((name) => !_fields.containsKey(name)),
        )) {
      throw const FormatException('Invalid people import');
    }
    final key = AgentOperationKey(
      grantId: agent.principal.grantId,
      tool: mcpPeopleAddName,
      operationId: id,
    );
    try {
      final contacts = readPhantomImportRows(rows);
      final claim = await operations.claim(key, arguments);
      switch (claim) {
        case AgentOperationAcquired():
          await people.importRows(
            ownerId: agent.user.id,
            contacts: contacts,
            keepContacts: true,
            agent: AgentPeopleImport(operations, key, claim),
          );
          await operations.complete(
            key,
            claim.fence,
            AgentOperationResult({'count': contacts.length}),
          );
        case AgentOperationDone():
          break;
        case AgentOperationInProgress(:final retryAfterSeconds):
          throw McpPrivateWriteRefusal({
            'code': 'operation_in_progress',
            'retry_after_seconds': retryAfterSeconds,
          });
        case AgentOperationIdReused():
          throw const McpPrivateWriteRefusal({'code': 'operation_id_reused'});
        case AgentOperationAwaitingConfirmation():
          throw StateError('Private import cannot require confirmation');
      }
      // Effect order preserves the original indexes even after import receipts expire.
      final effects = await operations.effects(key);
      return {
        for (final (name, outcome) in const [
          ('created', AgentEffectOutcome.created),
          ('existing', AgentEffectOutcome.skipped),
        ])
          name: [
            for (final (index, effect) in effects.indexed)
              if (effect.outcome == outcome)
                {'rowIndex': index, 'id': effect.entityId},
          ],
      };
    } on ExceptionBase catch (error) {
      throw McpPrivateWriteRefusal({'code': '${error.code.codeNumber}'});
    }
  },
);
