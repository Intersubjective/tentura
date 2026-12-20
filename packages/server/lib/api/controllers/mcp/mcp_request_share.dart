import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/entity/phantom_invite.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/forward/forward_constants.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';

import 'mcp_invites_prepare.dart';
import 'mcp_registry.dart';
import 'mcp_tool_call.dart';

const mcpRequestShareName = 'tentura_request_share';
const _string = {'type': 'string'};
const _fields = {
  'request_id': _string,
  'recipients': {
    'type': 'array',
    'items': _string,
    'minItems': 1,
    'uniqueItems': true,
  },
  'notes': {'type': 'string', 'maxLength': kForwardNoteMaxLength},
  'preapprove': {'type': 'boolean'},
};
final _recipientId = RegExp(r'^(U|PH)[0-9a-f]{12}$');
const requestShareUnavailable = McpPrivateWriteRefusal({
  'code': 'request_unavailable',
});

String shareRequestId(Object? value) {
  if (value is! String) throw const FormatException('Expected request_id');
  if (!inviteRequestId.hasMatch(value)) throw requestShareUnavailable;
  return value;
}

McpPrincipalTool mcpRequestShare(
  ForwardCase forwards,
  PhantomCase people,
  Future<bool> Function(String, List<String>) allKnown,
  Uri origin,
) => (
  title: 'Share a Request with people and prepare pending invitations',
  requiredScopes: const ['requests.write'],
  readOnlyHint: false,
  openWorldHint: true,
  destructiveHint: false,
  inputSchema: const {
    'type': 'object',
    'properties': {
      ..._fields,
      'operation_id': inviteReplayKey,
      'confirm': {'type': 'boolean'},
    },
    'required': ['request_id', 'recipients'],
    'additionalProperties': false,
  },
  outputSchema: const {
    'type': 'object',
    'properties': {
      'delivered': {'type': 'array', 'items': _string},
      'pending': {
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': {
            'phantom_id': _string,
            'invite_link': {
              'type': 'string',
              'description':
                  "The person's personal link with ?r=<request_id>; "
                  'tentura_invites_prepare returns this same link while the '
                  'share is pending.',
            },
          },
        },
      },
      'skipped': {
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': {'recipient_id': _string, 'reason': _string},
        },
      },
      'performed_count': {'type': 'integer'},
    },
    'required': ['delivered', 'pending', 'skipped', 'performed_count'],
  },
  invoke: (agent, args) async {
    final owner = agent.principal.userId;
    final request = shareRequestId(args['request_id']);
    final recipients = args['recipients'];
    final notes = args.containsKey('notes') ? args['notes'] : '';
    final preapprove = args.containsKey('preapprove')
        ? args['preapprove']
        : false;
    if (recipients is! List<Object?> ||
        notes is! String ||
        notes.runes.length > kForwardNoteMaxLength ||
        preapprove is! bool ||
        args.keys.any(
          (key) =>
              !_fields.containsKey(key) &&
              !(key == 'operation' && args[key] is AgentOperationKey) &&
              !(key == 'replay' && args[key] is AgentOperationDone),
        )) {
      throw const FormatException('Invalid Request share');
    }
    final targets = <String, AgentEffectKind>{};
    final users = <String>[];
    final phantoms = <String>[];
    for (final id in recipients) {
      if (id is! String ||
          !_recipientId.hasMatch(id) ||
          id == owner ||
          targets.containsKey(id)) {
        throw const FormatException('Invalid recipient');
      }
      if (id.startsWith('PH')) {
        targets[id] = AgentEffectKind.phantom;
        phantoms.add(id);
      } else {
        targets[id] = AgentEffectKind.user;
        users.add(id);
      }
    }
    if (phantoms.length > kPhantomInviteBatchLimit) {
      throw const FormatException('Too many phantom recipients');
    }

    final codes = <String, String>{};
    final delivered = <String>{};
    String? batchId;
    final pendingForwardIds = <String>[];
    final blocked = <String>[];
    final alreadyShared = <String>[];
    final unavailable = <String>[];
    final skipped = <String, List<String>>{
      'blocked': blocked,
      'already_shared': alreadyShared,
      'unavailable': unavailable,
    };
    final AgentOperationResult audit;
    switch (args['replay'] ?? args['operation']) {
      case AgentOperationDone(:final result):
        // Rehydrate live links, never persist invite secrets or send again.
        audit = result;
        List<String> ids(String group) =>
            switch (result.fields['${group}_ids']) {
              final List<Object?> values => values.whereType<String>().toList(),
              _ => [],
            };
        delivered.addAll(ids('delivered'));
        for (final entry in skipped.entries) {
          entry.value.addAll(ids(entry.key));
        }
        final pending = ids('pending');
        if (pending.isNotEmpty) {
          final invites = await people.phantomInviteEnsureBatch(
            ownerId: owner,
            ids: pending,
            requestId: request,
            createMissing: false,
          );
          for (final invite in invites) {
            if (invite.code case final code? when invite.share != null) {
              codes[invite.phantomId] = code;
            }
          }
        }
      case final AgentOperationKey key:
        final mode = agent.principal.policy.admissionMode;
        if (preapprove &&
            (mode == AgentAdmissionMode.off ||
                mode == AgentAdmissionMode.knownOnly &&
                    users.isNotEmpty &&
                    !await allKnown(owner, users))) {
          throw const McpPrivateWriteRefusal({
            'code': 'preapproval_not_allowed',
          });
        }
        try {
          if (users.isNotEmpty) {
            final batch = await forwards.forward(
              senderId: owner,
              beaconId: request,
              recipientIds: users,
              preapprove: preapprove,
              agentOperation: key,
              sharedNote: notes,
            );
            batchId = batch.batchId;
            delivered.addAll(batch.deliveredRecipientIds);
            blocked.addAll(batch.blockedSkippedRecipientIds);
            alreadyShared.addAll(batch.alreadyForwardedRecipientIds);
            unavailable.addAll(batch.availabilitySkippedRecipientIds);
          }
          for (final id in phantoms) {
            final share = await people.shareRequest(
              ownerId: owner,
              phantomId: id,
              beaconId: request,
              note: notes,
              preapprove: preapprove,
              agentOperation: key,
            );
            if (share.changed) {
              codes[id] = share.code;
              pendingForwardIds.add(share.pendingId);
            } else {
              alreadyShared.add(id);
            }
          }
        } on UnauthorizedException {
          throw requestShareUnavailable;
        } on IdNotFoundException {
          throw requestShareUnavailable;
        } on BeaconNotRequestException {
          throw requestShareUnavailable;
        } on PhantomJoiningException {
          throw requestShareUnavailable;
        }
        audit = AgentOperationResult({
          'request_id': request,
          'delivered_ids': delivered.toList(),
          'pending_ids': codes.keys.toList(),
          'batch_id': ?batchId,
          'pending_forward_ids': pendingForwardIds,
          for (final entry in skipped.entries) '${entry.key}_ids': entry.value,
          'performed_count': delivered.length + codes.length,
        });
      default:
        throw const FormatException('Expected share operation');
    }
    final batch = (
      audit: audit,
      units: delivered.length + codes.length,
      output: {
        'delivered': delivered.toList(),
        'pending': [
          for (final entry in codes.entries)
            {
              'phantom_id': entry.key,
              'invite_link': inviteLink(origin, entry.value, request),
            },
        ],
        'skipped': [
          for (final entry in skipped.entries)
            for (final id in entry.value)
              {'recipient_id': id, 'reason': entry.key},
        ],
        'performed_count': audit.fields['performed_count'],
      },
      effects: [
        for (final MapEntry(key: id, value: kind) in targets.entries)
          AgentOperationEffect(
            kind: kind,
            entityId: id,
            outcome: switch (kind) {
              AgentEffectKind.user when delivered.contains(id) =>
                AgentEffectOutcome.created,
              AgentEffectKind.phantom when codes.containsKey(id) =>
                AgentEffectOutcome.queued,
              _ => AgentEffectOutcome.skipped,
            },
          ),
      ],
    );
    return {'batch': batch};
  },
);
