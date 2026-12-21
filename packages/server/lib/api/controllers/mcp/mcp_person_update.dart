import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:tentura_server/data/service/guarded_fetcher.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/use_case/agent_person_update.dart';
import 'package:tentura_server/utils/private_photo_pipeline.dart';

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
  'photo': {
    'type': 'object',
    'properties': {'base64': _string, 'url': _string},
    'additionalProperties': false,
    'oneOf': [
      {
        'required': ['base64'],
      },
      {
        'required': ['url'],
      },
    ],
  },
};
const _phantom = {
  'name': _string,
  'emoji': _string,
  'emails': _strings,
  'capabilities': _strings,
};
const _contact = {'contact_name': _string};
final mcpPersonIdPattern = RegExp(r'^(PH|U)[0-9a-f]{12}$');

McpPrincipalTool mcpPersonUpdate(
  AgentPersonUpdate updates,
  AgentOperationPort operations,
  GuardedFetcher fetcher,
  Future<bool> Function(String viewer, String person) isVisible,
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
    if (operation is! String ||
        id is! String ||
        !mcpPersonIdPattern.hasMatch(id)) {
      throw const FormatException('Expected operation_id and person_id');
    }
    final key = AgentOperationKey(
      grantId: agent.principal.grantId,
      tool: mcpPersonUpdateName,
      operationId: operation,
    );
    try {
      final edit = _readEdit(id, arguments);
      final photo = _readPhoto(arguments['photo']);
      final result = await runMcpPrivateWrite(
        operations,
        key,
        arguments,
        (claim) async {
          try {
            // A real account outside my Field is as unavailable as a missing
            // one, so a refusal never reveals that the account exists.
            if (edit is ContactEdit && !await isVisible(agent.user.id, id)) {
              throw const IdNotFoundException();
            }
            return await updates.commit(
              agent.user.id,
              edit,
              operations,
              key,
              claim,
              preparePhoto: photo == null ? null : () => photo.prepare(fetcher),
            );
          } on IdNotFoundException {
            // A refusal for an unavailable person leaves no operation behind.
            await operations.withdraw(key, claim.fence);
            rethrow;
          }
        },
        completesInTransaction: photo != null,
      );
      return result.fields;
    } on AgentOperationStaleFence catch (error) {
      throw McpPrivateWriteRefusal({'code': error.code});
    } on IdNotFoundException {
      // Another user's person and a missing ID are refused alike.
      throw mcpPersonUnavailable;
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

const _photoByteLimit = 2 * 1024 * 1024;
const _invalidPhoto = IdWrongException(
  description: 'Invalid private photo input',
);

_PhotoSource? _readPhoto(Object? input) => switch (input) {
  null => null,
  final Map<String, Object?> source when source.length == 1 => switch (source) {
    {'base64': final String encoded}
        when encoded.isNotEmpty &&
            encoded.length <= ((_photoByteLimit + 2) ~/ 3) * 4 =>
      _InlinePhoto(encoded),
    {'url': final String text} => _RemotePhoto(
      Uri.tryParse(text) ?? (throw _invalidPhoto),
    ),
    _ => throw _invalidPhoto,
  },
  _ => throw _invalidPhoto,
};

sealed class _PhotoSource {
  const _PhotoSource();

  Future<Uint8List> prepare(GuardedFetcher fetcher) async {
    final Uint8List bytes;
    try {
      bytes = switch (this) {
        _InlinePhoto(:final encoded) => base64Decode(encoded),
        _RemotePhoto(:final url) => await fetcher.fetch(
          url,
          byteCap: _photoByteLimit,
        ),
      };
    } on FormatException {
      throw _invalidPhoto;
    } on FetchRefusal {
      throw _invalidPhoto;
    } on IOException {
      throw _invalidPhoto;
    }
    if (bytes.length > _photoByteLimit) throw _invalidPhoto;
    return preparePrivatePhoto(bytes);
  }
}

final class _InlinePhoto extends _PhotoSource {
  const _InlinePhoto(this.encoded);
  final String encoded;
}

final class _RemotePhoto extends _PhotoSource {
  const _RemotePhoto(this.url);
  final Uri url;
}
