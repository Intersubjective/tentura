import 'package:tentura_server/domain/use_case/contact_check_case.dart';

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
      'emails': {
        'type': 'array',
        'maxItems': kContactCheckBatchLimit,
        'items': {'type': 'string'},
      },
    },
    'required': ['emails'],
  },
  outputSchema: const {
    'type': 'object',
    'properties': {
      'results': {
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': {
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
    final inputs = arguments['emails'];
    if (inputs is! List<Object?>) {
      throw const FormatException('Expected an array of email strings');
    }
    final emails = [
      for (final input in inputs)
        if (input case final String email)
          email
        else
          throw const FormatException('Expected an array of email strings'),
    ];
    final results = await checks.checkEmailsBatch(agent.user.id, emails);
    return {
      'results': [
        for (final (:email, :result) in results)
          <String, Object?>{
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
