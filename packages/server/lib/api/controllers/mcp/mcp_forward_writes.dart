import 'package:tentura_server/domain/capability/capability_tag.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/forward/forward_constants.dart';
import 'package:tentura_server/domain/port/forward_edge_repository_port.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';
import 'package:tentura_server/domain/use_case/capability_routing_case.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';
import 'package:tentura_server/domain/use_case/phantom_forward_delivery_case.dart';

import 'mcp_invites_prepare.dart';
import 'mcp_post_writes.dart';
import 'mcp_registry.dart';
import 'mcp_request_share.dart';

const _string = {'type': 'string'};
const _request = {'request_id': _string};
const _pair = {..._request, 'recipient_id': _string};
const _offer = {'pending_id': _string, 'merge_id': _string};
const _slug = {'enum': kCapabilitySlugOrder};
typedef _Json = Map<String, Object?>;

enum ForwardWrite {
  update(
    'tentura_share_update',
    'Edit my forwarded note and optional reasons',
    {
      ..._pair,
      'note': {'type': 'string', 'maxLength': kForwardNoteMaxLength},
      'reasons': {'type': 'array', 'items': _slug},
    },
  ),
  confirm(
    'tentura_offered_forward_confirm',
    'Send the saved Request to the linked account',
    {..._request, ..._offer},
  ),
  dismiss(
    'tentura_offered_forward_cancel',
    'Dismiss my Activity prompt without sending the offer',
    _offer,
  ),
  revoke(
    'tentura_share_preapproval_revoke',
    'Revoke unused pre-approval for my Request share',
    _pair,
  ),
  open('tentura_forwarding_open', 'Open forwarding on my Post', {
    'post_id': _string,
  }),
  mute(
    'tentura_routing_mute_set',
    'Change my routing mute for one capability',
    {
      'slug': _slug,
      'muted': {'type': 'boolean'},
    },
  ),
  read(
    'tentura_forward_mark_read',
    'Mark my inbound forwards for one Request as read',
    _request,
  );

  const ForwardWrite(this.tool, this.title, this.fields);
  final String tool;
  final String title;
  final Map<String, Object?> fields;

  bool get private => this == dismiss || this == mute;
  bool get destructive => this == revoke;
  String get resultKey => switch (this) {
    dismiss || confirm => 'pending_id',
    open => 'post_id',
    mute => 'muted_count',
    _ => 'request_id',
  };

  // Validate before asking for confirmation or claiming the operation. None
  // of these inputs denotes a collection of targets or a recipient selector.
  void validate(Map<String, Object?> args) {
    if (!args.keys.every(fields.containsKey)) {
      throw const FormatException('Unexpected forward argument');
    }
    for (final key in fields.keys) {
      final value = args[key];
      if (value is String && value.contains('\u0000')) {
        throw FormatException('Invalid $key');
      }
      final valid = switch (key) {
        'note' =>
          value is String && value.runes.length <= kForwardNoteMaxLength,
        'reasons' =>
          !args.containsKey(key) ||
              value is List<Object?> &&
                  value.every(kAllowedCapabilitySlugs.contains),
        'slug' => kAllowedCapabilitySlugs.contains(value),
        'muted' => value is bool,
        _ => value is String && value.trim().isNotEmpty && !value.contains('*'),
      };
      if (!valid) throw FormatException('Invalid $key');
    }
  }
}

final forwardWrites = {
  for (final write in ForwardWrite.values) write.tool: write,
};

Map<String, McpPrincipalTool> mcpForwardWrites(
  ForwardCase forwards,
  ForwardEdgeRepositoryPort edges,
  PhantomForwardDeliveryCase offers,
  BeaconCase beacons,
  CapabilityRoutingCase routing,
) {
  Future<_Json> apply(ForwardWrite write, String owner, _Json args) async {
    T field<T>(String key) => switch (args[key]) {
      final T value => value,
      _ => throw FormatException('Invalid $key'),
    };
    final refusal = write == ForwardWrite.open
        ? postUnavailable
        : requestShareUnavailable;
    try {
      switch (write) {
        case ForwardWrite.update || ForwardWrite.revoke:
          final id = field<String>('request_id');
          final edge = await edges.findActiveEdge(
            beaconId: id,
            senderId: owner,
            recipientId: field<String>('recipient_id'),
          );
          if (edge == null) throw refusal;
          final changed = write == ForwardWrite.revoke
              ? await forwards.revokePreapproval(
                  edgeId: edge.id,
                  senderId: owner,
                )
              : await forwards.updateForward(
                  edgeId: edge.id,
                  senderId: owner,
                  note: field<String>('note'),
                  reasonSlugs: field<List<Object?>?>(
                    'reasons',
                  )?.whereType<String>().toList(),
                  requestOnly: true,
                );
          if (!changed) throw refusal;
        case ForwardWrite.confirm:
          await offers.confirmForward(
            senderId: owner,
            id: field<String>('pending_id'),
            mergeId: field<String>('merge_id'),
            expectedTarget: (
              beaconId: field<String>('request_id'),
              recipientId: null,
            ),
          );
        case ForwardWrite.dismiss:
          await offers.cancel(
            senderId: owner,
            id: field<String>('pending_id'),
            mergeId: field<String>('merge_id'),
          );
        case ForwardWrite.open:
          await beacons.openForwarding(
            beaconId: field<String>('post_id'),
            userId: owner,
          );
        case ForwardWrite.mute:
          final muted = field<bool>('muted');
          await routing.setRoutingMute(
            actorId: owner,
            slug: field<String>('slug'),
            muted: muted,
          );
          return {write.resultKey: muted ? 1 : 0};
        case ForwardWrite.read:
          await forwards.markForwardRead(
            beaconId: field<String>('request_id'),
            userId: owner,
          );
      }
      return {write.resultKey: args[write.resultKey]};
    } on IdNotFoundException {
      throw refusal;
    } on UnauthorizedException {
      throw refusal;
    } on BeaconNotRequestException {
      throw refusal;
    } on BeaconCreateException {
      throw refusal;
    }
  }

  return {
    for (final write in ForwardWrite.values)
      write.tool: (
        title: write.title,
        requiredScopes: const ['requests.write'],
        readOnlyHint: false,
        openWorldHint: !write.private && !write.destructive,
        destructiveHint: write.destructive,
        inputSchema: {
          'type': 'object',
          'properties': {
            ...write.fields,
            'operation_id': inviteReplayKey,
            if (!write.private) 'confirm': {'type': 'boolean'},
          },
          'required': [
            'operation_id',
            ...write.fields.keys.where((key) => key != 'reasons'),
          ],
          'additionalProperties': false,
        },
        outputSchema: {
          'type': 'object',
          'properties': {
            write.resultKey: write == ForwardWrite.mute
                ? {'type': 'integer'}
                : _string,
          },
          'required': [write.resultKey],
        },
        invoke: (agent, args) => apply(write, agent.principal.userId, args),
      ),
  };
}
