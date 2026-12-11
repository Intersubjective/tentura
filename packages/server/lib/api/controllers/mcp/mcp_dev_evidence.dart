import 'package:tentura_server/data/service/email/qa_email_sink.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/port/dev_puppet_repository_port.dart';
import 'package:tentura_server/domain/use_case/dev_notification_evidence_case.dart';

import 'mcp_registry.dart';
import 'mcp_tool_call.dart' show McpOperatorToolRefusal;

Map<String, McpTool> mcpDevEvidenceTools({
  required Future<AgentPrincipal> Function(String) resolveActor,
  required Future<DevPuppetAccount?> Function(String) lookupPuppet,
  required QaEmailSink emailSink,
  required DevNotificationEvidenceCase notifications,
}) => {
  'dev_email_latest': _inspection(
    title: 'Inspect the latest QA email for a dev puppet',
    outputSchema: const {
      'type': 'object',
      'properties': {
        'found': {'type': 'boolean'},
        'email': _string,
        'kind': _nullableString,
        'sentAt': _nullableString,
        'verifyUrl': _string,
        'subject': _string,
        'text': _string,
      },
      'required': ['found'],
    },
    resolveActor: resolveActor,
    inspect: (actor) async {
      final puppet = await lookupPuppet(actor);
      if (puppet == null) {
        throw const DevPuppetPrincipalRefused(DevPuppetRefusalKind.notPuppet);
      }
      try {
        final (:email, :record) = await emailSink.latest(
          devPuppetEmail(puppet.runId, puppet.key),
        );
        if (record == null) return {'found': false};
        return {
          'found': true,
          'email': email,
          'kind': record.kind,
          'sentAt': record.sentAt,
          'verifyUrl': ?record.verifyUrl,
          'subject': ?record.subject,
          'text': ?record.text,
        };
      } on QaEmailSinkRefusal catch (refusal) {
        throw McpOperatorToolRefusal(refusal.name, refusal.message);
      }
    },
  ),
  'dev_notifications_rendered': _inspection(
    title: 'Inspect rendered notifications for a dev puppet',
    outputSchema: const {
      'type': 'object',
      'properties': {
        'items': {
          'type': 'array',
          'items': {
            'type': 'object',
            'properties': {
              'id': _string,
              'kind': _string,
              'presentation_key': _string,
              'created_at': _string,
              'title': _string,
              'body': _string,
            },
            'required': [
              'id',
              'kind',
              'presentation_key',
              'created_at',
              'title',
              'body',
            ],
          },
        },
      },
      'required': ['items'],
    },
    resolveActor: resolveActor,
    inspect: (actor) async => {
      'items': [
        for (final item in await notifications.read(actor))
          {
            'id': item.id,
            'kind': item.kind,
            'presentation_key': item.presentationKey,
            'created_at': item.createdAt.toUtc().toIso8601String(),
            'title': item.title,
            'body': item.body,
          },
      ],
    },
  ),
};

const _string = {'type': 'string'};
const _nullableString = {
  'type': ['string', 'null'],
};

McpTool _inspection({
  required String title,
  required Map<String, Object?> outputSchema,
  required Future<AgentPrincipal> Function(String) resolveActor,
  required Future<Map<String, Object?>> Function(String) inspect,
}) => (
  title: title,
  requiredScopes: const [],
  readOnlyHint: true,
  openWorldHint: false,
  destructiveHint: false,
  inputSchema: const {
    'type': 'object',
    'properties': {
      'act_as': {'type': 'string', 'minLength': 1},
    },
    'required': ['act_as'],
    'additionalProperties': false,
  },
  outputSchema: outputSchema,
  invoke: (arguments) async {
    final actor = arguments['act_as'];
    if (arguments.length != 1 ||
        actor is! String ||
        actor.trim().isEmpty ||
        actor.contains('\u0000')) {
      throw const FormatException('Invalid actor selector');
    }
    return inspect((await resolveActor(actor)).userId);
  },
);
