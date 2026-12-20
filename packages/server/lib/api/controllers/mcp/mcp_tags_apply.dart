import 'package:tentura_server/consts/people_tag_consts.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/use_case/agent_tags_apply.dart';

import 'mcp_registry.dart';
import 'mcp_tool_call.dart';

const mcpTagsApplyName = 'tentura_tags_apply';
const _string = {'type': 'string'};
final _tagId = RegExp(r'^PT[0-9a-f]{12}$');
final _personId = RegExp(r'^(PH|U)[0-9a-f]{12}$');

McpPrincipalTool mcpTagsApply(
  AgentTagsApply tags,
  AgentOperationPort operations,
) => (
  title: 'Create or edit my tags and change their memberships',
  requiredScopes: const ['people.write'],
  readOnlyHint: false,
  openWorldHint: false,
  destructiveHint: false,
  inputSchema: const {
    'type': 'object',
    'properties': {
      'operation_id': _string,
      'tags': {
        'type': 'array',
        'minItems': 1,
        'items': {
          'type': 'object',
          'properties': {
            'id': {'type': 'string', 'description': 'Omit to create a tag.'},
            'name': {
              'type': 'string',
              'minLength': 1,
              'maxLength': kPersonTagMaxNameLength,
            },
            'glyph': {
              'type': 'string',
              'minLength': 1,
              'maxLength': kPersonTagMaxGlyphUnits,
            },
            'color': {
              'type': 'integer',
              'minimum': 0,
              'maximum': kPersonTagColors - 1,
            },
            'ops': {
              'type': 'array',
              'items': {
                'type': 'object',
                'properties': {
                  'personId': _string,
                  'op': {
                    'enum': ['add', 'remove'],
                  },
                  'source': {
                    'type': 'integer',
                    'minimum': 0,
                    'maximum': kPersonTagMaxSource,
                  },
                },
                'required': ['personId', 'op'],
                'additionalProperties': false,
              },
            },
          },
          'anyOf': [
            {
              'required': ['id'],
            },
            {
              'required': ['name'],
            },
          ],
          'additionalProperties': false,
        },
      },
    },
    'required': ['operation_id', 'tags'],
    'additionalProperties': false,
  },
  outputSchema: const {
    'type': 'object',
    'properties': {
      'tag_ids': {'type': 'array', 'items': _string},
    },
    'required': ['tag_ids'],
  },
  invoke: (agent, arguments) async {
    final owner = agent.user.id;
    final operation = arguments['operation_id'];
    final rows = arguments['tags'];
    if (operation is! String ||
        rows is! List<Object?> ||
        rows.isEmpty ||
        arguments.length != 2) {
      throw const FormatException('Expected operation_id and tags');
    }
    final edits = [for (final row in rows) _edit(row, owner)];
    final ids = <String>{};
    for (final edit in edits) {
      if (edit is AgentTagUpdate && !ids.add(edit.id)) {
        throw const FormatException('A tag ID may appear only once');
      }
    }
    final key = AgentOperationKey(
      grantId: agent.principal.grantId,
      tool: mcpTagsApplyName,
      operationId: operation,
    );
    try {
      tags.validate(edits);
      final result = await runMcpPrivateWrite(
        operations,
        key,
        arguments,
        (claim) async {
          try {
            return await tags.commit(owner, edits, operations, key, claim);
          } on PeopleTagsPersonUnavailableException {
            // Another owner's, a merged and a missing person are refused
            // alike, and leave no operation behind.
            await operations.withdraw(key, claim.fence);
            throw const McpPrivateWriteRefusal({'code': 'person_unavailable'});
          } on PeopleTagsException {
            await operations.releaseForRetry(key, claim.fence);
            rethrow;
          }
        },
        completesInTransaction: true,
      );
      return result.fields;
    } on AgentOperationStaleFence catch (error) {
      throw McpPrivateWriteRefusal({'code': error.code});
    } on PeopleTagsException catch (error) {
      throw McpPrivateWriteRefusal({
        'code': error.peopleTagsCode.name,
        if (error.peopleTagsCode == PeopleTagsExceptionCode.tagLimitReached)
          'message': 'You can have at most $kPersonTagMaxTags tags.',
      });
    }
  },
);

AgentTagEdit _edit(Object? value, String owner) {
  if (value is! Map<String, Object?> ||
      value.keys.any(
        (key) => !const {'id', 'name', 'glyph', 'color', 'ops'}.contains(key),
      )) {
    throw const FormatException('Expected a tag edit');
  }
  final id = _optional<String>(value['id']);
  final name = _optional<String>(value['name']);
  final glyph = _optional<String>(value['glyph']);
  final color = _optional<int>(value['color']);
  final ops = _optional<List<Object?>>(value['ops']) ?? const [];
  final members = [for (final op in ops) _member(op, owner)];
  if (id != null && _tagId.hasMatch(id)) {
    return AgentTagUpdate(id, name, glyph, color, members);
  }
  if (id == null && name != null) {
    return AgentTagCreate(name, glyph, color, members);
  }
  throw const FormatException('Expected a tag ID or name');
}

AgentTagMember _member(Object? value, String owner) {
  if (value case {'personId': final String id, 'op': final String op}
      when value is Map<String, Object?> &&
          value.keys.every(const {'personId', 'op', 'source'}.contains) &&
          _personId.hasMatch(id) &&
          id != owner &&
          (op == 'add' || op == 'remove')) {
    final source = value['source'] ?? kPersonTagSourceManual;
    if (source is int && source >= 0 && source <= kPersonTagMaxSource) {
      return (personId: id, add: op == 'add', source: source);
    }
  }
  throw const FormatException('Invalid tag membership operation');
}

T? _optional<T extends Object>(Object? value) {
  if (value == null) return null;
  if (value is T) return value;
  throw const FormatException('Invalid tag fields');
}
