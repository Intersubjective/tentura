import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/capability/capability_consts.dart';
import 'package:tentura_server/domain/capability/capability_evidence_models.dart';
import 'package:tentura_server/domain/port/capability_tag_evidence_port.dart';

import '../database/tentura_db.dart';

@Injectable(as: CapabilityTagEvidencePort, order: 1)
class CapabilityTagEvidenceRepository implements CapabilityTagEvidencePort {
  const CapabilityTagEvidenceRepository(this._database);

  final TenturaDb _database;

  @override
  Future<TagEvidencePage> fetchTagEvidence({
    required String viewerId,
    required String subjectId,
    required String slug,
    required TagEvidenceCursor? cursor,
  }) async {
    const pageSize = CapabilityTagEvidencePort.pageSize;
    // Subject–actor blocks exclude evidence for third parties before paging.
    // A viewer–actor block redacts identity, not the event, even on self-view.
    final rows = await _database
        .customSelect(
          r'''
WITH page AS (
  SELECT id, created_at, source_type, observer_user_id, beacon_id
  FROM public.person_capability_event
  WHERE subject_user_id = $2 AND tag_slug = $3
    AND deleted_at IS NULL AND NOT is_negative
    AND ((source_type = 3 AND attribution = 'named'
          AND created_at <= now() - interval '24 hours'
          AND created_at >= now() - $6 * interval '1 second')
      OR (source_type IN (1, 4) AND created_at >= now() - $7 * interval '1 second'))
    AND ($1 = $2 OR NOT public.block_hides($2, observer_user_id))
    AND NOT EXISTS (
      SELECT 1 FROM public.person_capability_event
      WHERE observer_user_id = $1 AND subject_user_id = $2 AND tag_slug = $3
        AND is_negative AND deleted_at IS NULL
    )
    AND (observer_user_id = $1 OR NOT EXISTS (
      SELECT 1 FROM public.capability_routing_mute WHERE user_id = $2 AND tag_slug = $3
    ))
    AND ($4::text IS NULL OR (created_at, id) < ($4::text::timestamptz, $5))
  ORDER BY created_at DESC, id DESC LIMIT $8
)
SELECT p.id, p.created_at::text AS occurred_at, p.source_type,
       CASE WHEN p.observer_user_id = $1
              OR (NOT public.block_hides($1, p.observer_user_id)
                  AND public.person_are_mutually_visible($1, p.observer_user_id, ''))
            THEN p.observer_user_id END AS actor_id,
       p.beacon_id IS NULL OR b.id IS NOT NULL AS beacon_visible,
       b.id AS beacon_id, b.title
FROM page p
LEFT JOIN public.beacon b ON b.id = p.beacon_id AND public.beacon_can_read_content(b.id, $1)
ORDER BY p.created_at DESC, p.id DESC
''',
          variables: [
            Variable.withString(viewerId),
            Variable.withString(subjectId),
            Variable.withString(slug),
            Variable<String>(cursor?.occurredAt.toIso8601String()),
            Variable<String>(cursor?.id),
            Variable.withInt(kCapHalfLifeOutSeconds),
            Variable.withInt(kCapHalfLifeSeedSeconds),
            Variable.withInt(pageSize + 1),
          ],
        )
        .get();
    final events = <TagEvidenceEvent>[];
    for (final row in rows.take(pageSize)) {
      final kind = switch (row.read<int>('source_type')) {
        1 => TagEvidenceKind.forward,
        3 => TagEvidenceKind.outcomeConfirmation,
        4 => TagEvidenceKind.seed,
        final source => throw StateError('Unexpected evidence source: $source'),
      };
      final actor = row.readNullable<String>('actor_id');
      final own = actor == viewerId;
      events.add((
        kind: kind,
        actorUserId: actor,
        occurredAt: DateTime.parse(row.read<String>('occurred_at')).toUtc(),
        beacon: switch (row.readNullable<String>('beacon_id')) {
          final id? => (id: id, title: row.read<String>('title')),
          null => null,
        },
        beaconVisible: row.read<bool>('beacon_visible'),
        tier: kind == TagEvidenceKind.outcomeConfirmation
            ? (own ? ProjectionTier.ownOutcome : ProjectionTier.networkOutcome)
            : (own ? ProjectionTier.ownRouting : ProjectionTier.networkSeed),
      ));
    }
    return (
      events: events,
      nextCursor: rows.length > pageSize
          ? (
              occurredAt: events.last.occurredAt,
              id: rows[pageSize - 1].read<String>('id'),
            )
          : null,
    );
  }
}
