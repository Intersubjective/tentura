import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/use_case/user_case.dart';
import 'package:tentura_server/domain/util/account_profile_util.dart';

import 'mcp_registry.dart';
import 'mcp_tool_call.dart';

const mcpProfileUpdateName = 'tentura_profile_update';
const _string = {'type': 'string'};
const _boolean = {'type': 'boolean'};
const _properties = {
  'operation_id': _string,
  'confirm': _boolean,
  'display_name': _string,
  'bio': _string,
  'handle': _string,
  'discoverability': _boolean,
};

/// Refuse unknown fields before claiming the operation or asking for consent.
void validateMcpProfileUpdateArguments(Map<String, Object?> arguments) {
  if (arguments['operation_id'] is! String ||
      arguments.entries.any(
        (entry) => switch (_properties[entry.key]) {
          _string => entry.value is! String,
          _boolean => entry.value is! bool,
          _ => true,
        },
      )) {
    throw const FormatException('Invalid profile update arguments');
  }
}

McpPrincipalTool mcpProfileUpdate(UserCase users) => (
  title: 'Update my profile',
  requiredScopes: const ['profile.write'],
  readOnlyHint: false,
  openWorldHint: true,
  destructiveHint: false,
  inputSchema: const {
    'type': 'object',
    'properties': _properties,
    'required': ['operation_id'],
    'additionalProperties': false,
  },
  outputSchema: const {
    'type': 'object',
    'properties': {
      'performed_count': {'type': 'integer'},
    },
    'required': ['performed_count'],
  },
  invoke: (agent, arguments) async {
    final (name, bio, handle, discoverability) = switch ((
      arguments['display_name'],
      arguments['bio'],
      arguments['handle'],
      arguments['discoverability'],
    )) {
      (
        final String? name,
        final String? bio,
        final String? handle,
        final bool? choice,
      ) =>
        (name, bio, handle, choice),
      _ => throw const FormatException('Invalid profile update arguments'),
    };
    final displayName = normalizeAccountDisplayName(name);
    if (name != null && displayName == null) {
      throw const McpPrivateWriteRefusal({'code': 'invalid_display_name'});
    }
    if (displayName == null &&
        bio == null &&
        handle == null &&
        discoverability == null) {
      throw const McpPrivateWriteRefusal({'code': 'empty_profile_update'});
    }
    try {
      await users.updateProfile(
        id: agent.principal.userId,
        displayName: displayName,
        description: bio,
        setHandle: handle != null,
        handle: handle,
        discoverability: discoverability,
      );
    } on IdWrongException {
      throw const McpPrivateWriteRefusal({'code': 'invalid_handle'});
    }
    return {'performed_count': 1};
  },
);
