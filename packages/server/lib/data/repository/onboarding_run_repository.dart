import 'dart:convert';

import 'package:drift_postgres/drift_postgres.dart';

import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/port/onboarding_run_repository_port.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';

import '../database/tentura_db.dart';
import 'field_population_sql.dart';
import 'owner_graph_unit_of_work.dart';

final class OnboardingRunRepository implements OnboardingRunRepositoryPort {
  const OnboardingRunRepository(this._db);

  final TenturaDb _db;

  static const _run = r'owner_id = $1 AND run_digest = $2';

  @override
  Future<OnboardingRunClaim> claim(
    OwnerGraphScope scope, {
    required String ownerId,
    required String runDigest,
    required Iterable<String> itemDigests,
    required DateTime now,
    required Duration lease,
  }) async {
    requireOwnerGraphScope(_db, scope, ownerId);
    final key = _key(ownerId, runDigest);
    await _db.customUpdate(
      'INSERT INTO public.agent_onboarding_run (owner_id, run_digest) '
      r'VALUES ($1, $2) ON CONFLICT DO NOTHING',
      variables: key,
    );
    final run = await _db
        .customSelect(
          '''
SELECT revision, post_id, post_digest,
       CASE WHEN lease_until > \$3 THEN
         greatest(1, ceil(extract(epoch FROM lease_until - \$3)))::integer
       END AS busy
FROM public.agent_onboarding_run WHERE $_run
''',
          variables: [..._key(ownerId, runDigest), _timestamp(now)],
        )
        .getSingle();
    final revision = run.read<int>('revision');
    if (run.readNullable<int>('busy') case final seconds?) {
      return OnboardingRunBusy(revision, seconds);
    }
    final fence = await _db
        .customWriteReturning(
          r'UPDATE public.agent_onboarding_run SET lease_until = $3, '
          'lease_fence = lease_fence + 1, updated_at = clock_timestamp() '
          'WHERE $_run RETURNING lease_fence',
          variables: [..._key(ownerId, runDigest), _timestamp(now.add(lease))],
        )
        .then((rows) => rows.single.read<int>('lease_fence'));
    await _db.customUpdate(
      r'''
INSERT INTO public.agent_onboarding_item (owner_id, run_digest, item_digest)
SELECT $1, $2, unnest($3::text[]) ON CONFLICT DO NOTHING
''',
      variables: [...key, Variable(itemDigests.toList(), PgTypes.textArray)],
    );
    return OnboardingRunClaimed(await _snapshot(run, key, itemDigests), fence);
  }

  @override
  Future<OnboardingRunSnapshot> readSnapshot(
    String ownerId,
    String runDigest,
    Iterable<String> itemDigests,
  ) async {
    final key = _key(ownerId, runDigest);
    final run = await _db
        .customSelect(
          'SELECT revision, post_id, post_digest FROM public.agent_onboarding_run WHERE $_run',
          variables: key,
        )
        .getSingle();
    return _snapshot(run, key, itemDigests);
  }

  Future<OnboardingRunSnapshot> _snapshot(
    QueryRow run,
    List<Variable<Object>> key,
    Iterable<String> itemDigests,
  ) async {
    final rows = await _db
        .customSelect(
          '''
SELECT item_digest, person_id, invitation_digest,
       coalesce(to_jsonb(tag_ids), 'null')::text AS tag_ids, note_digest, arranged,
       anchor_x, anchor_y, report_digest, changed_revision
FROM public.agent_onboarding_item
WHERE $_run AND item_digest = ANY(\$3::text[])
''',
          variables: [
            ...key,
            Variable(itemDigests.toList(), PgTypes.textArray),
          ],
        )
        .get();
    return (
      revision: run.read<int>('revision'),
      postId: run.readNullable<String>('post_id'),
      postDigest: run.readNullable<String>('post_digest'),
      items: {
        for (final row in rows)
          row.read<String>('item_digest'): (
            personId: row.readNullable<String>('person_id'),
            invitationDigest: row.readNullable<String>('invitation_digest'),
            tagIds: switch (jsonDecode(row.read<String>('tag_ids'))) {
              final List<Object?> ids => ids.cast<String>(),
              _ => null,
            },
            noteDigest: row.readNullable<String>('note_digest'),
            arranged: row.read<bool>('arranged'),
            anchor: switch ((
              row.readNullable<double>('anchor_x'),
              row.readNullable<double>('anchor_y'),
            )) {
              (final double x, final double y) => (x: x, y: y),
              _ => null,
            },
            reportDigest: row.readNullable<String>('report_digest'),
            changedRevision: row.read<int>('changed_revision'),
          ),
      },
    );
  }

  @override
  Future<void> renew(
    OwnerGraphScope scope, {
    required String ownerId,
    required String runDigest,
    required int fence,
    required DateTime until,
  }) async {
    requireOwnerGraphScope(_db, scope, ownerId);
    final renewed = await _db.customUpdate(
      r'UPDATE public.agent_onboarding_run SET lease_until = $4 '
      'WHERE $_run AND lease_fence = \$3',
      variables: [
        ..._key(ownerId, runDigest),
        Variable.withInt(fence),
        _timestamp(until),
      ],
    );
    if (renewed == 0) throw const AgentOperationStaleFence();
  }

