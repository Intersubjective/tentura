import 'dart:convert';

import 'package:injectable/injectable.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/entity/phantom_pending_forward.dart';
import 'package:tentura_server/domain/port/agent_activity_port.dart';

import '../database/tentura_db.dart';
import 'field_population_sql.dart';

@Injectable(as: AgentActivityPort)
final class AgentActivityRepository implements AgentActivityPort {
  const AgentActivityRepository(this._db);
  final TenturaDb _db;
  static const _pageSize = 50;

  @override
  Future<AgentActivityPage> list(
    String owner,
    String grantId,
    String? cursor,
  ) async {
    final rows = await _read(
      owner,
      r'''
AND o.grant_id = $3::text::uuid
AND ($4::text IS NULL OR (o.created_at, o.id) < (
  SELECT created_at, id FROM public.agent_operation
  WHERE grant_id = o.grant_id AND id = $4::text::uuid AND state = 'done'
))
ORDER BY o.created_at DESC, o.id DESC LIMIT $5
''',
      [
        Variable.withString(grantId),
        Variable<String>(cursor),
        Variable.withInt(_pageSize + 1),
      ],
    );
    final more = rows.length > _pageSize;
    if (more) rows.removeLast();
    return (items: rows, nextCursor: more ? rows.last.id : null);
  }

  @override
  Future<AgentActivity?> lock(String owner, String id) async => (await _read(
    owner,
    r'AND o.id = $3::text::uuid FOR UPDATE OF o',
    [Variable.withString(id)],
  )).singleOrNull;

  // Page operations before joining their effects. Single-target tools can
  // record a person or draft directly in the replay result rather than a chunk.
  Future<List<AgentActivity>> _read(
    String owner,
    String filter,
    List<Variable> variables,
  ) async {
    final rows = await _db
        .customSelect(
          '''
WITH $fieldPopulationCtesSql, page AS (
  SELECT o.* FROM public.agent_operation o
  JOIN public.agent_grant g ON g.id = o.grant_id
  WHERE g.user_id = \$1 AND o.state = 'done' $filter
), targets AS (
  SELECT p.*, e.chunk_index, e.effect_index,
         coalesce(e.entity_kind IN ('phantom','user','contact'),
                  p.result->>'person_id' IS NOT NULL OR p.result->>'user_id' IS NOT NULL) AS is_person,
         CASE WHEN p.tool = 'tentura_request_draft' THEN p.result->>'request_id'
              ELSE coalesce(e.entity_id, p.result->>'person_id', p.result->>'user_id') END AS target
  FROM page p LEFT JOIN public.agent_operation_effect e USING (grant_id, tool, operation_id)
)
SELECT t.id::text, t.grant_id::text, t.tool, t.operation_id, t.created_at::text,
       t.undone_at IS NOT NULL AS undone, t.undo_handle::text, t.result::text,
       CASE WHEN b.status = ${BeaconStatus.draft.smallintValue} THEN b.client_op_id END AS client_op_id,
       t.target, v.object AS connected_person,
       CASE WHEN t.is_person THEN coalesce(p.display_name, c.contact_name, u.display_name)
            ELSE b.title END AS name,
       t.is_person AND p.id IS NULL AND u.id IS NULL AS removed
FROM targets t
LEFT JOIN public.beacon b ON t.tool = 'tentura_request_draft' AND b.id = t.target
  AND b.user_id = \$1 AND b.status <> ${BeaconStatus.deleted.smallintValue}
LEFT JOIN public.vote_user v ON v.subject = \$1 AND v.object = t.result->>'person_id'
  AND v.amount = 1 AND v.connection_id = t.undo_handle
LEFT JOIN public.phantom p ON p.id = t.target AND p.owner_id = \$1
LEFT JOIN population visible_target ON visible_target.id = t.target
LEFT JOIN public."user" u ON u.id = visible_target.id AND NOT public.block_hides(\$1, u.id)
LEFT JOIN public.user_contact c ON c.subject_id = u.id AND c.viewer_id = \$1
ORDER BY t.created_at DESC, t.id DESC, t.chunk_index, t.effect_index
''',
          variables: [
            Variable.withString(owner),
            Variable.withString(kConstellationContext),
            ...variables,
          ],
        )
        .get();
    final items = <String, AgentActivity>{};
    for (final row in rows) {
      final id = row.read<String>('id');
      final item = items.putIfAbsent(id, () => _activity(row));
      if (row.readNullable<String>('target') case final entityId?) {
        item.effects.add((
          entityId: entityId,
          name: row.readNullable<String>('name'),
          removed: row.read<bool>('removed'),
        ));
      }
    }
    return items.values.toList();
  }

