import 'package:injectable/injectable.dart';

import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/port/forward_preapproval_port.dart';

import '../database/tentura_db.dart';

@Injectable(as: ForwardPreapprovalPort)
final class ForwardPreapprovalRepository implements ForwardPreapprovalPort {
  const ForwardPreapprovalRepository(this._db);

  final TenturaDb _db;

  static const _live = '''
cancelled_at IS NULL AND preapproved_at IS NOT NULL
AND preapproval_consumed_at IS NULL AND preapproval_revoked_at IS NULL
''';

  @override
  Future<void> lockEdge(String edgeId) => _db.customStatement(
    r'SELECT id FROM public.beacon_forward_edge WHERE id = $1 FOR UPDATE',
    [edgeId],
  );

  @override
  Future<String?> lockLive(
    String beaconId,
    String authorId,
    String recipientId,
  ) async {
    final row = await _db
        .customSelect(
          '''
SELECT id FROM public.beacon_forward_edge
WHERE beacon_id = \$1 AND sender_id = \$2 AND recipient_id = \$3 AND $_live
FOR UPDATE
''',
          variables: [
            Variable.withString(beaconId),
            Variable.withString(authorId),
            Variable.withString(recipientId),
          ],
        )
        .getSingleOrNull();
    return row?.read<String>('id');
  }

  @override
  Future<bool> approve(String edgeId, AgentOperationKey? operation) async {
    // Never reset a consumed confirmation or revive a revoked one on replay.
    final changed = await _db.customUpdate(
      r'''
UPDATE public.beacon_forward_edge
SET preapproved_at = now(), preapproved_by_operation = $2,
    preapproved_by_grant = $3::text::uuid
WHERE id = $1 AND cancelled_at IS NULL AND preapproved_at IS NULL
''',
      variables: [
        Variable.withString(edgeId),
        Variable<String>(operation?.operationId),
        Variable<String>(operation?.grantId),
      ],
    );
    return changed == 1;
  }

  @override
  Future<bool> carryApproval(String edgeId, String pendingForwardId) async =>
      await _db.customUpdate(
        r'''
UPDATE public.beacon_forward_edge e
SET preapproved_at = f.preapproved_at,
    preapproved_by_operation = f.preapproved_by_operation,
    preapproved_by_grant = f.preapproved_by_grant
FROM public.phantom_pending_forward f
WHERE e.id = $1 AND e.cancelled_at IS NULL AND e.preapproved_at IS NULL
  AND f.id = $2 AND f.beacon_id = e.beacon_id AND f.sender_id = e.sender_id
  AND f.recipient_id = e.recipient_id AND f.preapproved_at IS NOT NULL
  AND f.preapproval_consumed_at IS NULL AND f.preapproval_revoked_at IS NULL
''',
        variables: [
          Variable.withString(edgeId),
          Variable.withString(pendingForwardId),
        ],
      ) ==
      1;

  @override
  Future<bool> revoke(String edgeId) async =>
      await _db.customUpdate(
        '''
UPDATE public.beacon_forward_edge SET preapproval_revoked_at = now()
WHERE id = \$1 AND $_live
''',
        variables: [Variable.withString(edgeId)],
      ) ==
      1;

  @override
  Future<void> consume(String edgeId) async {
    final changed = await _db.customUpdate(
      '''
UPDATE public.beacon_forward_edge SET preapproval_consumed_at = now()
WHERE id = \$1 AND $_live
''',
      variables: [Variable.withString(edgeId)],
    );
    if (changed != 1) throw StateError('Locked confirmation is no longer live');
  }

  @override
  Future<String?> lockPendingOfferMessage(
    String beaconId,
    String userId,
  ) async {
    final row = await _db
        .customSelect(
          r'''
SELECT o.message FROM public.beacon_help_offer o
WHERE o.beacon_id = $1 AND o.user_id = $2 AND o.status = 0 AND o.offer_kind = 0
AND NOT EXISTS (
  SELECT 1 FROM public.beacon_participant p
  WHERE p.beacon_id = o.beacon_id AND p.user_id = o.user_id AND p.room_access = $3
)
FOR UPDATE OF o
''',
          variables: [
            Variable.withString(beaconId),
            Variable.withString(userId),
            Variable.withInt(RoomAccessBits.admitted),
          ],
        )
        .getSingleOrNull();
    return row?.read<String>('message');
  }

  @override
  Future<bool> lockAuthorizedGrant(
    String authorId,
    AgentOperationKey key,
  ) async {
    if (key.tool != 'tentura_request_share') return false;
    final row = await _db
        .customSelect(
          r'''
SELECT g.id FROM public.agent_grant g
JOIN public.agent_operation op ON op.grant_id = g.id
WHERE g.user_id = $1 AND g.id = $2::text::uuid AND g.revoked_at IS NULL
  AND g.scopes @> ARRAY['requests.write', 'admission.write']
  AND g.policy->>'admission_mode' IN ('any', 'known_only')
  AND op.tool = $3 AND op.operation_id = $4 AND op.state = 'running'
  AND op.lease_until > clock_timestamp()
FOR UPDATE OF g, op
''',
          variables: [
            Variable.withString(authorId),
            Variable.withString(key.grantId),
            Variable.withString(key.tool),
            Variable.withString(key.operationId),
          ],
        )
        .getSingleOrNull();
    return row != null;
  }
}