  @override
  Future<void> recordItem(
    OwnerGraphScope scope, {
    required String ownerId,
    required String runDigest,
    required String itemDigest,
    String? personId,
    String? invitationDigest,
    List<String>? tagIds,
    String? noteDigest,
  }) async {
    requireOwnerGraphScope(_db, scope, ownerId);
    await _db.customUpdate(
      '''
UPDATE public.agent_onboarding_item
SET person_id = coalesce(\$4, person_id),
    invitation_digest = coalesce(\$5, invitation_digest),
    tag_ids = coalesce(\$6::text[], tag_ids),
    note_digest = coalesce(\$7, note_digest)
WHERE $_run AND item_digest = \$3
''',
      variables: [
        ..._key(ownerId, runDigest),
        Variable.withString(itemDigest),
        Variable<String>(personId),
        Variable<String>(invitationDigest),
        Variable<List<String>>(tagIds, PgTypes.textArray),
        Variable<String>(noteDigest),
      ],
    );
  }

  @override
  Future<void> recordArranged(
    OwnerGraphScope scope, {
    required String ownerId,
    required String runDigest,
    required Map<String, OnboardingPoint?> anchors,
  }) async {
    requireOwnerGraphScope(_db, scope, ownerId);
    await _db.customUpdate(
      r'''
UPDATE public.agent_onboarding_item i
SET arranged = true, anchor_x = a.x, anchor_y = a.y
FROM jsonb_to_recordset($3::text::jsonb) AS a(item text, x float8, y float8)
WHERE i.owner_id = $1 AND i.run_digest = $2 AND i.item_digest = a.item
''',
      variables: [
        ..._key(ownerId, runDigest),
        Variable.withString(
          jsonEncode([
            for (final MapEntry(key: item, value: point) in anchors.entries)
              {'item': item, 'x': point?.x, 'y': point?.y},
          ]),
        ),
      ],
    );
  }

  @override
  Future<void> recordPost(
    OwnerGraphScope scope, {
    required String ownerId,
    required String runDigest,
    required String postId,
    required String postDigest,
  }) async {
    requireOwnerGraphScope(_db, scope, ownerId);
    await _db.customUpdate(
      r'UPDATE public.agent_onboarding_run SET post_id = $3, '
      'post_digest = \$4 WHERE $_run',
      variables: [
        ..._key(ownerId, runDigest),
        Variable.withString(postId),
        Variable.withString(postDigest),
      ],
    );
  }

  @override
  Future<OnboardingSettled> settle(
    OwnerGraphScope scope, {
    required String ownerId,
    required String runDigest,
    required Map<String, String> reportDigests,
  }) async {
    requireOwnerGraphScope(_db, scope, ownerId);
    final key = _key(ownerId, runDigest);
    final digests = reportDigests.keys.toList();
    final variables = [
      ...key,
      Variable(digests, PgTypes.textArray),
      Variable([for (final d in digests) reportDigests[d]!], PgTypes.textArray),
    ];
    final run = await _db
        .customWriteReturning(
          r'''
UPDATE public.agent_onboarding_run r
SET lease_until = NULL, updated_at = clock_timestamp(),
    revision = r.revision + CASE WHEN EXISTS (
      SELECT 1 FROM public.agent_onboarding_item i
      JOIN unnest($3::text[], $4::text[]) AS d(item, report)
        ON i.item_digest = d.item
      WHERE i.owner_id = r.owner_id AND i.run_digest = r.run_digest
        AND i.report_digest IS DISTINCT FROM d.report
    ) THEN 1 ELSE 0 END
WHERE r.owner_id = $1 AND r.run_digest = $2
RETURNING revision
''',
          variables: variables,
        )
        .then((rows) => rows.single.read<int>('revision'));
    final rows = await _db.customWriteReturning(
      r'''
UPDATE public.agent_onboarding_item i
SET changed_revision = CASE WHEN i.report_digest IS DISTINCT FROM d.report
      THEN $5 ELSE i.changed_revision END,
    report_digest = d.report
FROM unnest($3::text[], $4::text[]) AS d(item, report)
WHERE i.owner_id = $1 AND i.run_digest = $2 AND i.item_digest = d.item
RETURNING i.item_digest, i.changed_revision
''',
      variables: [...variables, Variable.withInt(run)],
    );
    return (
      revision: run,
      changedRevisions: {
        for (final row in rows)
          row.read<String>('item_digest'): row.read<int>('changed_revision'),
      },
    );
  }