  AgentActivity _activity(QueryRow row) {
    final tool = row.read<String>('tool');
    final operationId = row.read<String>('operation_id');
    final result = jsonDecode(row.read<String>('result'));
    if (result is! Map<String, Object?>) {
      throw StateError('Invalid activity result');
    }
    final undone = row.read<bool>('undone');
    return (
      id: row.read<String>('id'),
      tool: tool,
      operationId: operationId,
      createdAt: DateTime.parse(
        row.read<String>('created_at'),
      ).toUtc().toIso8601String(),
      undone: undone,
      undo: undone
          ? null
          : activityUndo(
              grantId: row.read<String>('grant_id'),
              tool: tool,
              operationId: operationId,
              result: result,
              handle: row.readNullable<String>('undo_handle'),
              draftCreationKey: row.readNullable<String>('client_op_id'),
              connectedPerson: row.readNullable<String>('connected_person'),
            ),
      effects: [],
    );
  }

  @override
  Future<void> markUndone(String id) async {
    await _db.customUpdate(
      r'UPDATE public.agent_operation SET undone_at = now() WHERE id = $1::text::uuid',
      variables: [Variable.withString(id)],
    );
  }

  // A share may have just upgraded an earlier forward. In that case revoke
  // only the approval, and never cancel a later share to the same person.
  @override
  Future<ShareWithdrawal> withdrawShare(String owner, String id) async {
    final rows = await _db.customWriteReturning(
      r'''
WITH op AS (
  SELECT o.* FROM public.agent_operation o JOIN public.agent_grant g ON g.id = o.grant_id
  WHERE g.user_id = $1 AND o.id = $2::text::uuid AND o.tool = 'tentura_request_share'
), saved AS (
  SELECT f.id, f.state, f.forward_edge_id, f.resolved_at,
         o.result->'pending_forward_ids' @> jsonb_build_array(f.id) AS created
  FROM public.phantom_pending_forward f JOIN op o ON f.beacon_id = o.result->>'request_id'
  WHERE f.sender_id = $1 AND (o.result->'pending_forward_ids' @> jsonb_build_array(f.id)
    OR (f.preapproved_by_grant = o.grant_id AND f.preapproved_by_operation = o.operation_id))
), withdrawn AS (
  UPDATE public.phantom_pending_forward f
  SET state = CASE WHEN p.created THEN 'lapsed' ELSE f.state END,
      resolved_at = CASE WHEN p.created THEN now() ELSE f.resolved_at END,
      lapse_reason = CASE WHEN p.created THEN $3 ELSE f.lapse_reason END,
      preapproval_revoked_at = CASE WHEN f.preapproved_at IS NOT NULL THEN now() END
  FROM saved p WHERE f.id = p.id AND f.state = 'pending' AND f.preapproval_consumed_at IS NULL
  RETURNING f.id
), edges AS (
  SELECT e.id, (e.batch_id = o.result->>'batch_id' OR f.id IS NOT NULL) IS TRUE AS created,
         e.preapproved_by_grant = o.grant_id AND e.preapproved_by_operation = o.operation_id AS upgraded
  FROM public.beacon_forward_edge e JOIN op o ON e.beacon_id = o.result->>'request_id'
  -- Delivery uses a new batch. Only a new edge shares the resolution's
  -- transaction timestamp; delivery may also reuse an existing forward.
  LEFT JOIN saved f ON f.created AND f.state = 'delivered'
    AND f.forward_edge_id = e.id AND f.resolved_at = e.created_at
  WHERE e.sender_id = $1 AND e.cancelled_at IS NULL
)
SELECT NULL::text AS edge_id, false AS created FROM withdrawn
UNION ALL
SELECT id, created FROM edges WHERE created OR upgraded
''',
      variables: [
        Variable.withString(owner),
        Variable.withString(id),
        Variable.withString(PhantomForwardLapsed.cancelledByOwner.reason),
      ],
      updates: {_db.phantomPendingForwards},
    );
    final edges = [
      for (final row in rows)
        if (row.readNullable<String>('edge_id') case final edge?)
          (id: edge, created: row.read<bool>('created')),
    ];
    return (pending: rows.length - edges.length, edges: edges);
  }
}
