import 'dart:convert';

import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/domain/attention/activity_target.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/port/agent_attention_port.dart';

import '../database/tentura_db.dart';
import 'agent_beacon_read_repository.dart';
import 'attention_dismissible_sql.dart';
import 'attention_sweep_repository.dart';
import 'statement_review_delivery_repository.dart';

final class AgentAttentionRepository implements AgentAttentionPort {
  const AgentAttentionRepository(this._db);
  final TenturaDb _db;

  // Transaction-time writers are covered by the safe upper alone. Keep IDs
  // for one lag interval as well, so a backdated receipt arriving just behind
  // the checkpoint is not lost. Carry only the still-overlapping part forward.
  static const _lag = Duration(seconds: 5);
  static const _idleCutoff = "now() - interval '24 hours'";
  // Prune only unlocked windows: reconciliation may already hold a receipt
  // lock that an acknowledgement needs while holding its window lock.
  static const _open =
      '''
WITH expired AS (
  DELETE FROM public.agent_attention_window
  WHERE (grant_id, id) IN (
    SELECT grant_id, id FROM public.agent_attention_window
    WHERE last_fetched_at < $_idleCutoff
    FOR UPDATE SKIP LOCKED
  )
), cutoff AS (
'''
      r'''
  -- Every open transaction counts, even a long idle one that has not
  -- written yet: its events will carry now(), the transaction start. One
  -- stuck session delays changes; leaving it out would lose them.
  SELECT least(now() - $2::text::interval,
               min(xact_start) - interval '1 second') AS upper
  FROM pg_stat_activity WHERE datname = current_database()
)
INSERT INTO public.agent_attention_window
  (grant_id, lower, upper, previous_ids, boundary_ids)
SELECT $1::text::uuid, coalesce(c.upper, '-infinity'), cutoff.upper,
       coalesce(c.boundary_ids, '{}'), coalesce((
         SELECT jsonb_object_agg(key, value)
         FROM jsonb_each_text(c.boundary_ids)
         WHERE value::timestamptz > cutoff.upper - $2::text::interval
       ), '{}')
FROM cutoff LEFT JOIN public.agent_attention_checkpoint c
  ON c.grant_id = $1::text::uuid
RETURNING id::text, upper::text
''';

  static const _resume =
      r'''
SELECT id::text, upper::text FROM public.agent_attention_window
WHERE grant_id = $1::text::uuid AND id::text = $2 AND cursor::text = $3
'''
      '''
  AND last_fetched_at >= $_idleCutoff
FOR UPDATE
''';

  static final _events =
      '''
WITH ${AttentionDismissibleSql.visibleWithSurface},
events AS (
  SELECT v.id, v.created_at, v.beacon_id, v.actor_user_id AS user_id,
         v.target_entity_id AS target_id, v.target_entity_id AS entity_id,
         v.coordination_item_id AS step_id,
         CASE WHEN v.kind = 'roomMention' THEN v.kind
              ELSE coalesce(o.event_type, v.presentation_payload->>'eventType', v.kind)
         END AS kind,
         CASE WHEN ${AttentionDismissibleSql.fieldPersonLink('v')}
              THEN 'fieldPersonLinks' ELSE v.surface END AS surface,
         CASE WHEN v.kind = 'roomMention' AND NOT v.tombstone_copy
              THEN v.body END AS excerpt,
         ${AttentionDismissibleSql.liveObligation('v')} AS outstanding,
         v.priority
  FROM visible v
  LEFT JOIN public.attention_occurrence o ON o.id = v.occurrence_id
  UNION ALL
  SELECT a.id, a.created_at, a.beacon_id, a.target_user_id, NULL,
         a.target_user_id, NULL, 'participantJoined', 'myWork', NULL, false, NULL
  FROM public.beacon_activity_event a
  JOIN public.beacon b ON b.id = a.beacon_id
  WHERE b.user_id = \$1 AND b.kind = 0
    AND a.type = ${BeaconActivityEventTypeBits.participantJoined}
    AND public.beacon_can_read_content(b.id, \$1)
),
'''
      r'''
changes AS (
  SELECT e.*, false AS live
  FROM events e CROSS JOIN public.agent_attention_window w
  WHERE w.grant_id = $2::text::uuid AND w.id::text = $3
    AND e.created_at <= w.upper
    AND e.created_at > w.lower - $5::text::interval
    AND NOT (w.previous_ids ? e.id)
    AND (e.created_at, e.id) > (w.after_at, w.after_id)
  ORDER BY e.created_at, e.id LIMIT $4
), result AS (
  SELECT * FROM changes
  UNION ALL
  SELECT e.*, true FROM events e WHERE e.outstanding
)
SELECT result.*, created_at::text AS event_time FROM result
ORDER BY live, CASE WHEN live THEN array_position(
  ARRAY['urgent','high','normal','low'], priority) END, created_at, id
''';

