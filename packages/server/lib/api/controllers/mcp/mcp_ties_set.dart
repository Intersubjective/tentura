import 'package:tentura_root/domain/entity/phantom_tie.dart';

import 'package:tentura_server/domain/entity/person_subject.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/use_case/phantom_tie_case.dart';

import 'mcp_registry.dart';
import 'mcp_tool_call.dart';

const mcpTiesSetName = 'tentura_ties_set';
const _string = {'type': 'string'};
const _visibility =
    'Ties on shared phantoms are visible to people who can see that phantom.';
final _personId = RegExp(r'^(PH|U)[0-9a-f]{12}$');
final _tieId = RegExp(r'^PTI[0-9a-f]{12}$');

McpPrincipalTool mcpTiesSet(
  PhantomTieCase ties,
  AgentOperationPort operations,
) => (
  title: 'Create or remove a suggested tie in my Field',
  requiredScopes: const ['people.write'],
  readOnlyHint: false,
  openWorldHint: false,
  destructiveHint: false,
  inputSchema: {
    'type': 'object',
    'properties': {
      'operation_id': _string,
      'from_id': _string,
      'to_id': _string,
      'kind': {
        'type': 'string',
        'enum': [for (final kind in PhantomTieKind.values) kind.value],
      },
      'tie_id': _string,
    },
    'required': const ['operation_id'],
    'oneOf': const [
      {
        'required': ['from_id', 'to_id', 'kind'],
      },
      {
        'required': ['tie_id'],
        'maxProperties': 2,
      },
    ],
    'additionalProperties': false,
  },
  outputSchema: const {
    'type': 'object',
    'properties': {'tie_id': _string, 'notice': _string},
    'required': ['tie_id'],
  },
  invoke: (agent, arguments) async {
    final operation = arguments['operation_id'];
    if (operation is! String) {
      throw const FormatException('Expected operation_id');
    }
    final Future<String> Function(Future<void> Function(String)) write;
    final bool creates;
    final author = agent.user.id;
    if (arguments case {
      'tie_id': final String id,
    } when arguments.length == 2 && _tieId.hasMatch(id)) {
      creates = false;
      write = (complete) async {
        await ties.delete(author, id, onWritten: complete);
        return id;
      };
    } else if (arguments case {
      'from_id': final String fromId,
      'to_id': final String toId,
      'kind': final String value,
    } when arguments.length == 4) {
      final from = _subject(fromId);
      final to = _subject(toId);
      final kind = PhantomTieKind.fromValue(value);
      if (kind == null) throw const FormatException('Unknown tie kind');
      creates = true;
      write = (complete) => ties.create(
        author: author,
        from: from,
        to: to,
        kind: kind,
        onWritten: complete,
      );
    } else {
      throw const FormatException('Expected tie endpoints and kind, or tie_id');
    }
    final key = AgentOperationKey(
      grantId: agent.principal.grantId,
      tool: mcpTiesSetName,
      operationId: operation,
    );
    try {
      final result = await runMcpPrivateWrite(
        operations,
        key,
        arguments,
        (claim) async {
          final id = await write(
            (id) => operations.complete(
              key,
              claim.fence,
              AgentOperationResult({'tie_id': id}),
            ),
          );
          return AgentOperationResult({'tie_id': id});
        },
        completesInTransaction: true,
      );
      return {...result.fields, if (creates) 'notice': _visibility};
    } on IdWrongException {
      throw const McpPrivateWriteRefusal({
        'code': 'invalid_tie_endpoints',
        'message':
            'A tie needs at least one phantom and must start with you or your own phantom.',
      });
    } on IdNotFoundException {
      throw const McpPrivateWriteRefusal({'code': 'tie_unavailable'});
    } on IdDuplicateException {
      throw const McpPrivateWriteRefusal({'code': 'tie_exists'});
    }
  },
);

PersonSubject _subject(String id) {
  if (!_personId.hasMatch(id)) throw const FormatException('Invalid person ID');
  return id.startsWith('PH')
      ? PersonSubject.phantom(id)
      : PersonSubject.user(id);
}