  @override
  Future<void> release(
    OwnerGraphScope scope, {
    required String ownerId,
    required String runDigest,
    required int fence,
  }) async {
    requireOwnerGraphScope(_db, scope, ownerId);
    await _db.customUpdate(
      'UPDATE public.agent_onboarding_run SET lease_until = NULL '
      'WHERE $_run AND lease_fence = \$3',
      variables: [..._key(ownerId, runDigest), Variable.withInt(fence)],
    );
  }

  @override
  Future<OnboardingOwnerView> readOwnerView(
    String ownerId,
    Iterable<String> personIds,
  ) async {
    final ids = personIds.toSet().toList();
    final owner = Variable.withString(ownerId);
    final idList = Variable(ids, PgTypes.textArray);
    final phantoms = await _db
        .customSelect(
          r'''
SELECT p.id, p.merged_user_id, p.merged_at IS NOT NULL AS merged,
  EXISTS (
    SELECT 1 FROM public.invitation i
    JOIN public.phantom_merge_job j ON j.invitation_id = i.id
    WHERE i.phantom_id = p.id AND i.invited_id IS NOT NULL
      AND j.state = 'queued'
  ) AS joining,
  (SELECT i.id FROM public.invitation i
   WHERE i.phantom_id = p.id AND i.user_id = p.owner_id
     AND i.invited_id IS NULL
   ORDER BY i.created_at DESC LIMIT 1) AS live_code,
  (SELECT i.id FROM public.invitation i
   WHERE i.phantom_id = p.id AND i.user_id = p.owner_id
     AND i.invited_id IS NOT NULL
   ORDER BY i.updated_at DESC LIMIT 1) AS accepted_code
FROM public.phantom p
WHERE p.owner_id = $1 AND p.id = ANY($2::text[])
''',
          variables: [owner, idList],
        )
        .get();
    final accounts = await _db
        .customSelect(
          '''
WITH $fieldPopulationCtesSql
SELECT u.id FROM population p JOIN public."user" u ON u.id = p.id
WHERE u.id = ANY(\$3::text[]) AND u.id <> \$1
  AND NOT public.block_hides(\$1, u.id)
''',
          variables: [
            owner,
            Variable.withString(kConstellationContext),
            idList,
          ],
        )
        .get();
    final notes = await _db
        .customSelect(
          r'''
SELECT coalesce(subject_phantom_id, subject_user_id) AS subject, body
FROM public.person_note
WHERE owner_id = $1
  AND (subject_phantom_id = ANY($2::text[]) OR subject_user_id = ANY($2::text[]))
''',
          variables: [owner, idList],
        )
        .get();
    final members = await _db
        .customSelect(
          r'''
SELECT person_id AS id, tag_id FROM public.person_tag_member
WHERE owner_id = $1 AND person_id = ANY($2::text[])
UNION ALL
SELECT phantom_id, tag_id FROM public.phantom_tag_member
WHERE owner_id = $1 AND phantom_id = ANY($2::text[])
''',
          variables: [owner, idList],
        )
        .get();
    final anchors = await _db
        .customSelect(
          r'''
SELECT target_id, x_units, y_units FROM public.constellation_anchor
WHERE viewer_id = $1 AND tombstone_at IS NULL AND target_id = ANY($2::text[])
''',
          variables: [owner, idList],
        )
        .get();
    final memberships = <String, Set<String>>{};
    for (final row in members) {
      (memberships[row.read<String>('id')] ??= {}).add(
        row.read<String>('tag_id'),
      );
    }
    return (
      phantoms: {
        for (final row in phantoms)
          row.read<String>('id'): (
            mergedUserId: row.readNullable<String>('merged_user_id'),
            merged: row.read<bool>('merged'),
            joining: row.read<bool>('joining'),
            liveCode: row.readNullable<String>('live_code'),
            acceptedCode: row.readNullable<String>('accepted_code'),
          ),
      },
      accounts: {for (final row in accounts) row.read<String>('id')},
      notes: {
        for (final row in notes)
          row.read<String>('subject'): row.read<String>('body'),
      },
      memberships: memberships,
      anchors: {
        for (final row in anchors)
          row.read<String>('target_id'): (
            x: row.read<double>('x_units'),
            y: row.read<double>('y_units'),
          ),
      },
    );
  }

  @override
  Future<({String body, bool published})?> readPost(
    String ownerId,
    String postId,
  ) async {
    final row = await _db
        .customSelect(
          r'''
SELECT coalesce(description, '') AS body,
       post_root_message_id IS NOT NULL AS published
FROM public.beacon WHERE id = $1 AND user_id = $2
''',
          variables: [
            Variable.withString(postId),
            Variable.withString(ownerId),
          ],
        )
        .getSingleOrNull();
    return row == null
        ? null
        : (
            body: row.read<String>('body'),
            published: row.read<bool>('published'),
          );
  }

  static List<Variable<Object>> _key(String ownerId, String runDigest) => [
    Variable.withString(ownerId),
    Variable.withString(runDigest),
  ];

  static Variable<PgDateTime> _timestamp(DateTime value) =>
      Variable(PgDateTime(value), PgTypes.timestampWithTimezone);
}