  @override
  Future<AgentAttentionPage> page(
    AgentPrincipal principal,
    AgentAttentionCursor? after,
    int limit,
  ) async {
    await StatementReviewDeliveryRepository(
      _db,
    ).reconcile([principal.userId]);
    final grant = Variable.withString(principal.grantId);
    final lag = Variable.withString('${_lag.inSeconds} seconds');
    final window = await _db
        .customSelect(
          after == null ? _open : _resume,
          variables: [
            grant,
            if (after == null)
              lag
            else ...[
              Variable.withString(after.windowId),
              Variable.withString(after.cursor),
            ],
          ],
        )
        .getSingleOrNull();
    if (window == null) throw const AgentAttentionInvalidCursor();
    final id = window.read<String>('id');
    final upper = DateTime.parse(window.read<String>('upper')).toUtc();
    final rows = await _db
        .customSelect(
          _events,
          variables: [
            Variable.withString(principal.userId),
            grant,
            Variable.withString(id),
            Variable.withInt(limit + 1),
            lag,
          ],
        )
        .get();
    final targets = [
      for (final row in rows)
        receiptTarget(
          event: row.read<String>('kind'),
          beaconId: row.readNullable<String>('beacon_id'),
          entityId: row.readNullable<String>('entity_id'),
          stepId: row.readNullable<String>('step_id'),
        ),
    ];
    final open = await AgentBeaconReadRepository(_db).openTargets(
      viewerId: principal.userId,
      discussions: principal.canReadDiscussion,
      targets: targets.nonNulls,
    );
    final changes = <AgentAttentionEvent>[];
    final outstanding = <AgentAttentionEvent>[];
    for (final (index, row) in rows.indexed) {
      (row.read<bool>('live') ? outstanding : changes).add((
        id: row.read<String>('id'),
        createdAt: DateTime.parse(row.read<String>('event_time')).toUtc(),
        kind: row.read<String>('kind'),
        surface: row.read<String>('surface'),
        requestId: row.readNullable<String>('beacon_id'),
        userId: row.readNullable<String>('user_id'),
        targetId: row.readNullable<String>('target_id'),
        excerpt: row.readNullable<String>('excerpt'),
        obligation: row.read<bool>('outstanding'),
        target: open[targets[index]],
      ));
    }
    final more = changes.length > limit;
    if (more) changes.removeLast();
    final last = changes.lastOrNull;
    final boundary = upper.subtract(_lag);
    final updated = await _db
        .customSelect(
          r'''
UPDATE public.agent_attention_window
SET after_at = coalesce($3::text::timestamptz, after_at),
    after_id = coalesce($4, after_id),
    boundary_ids = boundary_ids || $5::jsonb,
    last_fetched_at = statement_timestamp(),
    cursor = CASE WHEN $6 THEN gen_random_uuid() END
WHERE grant_id = $1::text::uuid AND id::text = $2
RETURNING cursor::text
''',
          variables: [
            grant,
            Variable.withString(id),
            Variable<String>(last?.createdAt.toIso8601String()),
            Variable<String>(last?.id),
            Variable.withString(
              jsonEncode({
                for (final event in changes)
                  if (event.createdAt.isAfter(boundary))
                    event.id: event.createdAt.toIso8601String(),
              }),
            ),
            Variable.withBool(more),
          ],
        )
        .getSingle();
    return (
      windowId: id,
      upper: upper,
      nextCursor: updated.readNullable<String>('cursor'),
      changes: changes,
      outstanding: outstanding,
    );
  }

  @override
  Future<bool> acknowledge(String grantId, String windowId) async {
    final row = await _db
        .customSelect(
          r'''
WITH finished AS (
  DELETE FROM public.agent_attention_window
  WHERE grant_id = $1::text::uuid AND id::text = $2 AND cursor IS NULL
'''
          '''
    AND last_fetched_at >= $_idleCutoff
  RETURNING grant_id, upper, boundary_ids
), advance AS (
  INSERT INTO public.agent_attention_checkpoint AS c (grant_id, upper, boundary_ids)
    SELECT grant_id, upper, boundary_ids FROM finished
  ON CONFLICT (grant_id) DO UPDATE
    SET upper = excluded.upper, boundary_ids = CASE
      WHEN c.upper = excluded.upper THEN c.boundary_ids || excluded.boundary_ids
      ELSE excluded.boundary_ids END
    WHERE c.upper <= excluded.upper
)
SELECT 1 FROM finished
''',
          variables: [
            Variable.withString(grantId),
            Variable.withString(windowId),
          ],
        )
        .getSingleOrNull();
    return row != null;
  }

  @override
  Future<bool> ownsSweep(String userId, String operationId) async {
    final row = await _db
        .customSelect(
          r'''
SELECT 1 FROM public.attention_clear_operation
WHERE id = $1 AND account_id = $2 AND surface = $3
''',
          variables: [
            Variable.withString(operationId),
            Variable.withString(userId),
            Variable.withString(AttentionSweepRepository.surface),
          ],
        )
        .getSingleOrNull();
    return row != null;
  }
}
