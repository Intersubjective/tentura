import 'package:tentura_root/domain/contact_import_limits.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/use_case/agent_people_import.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';

import '../phantom_import_input.dart';
import 'mcp_client_key.dart';
import 'mcp_registry.dart';
import 'mcp_tool_call.dart';

const mcpPeopleAddName = 'tentura_people_add';
const _string = {'type': 'string'};
const _strings = {'type': 'array', 'items': _string};
const _fields = {
  'name': _string,
  'client_key': clientKeySchema,
  'emails': _strings,
  'emoji': _string,
  'note': _string,
  'tagIds': _strings,
  'capabilities': _strings,
};
const _count = {'type': 'integer', 'minimum': 0};

/// The app import's hint (M5): it never identifies the account.
const mcpAlreadyOnTentura =
    'Already on Tentura — send them an invite yourself.';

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
      'dry_run': {'type': 'boolean'},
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
    'properties': {
      'created': {
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': {
            'rowIndex': _count,
            'id': _string,
            'hint': {'const': mcpAlreadyOnTentura},
          },
          'required': ['rowIndex'],
        },
      },
      'existing': {
        'type': 'array',
        'items': {
          'type': 'object',
          // A preview omits the id of a person this same import would
          // create (a repeated new row), as it does in created.
          'properties': {
            'rowIndex': _count,
            'id': _string,
          },
          'required': ['rowIndex'],
        },
      },
      'conflicts': {
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': {
            'rowIndex': _count,
            'id': _string,
            'reason': {
              'enum': ['changed_email', 'shared_address'],
            },
          },
          'required': ['rowIndex', 'reason'],
        },
      },
      'refused': {
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': {
            'rowIndex': _count,
            'reason': {
              'enum': ['cap_reached'],
            },
          },
          'required': ['rowIndex', 'reason'],
        },
      },
      'limits': {
        'type': 'object',
        'properties': {
          'active_phantom_cap': _count,
          'active_phantom_remaining': _count,
          'contact_check_daily': _count,
        },
        'required': [
          'active_phantom_cap',
          'active_phantom_remaining',
          'contact_check_daily',
        ],
      },
    },
    'required': ['created', 'existing', 'conflicts', 'refused', 'limits'],
  },
  invoke: (agent, arguments) async {
    final id = arguments['operation_id'];
    final rows = arguments['rows'];
    final preview = arguments['dry_run'];
    if (arguments.length != (arguments.containsKey('dry_run') ? 3 : 2) ||
        (arguments.containsKey('dry_run') && preview is! bool) ||
        id is! String ||
        rows is! List<Object?> ||
        rows.isEmpty ||
        rows.length > kContactImportMaxRows) {
      throw const FormatException('Invalid people import');
    }
    final keys = <int, String>{};
    for (final (index, row) in rows.indexed) {
      if (row is! Map<String, Object?> ||
          row.keys.any((name) => !_fields.containsKey(name))) {
        throw const FormatException('Invalid import row');
      }
      if (row.containsKey('client_key')) {
        keys[index] = readClientKey(row['client_key']);
      }
    }
    final key = AgentOperationKey(
      grantId: agent.principal.grantId,
      tool: mcpPeopleAddName,
      operationId: id,
    );
    try {
      final contacts = readPhantomImportRows(rows);
      Future<AgentPeopleImport> resolve(AgentOperationAcquired? claim) =>
          people.resolvePeople(
            ownerId: agent.user.id,
            contacts: contacts,
            clientKeys: keys,
            operations: operations,
            key: key,
            claim: claim,
          );
      if (preview == true) return _output(await resolve(null), preview: true);
      AgentPeopleImport? written;
      final receipt = await runMcpPrivateWrite(operations, key, arguments, (
        claim,
      ) async {
        try {
          final imported = await resolve(claim);
          written = imported;
          return imported.receipt;
        } on ExceptionBase {
          await operations.releaseForRetry(key, claim.fence);
          rethrow;
        }
      }, completesInTransaction: true);
      return _output(
        written ??
            await people.replayPeople(
              agent.user.id,
              receipt,
              await operations.effects(key),
            ),
      );
    } on AgentOperationStaleFence catch (error) {
      throw McpPrivateWriteRefusal({'code': error.code});
    } on ExceptionBase catch (error) {
      throw McpPrivateWriteRefusal({'code': '${error.code.codeNumber}'});
    }
  },
);

Map<String, Object?> _output(AgentPeopleImport result, {bool preview = false}) {
  final created = <Map<String, Object>>[];
  final existing = <Map<String, Object>>[];
  final conflicts = <Map<String, Object>>[];
  final refused = <Map<String, Object>>[];
  final provisional = <String>{};
  for (final (index, row) in result.rows.indexed) {
    switch (row) {
      case NewPerson(:final id, :final onTentura):
        if (preview) provisional.add(id);
        created.add({
          'rowIndex': index,
          if (!preview) 'id': id,
          if (onTentura) 'hint': mcpAlreadyOnTentura,
        });
      case ExistingPerson(:final id):
        existing.add({
          'rowIndex': index,
          if (!provisional.contains(id)) 'id': id,
        });
      case ChangedEmail(:final id):
        conflicts.add({
          'rowIndex': index,
          if (!provisional.contains(id)) 'id': id,
          'reason': 'changed_email',
        });
      case SharedAddress():
        conflicts.add({'rowIndex': index, 'reason': 'shared_address'});
      case CapReached():
        refused.add({'rowIndex': index, 'reason': 'cap_reached'});
    }
  }
  return {
    'created': created,
    'existing': existing,
    'conflicts': conflicts,
    'refused': refused,
    'limits': {
      'active_phantom_cap': result.limits.cap,
      'active_phantom_remaining': result.limits.remaining,
      'contact_check_daily': result.limits.daily,
    },
  };
}
