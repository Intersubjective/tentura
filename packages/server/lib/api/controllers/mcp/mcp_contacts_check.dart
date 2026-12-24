import 'package:tentura_server/domain/use_case/contact_check_case.dart';

import 'mcp_client_key.dart';
import 'mcp_registry.dart';

const mcpContactsCheckName = 'tentura_contacts_check';

McpPrincipalTool mcpContactsCheck(ContactCheckCase checks) => (
  title: 'Check email contacts',
  requiredScopes: const ['tentura.read'],
  readOnlyHint: true,
  openWorldHint: false,
  destructiveHint: false,
  inputSchema: const {
    'type': 'object',
    'properties': {
      'contacts': {
        'type': 'array',
        'maxItems': kContactCheckBatchLimit,
        'items': {
          'type': 'object',
          'properties': {
            'client_key': clientKeySchema,
            'email': {'type': 'string'},
          },
          'required': ['client_key', 'email'],
          'additionalProperties': false,
        },
      },
      'emails': {
        'type': 'array',
        'maxItems': kContactCheckBatchLimit,
        'items': {'type': 'string'},
      },
    },
    'oneOf': [
      {
        'required': ['emails'],
      },
      {
        'required': ['contacts'],
      },
    ],
  },
  outputSchema: const {
    'type': 'object',
    'properties': {
      'results': {
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': {
            'client_key': clientKeySchema,
            'email': {'type': 'string'},
            'result': {
              'enum': ['on_tentura', 'not_found', 'unknown'],
            },
          },
          'required': ['email', 'result'],
          'additionalProperties': false,
        },
      },
    },
    'required': ['results'],
  },
  invoke: (agent, arguments) async {
    final keyed = arguments.containsKey('contacts');
    final inputs = arguments[keyed ? 'contacts' : 'emails'];
    if (inputs is! List<Object?> ||
        (keyed && arguments.containsKey('emails'))) {
      throw const FormatException('Expected emails or contacts');
    }
    final emails = <String>[];
    final keys = <String>[];
    for (final input in inputs) {
      if (!keyed && input is String) {
        emails.add(input);
      } else if ((keyed, input) case (
        true,
        final Map<String, Object?> item && {'email': final String email},
      ) when item.length == 2) {
        emails.add(email);
        keys.add(readClientKey(item['client_key']));
      } else {
        throw const FormatException('Invalid contact');
      }
    }
    final results = await checks.checkEmailsBatch(agent.user.id, emails);
    return {
      'results': [
        for (final (index, (:email, :result)) in results.indexed)
          <String, Object?>{
            if (keyed) 'client_key': keys[index],
            'email': email,
            'result': switch (result) {
              ContactCheckStatus.onTentura => 'on_tentura',
              ContactCheckStatus.notFound => 'not_found',
              ContactCheckStatus.unknown => 'unknown',
            },
          },
      ],
    };
  },
);
