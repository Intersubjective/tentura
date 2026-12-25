import 'package:drift_postgres/drift_postgres.dart' show PgTypes;
import 'package:injectable/injectable.dart';
import 'package:postgres/postgres.dart' show ServerException, Type, TypedValue;
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/contact_import_limits.dart';

import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/entity/phantom_invite.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';
import 'package:tentura_server/domain/port/phantom_repository_port.dart';
import 'package:tentura_server/domain/util/contact_match_key_ring.dart';
import 'package:tentura_server/env.dart';

import '../database/contact_match_storage.dart';
import '../database/tentura_db.dart';
import 'constellation_viewer_tx.dart';
import 'owner_graph_unit_of_work.dart';
import 'postgres_effective_limits_service.dart';
import 'shared_phantom_sql.dart';

@LazySingleton(as: PhantomRepositoryPort)
final class PhantomRepository implements PhantomRepositoryPort {
  PhantomRepository(this._database, Env env)
    : _contactKeys = env.contactMatchKeyRing;

  final TenturaDb _database;
  final ContactMatchKeyRing _contactKeys;

  @override
  Future<String?> findForeignOwner(String viewerId, String id) async =>
      (await _readSharedEntry(viewerId, id))?.read<String>('owner_id');

  @override
  Future<String?> readSharedName(
    OwnerGraphScope scope, {
    required String viewerId,
    required String sourceOwnerId,
    required String id,
  }) async {
    requireOwnerGraphScope(_database, scope, viewerId);
    requireOwnerGraphScope(_database, scope, sourceOwnerId);
    await _database.customStatement(
      r'SELECT public.user_block_pair_lock($1, $2)',
      [viewerId, sourceOwnerId],
    );
    final entry = await _readSharedEntry(viewerId, id);
    if (entry?.read<String>('owner_id') != sourceOwnerId) return null;
    return entry?.read<String>('display_name');
  }

  Future<QueryRow?> _readSharedEntry(String viewerId, String id) => _database
      .customSelect(
        r'''
SELECT p.owner_id, p.display_name FROM public.phantom p
WHERE p.id = $2 AND
'''
        '${visibleSharedPhantomPredicateSql()}',
        variables: [
          Variable.withString(viewerId),
          Variable.withString(id),
          Variable.withString(kConstellationContext),
        ],
      )
      .getSingleOrNull();

  @override
  Future<void> hideSharedEntry(
    OwnerGraphScope scope,
    String viewerId,
    String id,
  ) {
    requireOwnerGraphScope(_database, scope, viewerId);
    return _database.customStatement(
      r'''
INSERT INTO public.phantom_viewer_hide (viewer_id, phantom_id)
VALUES ($1, $2)
ON CONFLICT (viewer_id, phantom_id) DO NOTHING
''',
      [viewerId, id],
    );
  }

  @override
  Future<bool> unhideSharedEntry(
    OwnerGraphScope scope,
    String viewerId,
    String id,
  ) async {
    requireOwnerGraphScope(_database, scope, viewerId);
    final count = await _database.customUpdate(
      r'''
DELETE FROM public.phantom_viewer_hide
WHERE viewer_id = $1 AND phantom_id = $2
''',
      variables: [Variable.withString(viewerId), Variable.withString(id)],
    );
    return count != 0;
  }

  @override
  Future<List<({String id, String displayName, String ownerDisplayName})>>
  hiddenSharedEntries(String viewerId) => _database
      .customSelect(
        r'''
SELECT p.id, p.display_name, u.display_name AS owner_display_name
FROM public.phantom_viewer_hide h
JOIN public.phantom p ON p.id = h.phantom_id
JOIN public."user" u ON u.id = p.owner_id
WHERE h.viewer_id = $1
  AND p.owner_id <> $1
  AND p.merged_at IS NULL
  AND p.merged_user_id IS NULL
'''
        'AND $sharedPhantomsEnabledSql '
        'ORDER BY p.display_name, p.id',
        variables: [Variable.withString(viewerId)],
      )
      .map(
        (row) => (
          id: row.read<String>('id'),
          displayName: row.read<String>('display_name'),
          ownerDisplayName: row.read<String>('owner_display_name'),
        ),
      )
      .get();

  @override
  Future<String?> findActiveCopy(
    OwnerGraphScope scope,
    String viewerId,
    String sourceId,
  ) async {
    requireOwnerGraphScope(_database, scope, viewerId);
    final row = await _database
        .customSelect(
          r'''
SELECT p.id FROM public.phantom_shared_copy c
JOIN public.phantom p ON p.id = c.copy_id AND p.owner_id = c.viewer_id
WHERE c.viewer_id = $1 AND c.source_id = $2
  AND p.merged_at IS NULL AND p.merged_user_id IS NULL
''',
          variables: [
            Variable.withString(viewerId),
            Variable.withString(sourceId),
          ],
        )
        .getSingleOrNull();
    return row?.read<String>('id');
  }

  @override
  Future<void> rememberCopy(
    OwnerGraphScope scope,
    String viewerId,
    String sourceId,
    String copyId,
  ) {
    requireOwnerGraphScope(_database, scope, viewerId);
    return _database.customStatement(
      r'''
INSERT INTO public.phantom_shared_copy (viewer_id, source_id, copy_id)
VALUES ($1, $2, $3)
ON CONFLICT (viewer_id, source_id) DO UPDATE SET copy_id = EXCLUDED.copy_id
''',
      [viewerId, sourceId, copyId],
    );
  }

  @override
  Future<void> recordRemovalRequest(
    OwnerGraphScope scope,
    String askerId,
    String id, {
    required int limit,
  }) async {
    requireOwnerGraphScope(_database, scope, askerId);
    final request = await _database.customWriteReturning(
      r'''
INSERT INTO public.phantom_removal_request (asker_id, phantom_id)
VALUES ($1, $2)
ON CONFLICT (phantom_id, asker_id) DO NOTHING
RETURNING phantom_id
''',
      variables: [Variable.withString(askerId), Variable.withString(id)],
    );
    if (request.isEmpty) return;

    final quota = await _database.customWriteReturning(
      r'''
INSERT INTO public.phantom_removal_request_quota AS q
  (asker_id, window_start, request_count)
VALUES ($1, statement_timestamp(), 1)
ON CONFLICT (asker_id) DO UPDATE
SET window_start = CASE
      WHEN q.window_start <= EXCLUDED.window_start - interval '24 hours'
      THEN EXCLUDED.window_start ELSE q.window_start END,
    request_count = CASE
      WHEN q.window_start <= EXCLUDED.window_start - interval '24 hours'
      THEN 1 ELSE q.request_count + 1 END
WHERE q.request_count < $2
   OR q.window_start <= EXCLUDED.window_start - interval '24 hours'
RETURNING request_count
''',
      variables: [Variable.withString(askerId), Variable.withInt(limit)],
    );
    if (quota.isEmpty) throw const RateLimitedException();
  }

  @override
  Future<int> countActive(OwnerGraphScope scope, String ownerId) async {
    requireOwnerGraphScope(_database, scope, ownerId);
    final row = await _database
        .customSelect(
          r'''
SELECT count(*)::int AS total
FROM public.phantom WHERE owner_id = $1 AND merged_at IS NULL
''',
          variables: [Variable.withString(ownerId)],
        )
        .getSingle();
    return row.read<int>('total');
  }

  @override
  Future<int> activePhantomCap(OwnerGraphScope scope, String ownerId) async {
    requireOwnerGraphScope(_database, scope, ownerId);
    final limits = await PostgresEffectiveLimitsService(
      _database,
    ).forOwner(ownerId);
    return limits.activePhantomCap;
  }

  @override
  Future<void> insert(
    OwnerGraphScope scope, {
    required String ownerId,
    required String id,
    required String name,
    required String? emoji,
    ConstellationAnchorPosition? position,
  }) async {
    requireOwnerGraphScope(_database, scope, ownerId);
    await _writeDisplayName(
      () => _database.customStatement(
        r'''
INSERT INTO public.phantom (id, owner_id, display_name, emoji)
VALUES ($1, $2, $3, $4)
''',
        [id, ownerId, name, emoji],
      ),
    );
    await _database.customStatement(
      r'''
INSERT INTO public.person_field_first_seen_init (viewer_id, backfill_pending)
VALUES ($1, true) ON CONFLICT (viewer_id) DO NOTHING
''',
      [ownerId],
    );
    if (position != null) {
      await placeAnchorInOwnerScope(
        _database,
        scope: scope,
        viewerId: ownerId,
        target: ConstellationAnchorPhantomTarget(id),
        position: position,
        additionalWatermarkTargets: const {},
      );
    }
  }

  @override
  Future<({String name, String? emoji})?> lockOwnedProfile(
    OwnerGraphScope scope,
    String ownerId,
    String id,
  ) async {
    requireOwnerGraphScope(_database, scope, ownerId);
    final row = await _database
        .customSelect(
          r'SELECT display_name, emoji FROM public.phantom WHERE id = $1 AND owner_id = $2 FOR UPDATE',
          variables: [Variable.withString(id), Variable.withString(ownerId)],
        )
        .getSingleOrNull();
    if (row == null) return null;
    return (
      name: row.read<String>('display_name'),
      emoji: row.readNullable<String>('emoji'),
    );
  }

  @override
  Future<String?> findImportedPerson(
    OwnerGraphScope scope,
    String ownerId,
    List<String> normalizedEmails, {
    String? phantomId,
  }) async {
    requireOwnerGraphScope(_database, scope, ownerId);
    final hashes = [
      for (final email in normalizedEmails)
        ..._contactKeys.candidateHashesForNormalizedEmail(
          email,
          _contactKeys.versions,
        ),
    ];
    final match = await _database
        .customSelect(
          '''
SELECT p.id
$phantomEmailMatchRowsSql
JOIN public.phantom p ON p.id = contact.phantom_id
WHERE p.owner_id = \$3 AND ${phantomId == null ? 'p.merged_at IS NULL' : r'p.id = $4'}
ORDER BY p.id LIMIT 1
''',
          variables: [
            for (final parameter in emailMatchParameters(hashes))
              Variable(parameter),
            Variable.withString(ownerId),
            if (phantomId != null) Variable.withString(phantomId),
          ],
        )
        .getSingleOrNull();
    return match?.read<String>('id');
  }

  @override
  Future<List<ImportedPerson>> findImportMatches(
    OwnerGraphScope scope,
    String ownerId,
    Set<String> keyDigests,
    Set<String> emails,
  ) async {
    requireOwnerGraphScope(_database, scope, ownerId);
    // Use the same versioned hashes as findImportedPerson, including contacts
    // whose owner chose not to retain the plaintext address.
    final candidates = {
      for (final email in emails)
        for (final hash in _contactKeys.candidateHashesForNormalizedEmail(
          email,
          _contactKeys.versions,
        ))
          hash: email,
    };
    final addresses = {
      for (final entry in candidates.entries)
        entry.key.digest.toString(): entry.value,
    };
    final rows = await _database
        .customSelect(
          '''
WITH matched AS (
  SELECT contact.phantom_id
  $phantomEmailMatchRowsSql
  UNION
  SELECT phantom_id FROM public.phantom_client_key
  WHERE owner_id = \$3 AND key_digest = ANY(\$4::text[])
)
SELECT p.id, k.key_digest, encode(c.match_hmac, 'hex') AS digest
FROM matched m JOIN public.phantom p ON p.id = m.phantom_id
LEFT JOIN public.phantom_client_key k ON k.phantom_id = p.id
LEFT JOIN public.phantom_contact_point c ON c.phantom_id = p.id AND c.kind = 'email'
WHERE p.owner_id = \$3
  AND (p.merged_at IS NULL OR k.key_digest = ANY(\$4::text[]))
ORDER BY p.id
''',
          variables: [
            for (final parameter in emailMatchParameters(
              candidates.keys.toList(),
            ))
              Variable(parameter),
            Variable.withString(ownerId),
            Variable(TypedValue(Type.textArray, keyDigests.toList())),
          ],
        )
        .get();
    final people = <String, ImportedPerson>{};
    for (final row in rows) {
      final id = row.read<String>('id');
      final person = people.putIfAbsent(
        id,
        () => (
          id: id,
          keyDigest: row.readNullable<String>('key_digest'),
          emails: <String?>{},
        ),
      );
      if (row.readNullable<String>('digest') case final digest?) {
        person.emails.add(addresses[digest]);
      }
    }
    return people.values.toList();
  }

  @override
  Future<void> bindImportKey(
    OwnerGraphScope scope,
    String ownerId,
    String id,
    String keyDigest,
  ) async {
    requireOwnerGraphScope(_database, scope, ownerId);
    try {
      await _database.customStatement(
        r'''
INSERT INTO public.phantom_client_key (owner_id, phantom_id, key_digest)
VALUES ($1, $2, $3)
''',
        [ownerId, id, keyDigest],
      );
    } on ServerException catch (error) {
      if (error.code == '23505') {
        throw const IdWrongException(description: 'Client key already in use');
      }
      rethrow;
    }
  }

  @override
  Future<void> saveImportedContactPoints(
    OwnerGraphScope scope, {
    required String ownerId,
    required String id,
    required ({String normalized, bool keep})? email,
    required String? keptPhone,
  }) async {
    requireOwnerGraphScope(_database, scope, ownerId);
    if (email != null) {
      final hash = _contactKeys.hashNormalizedEmailForWrite(email.normalized);
      final keptEmail = email.keep ? email.normalized : null;
      await _database.customStatement(
        r'''
INSERT INTO public.phantom_contact_point
  (phantom_id, kind, value, match_hmac, hmac_key_version)
SELECT id, 'email', $3, $4, $5
FROM public.phantom WHERE id = $1 AND owner_id = $2
''',
        [
          id,
          ownerId,
          keptEmail,
          Uint8List.fromList(hash.digest.bytes),
          hash.version,
        ],
      );
    }
    if (keptPhone != null) {
      await _database.customStatement(
        r'''
INSERT INTO public.phantom_contact_point (phantom_id, kind, value)
SELECT id, 'phone', $3 FROM public.phantom WHERE id = $1 AND owner_id = $2
''',
        [id, ownerId, keptPhone],
      );
    }
  }

  @override
  Future<void> deleteExpiredImportChunks(
    OwnerGraphScope scope,
    String ownerId,
  ) async {
    requireOwnerGraphScope(_database, scope, ownerId);
    await _deleteExpiredImportChunks(ownerId: ownerId);
  }

  @override
  Future<void> sweepExpiredImportChunks() => _deleteExpiredImportChunks();

  Future<void> _deleteExpiredImportChunks({String? ownerId}) =>
      _database.customStatement(
        r'''
DELETE FROM public.phantom_import_chunk
WHERE created_at <= now() - make_interval(secs => $1)
'''
        '${ownerId == null ? '' : r'AND owner_id = $2'}',
        [kContactImportReplayLifetime.inSeconds, ?ownerId],
      );

  @override
  Future<PhantomImportProgress?> findImportedChunk(
    OwnerGraphScope scope,
    String ownerId,
    PhantomImportKey key,
    int chunkIndex,
  ) async {
    requireOwnerGraphScope(_database, scope, ownerId);
    final row = await _database
        .customSelect(
          r'''
SELECT first.created_at, chunk.created_ids, chunk.existing_ids, chunk.match_results,
  chunk.checked_email_counts, chunk.checked_email_masks,
  first.payload_digest IS NOT DISTINCT FROM $4 AS same_payload,
  NOT EXISTS (
    SELECT 1
    FROM public.phantom_import_chunk AS saved
    CROSS JOIN LATERAL unnest(saved.created_ids || array_remove(saved.existing_ids, NULL)) AS ids(id)
    LEFT JOIN public.phantom AS person
      ON person.id = ids.id AND person.owner_id = saved.owner_id
      AND person.merged_at IS NULL
    WHERE saved.owner_id = $1 AND saved.client_op_id = $2 AND person.id IS NULL
  ) AS all_live
FROM public.phantom_import_chunk AS first
LEFT JOIN public.phantom_import_chunk AS chunk
  ON chunk.owner_id = first.owner_id AND chunk.client_op_id = first.client_op_id
  AND chunk.chunk_index = $3
WHERE first.owner_id = $1 AND first.client_op_id = $2 AND first.chunk_index = 0
FOR KEY SHARE OF first
''',
          variables: [
            Variable.withString(ownerId),
            Variable.withString(key.id),
            Variable.withInt(chunkIndex),
            Variable.withString(key.digest),
          ],
        )
        .getSingleOrNull();
    if (row == null) return null;
    if (!row.read<bool>('same_payload') || !row.read<bool>('all_live')) {
      throw phantomImportReplayRejected;
    }
    final chunk = switch ((
      row.data['created_ids'],
      row.data['existing_ids'],
      row.data['match_results'],
      row.data['checked_email_counts'],
      row.data['checked_email_masks'],
    )) {
      (null, null, null, null, null) => null,
      (
        final List<String> ids,
        final List<String?> existingIds,
        final List<bool?>? matches,
        final List<int>? checkedEmailCounts,
        final List<int>? checkedEmailMasks,
      ) =>
        (
          existing: {
            for (final (index, id) in existingIds.indexed) index: ?id,
          },
          created: [
            for (final (index, id) in ids.indexed)
              (
                id: id,
                alreadyOnTentura: matches?[index],
                checkedEmailCount: checkedEmailCounts?[index],
                checkedEmailMask: checkedEmailMasks?[index],
              ),
          ],
        ),
      _ => throw StateError('Invalid saved contact import result'),
    };
    return (
      startedAt: row
          .readWithType(PgTypes.timestampWithTimezone, 'created_at')
          .dateTime,
      chunk: chunk,
    );
  }

  @override
  Future<void> recordImportedChunk(
    OwnerGraphScope scope,
    String ownerId,
    PhantomImportKey key,
    int chunkIndex,
    DateTime startedAt,
    PhantomImportChunk chunk,
  ) async {
    final (:created, :existing) = chunk;
    requireOwnerGraphScope(_database, scope, ownerId);
    await _database.customStatement(
      r'''
INSERT INTO public.phantom_import_chunk
  (owner_id, client_op_id, chunk_index, created_ids, match_results,
   checked_email_counts, checked_email_masks, payload_digest, created_at, existing_ids)
VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
''',
      [
        ownerId,
        key.id,
        chunkIndex,
        TypedValue(Type.textArray, [for (final row in created) row.id]),
        TypedValue<List<bool?>>(
          Type.booleanArray,
          [for (final row in created) row.alreadyOnTentura],
        ),
        TypedValue(Type.integerArray, [
          for (final row in created) row.checkedEmailCount,
        ]),
        TypedValue(Type.integerArray, [
          for (final row in created) row.checkedEmailMask,
        ]),
        key.digest,
        TypedValue(Type.timestampTz, startedAt),
        TypedValue<List<String?>>(Type.textArray, [
          if (existing.isNotEmpty)
            for (var i = 0; i <= existing.keys.last; i++) existing[i],
        ]),
      ],
    );
  }

  @override
  Future<List<String>?> capabilityLabels(String ownerId, String id) async {
    final row = await _database
        .customSelect(
          r'''
SELECT ARRAY(
  SELECT tag_slug FROM public.phantom_capability_label
  WHERE phantom_id = p.id AND owner_id = p.owner_id ORDER BY tag_slug
) AS slugs
FROM public.phantom p WHERE p.id = $1 AND p.owner_id = $2
''',
          variables: [Variable.withString(id), Variable.withString(ownerId)],
        )
        .getSingleOrNull();
    return row?.readWithType<List<String>>(PgTypes.textArray, 'slugs');
  }

  @override
  Future<bool> replaceCapabilityLabels(
    OwnerGraphScope scope, {
    required String ownerId,
    required String id,
    required List<String> slugs,
  }) async {
    requireOwnerGraphScope(_database, scope, ownerId);
    // Keep existing rows (including created_at) on retries and overlapping sets.
    final rows = await _database.customWriteReturning(
      r'''
WITH owned AS (
  SELECT id, owner_id FROM public.phantom WHERE id = $1 AND owner_id = $2 FOR UPDATE
), removed AS (
  DELETE FROM public.phantom_capability_label l USING owned p
  WHERE l.phantom_id = p.id AND NOT (l.tag_slug = ANY($3::text[]))
), added AS (
  INSERT INTO public.phantom_capability_label (owner_id, phantom_id, tag_slug)
  SELECT owner_id, id, unnest($3::text[]) FROM owned
  ON CONFLICT (phantom_id, tag_slug) DO NOTHING
)
SELECT id FROM owned
''',
      variables: [
        Variable.withString(id),
        Variable.withString(ownerId),
        Variable(slugs, PgTypes.textArray),
      ],
    );
    return rows.isNotEmpty;
  }

  @override
  Future<bool> update(
    OwnerGraphScope scope, {
    required String ownerId,
    required String id,
    required String name,
    required String? emoji,
  }) async {
    requireOwnerGraphScope(_database, scope, ownerId);
    final rows = await _writeDisplayName(
      () => _database.customWriteReturning(
        r'''
WITH owned AS (
  SELECT id FROM public.phantom WHERE id = $1 AND owner_id = $2 FOR UPDATE
), changed AS (
  UPDATE public.phantom
  SET display_name = $3, emoji = $4, updated_at = now(), revision = revision + 1
  WHERE id IN (SELECT id FROM owned)
    AND (display_name, emoji) IS DISTINCT FROM ($3, $4)
  RETURNING id
), renamed_invites AS (
  UPDATE public.invitation
  SET addressee_name = $3
  WHERE user_id = $2 AND phantom_id IN (SELECT id FROM changed)
    AND addressee_name IS DISTINCT FROM $3
)
SELECT id FROM owned
''',
        variables: [
          Variable.withString(id),
          Variable.withString(ownerId),
          Variable.withString(name),
          Variable<String>(emoji),
        ],
      ),
    );
    return rows.isNotEmpty;
  }

  Future<T> _writeDisplayName<T>(Future<T> Function() write) async {
    try {
      return await write();
    } on ServerException catch (error) {
      if (error.code == '23514' &&
          error.schemaName == 'public' &&
          error.tableName == 'phantom' &&
          error.constraintName == 'phantom_display_name_check') {
        throw const IdWrongException.contactNameLength();
      }
      rethrow;
    }
  }

  @override
  Future<String?> lockInvitesAndFindJoiningName(
    OwnerGraphScope scope, {
    required String ownerId,
    required String id,
  }) async {
    if (!await _lockInvites(scope, ownerId, [id])) return null;
    return findJoiningName(ownerId: ownerId, id: id);
  }

  // Always check for a queued claim in a second statement: an accept that
  // committed during a lock wait wasn't visible in the locking snapshot.
  Future<bool> _lockInvites(
    OwnerGraphScope scope,
    String ownerId,
    List<String> ids,
  ) async {
    requireOwnerGraphScope(_database, scope, ownerId);
    final invites = await _database
        .customSelect(
          r'''
SELECT i.id
FROM public.invitation i
JOIN public.phantom p ON p.id = i.phantom_id
WHERE p.id = ANY($1::text[]) AND p.owner_id = $2
ORDER BY i.id
FOR UPDATE OF i
''',
          variables: [
            Variable(ids, PgTypes.textArray),
            Variable.withString(ownerId),
          ],
        )
        .get();
    return invites.isNotEmpty;
  }

  static const _joining = '''
EXISTS (
  SELECT 1 FROM public.invitation i
  JOIN public.phantom_merge_job j ON j.invitation_id = i.id
  WHERE i.phantom_id = p.id AND i.invited_id IS NOT NULL AND j.state = 'queued'
)''';

  @override
  Future<String?> findJoiningName({
    required String ownerId,
    required String id,
  }) async {
    final joining = await _database
        .customSelect(
          '''
SELECT p.display_name FROM public.phantom p
WHERE p.id = \$1 AND p.owner_id = \$2 AND $_joining
''',
          variables: [Variable.withString(id), Variable.withString(ownerId)],
        )
        .getSingleOrNull();
    return joining?.read<String>('display_name');
  }

  static const _liveInvite = '''
LEFT JOIN public.invitation i
  ON i.phantom_id = p.id AND i.user_id = p.owner_id AND i.invited_id IS NULL''';

  @override
  Future<List<PhantomInvite>> ensureInvites(
    OwnerGraphScope scope, {
    required String ownerId,
    required List<String> ids,
    required String? requestId,
    required bool createMissing,
  }) async {
    await _lockInvites(scope, ownerId, ids);
    final people = await _database
        .customSelect(
          '''
SELECT p.id, p.display_name, p.merged_at IS NOT NULL AS merged,
       $_joining AS joining, i.id AS invitation_id, share.*
FROM public.phantom p
$_liveInvite
LEFT JOIN LATERAL (
  SELECT b.id AS request_id, b.title, b.user_id AS author_id, u.display_name AS author
  FROM public.phantom_pending_forward f
  JOIN public.beacon b ON b.id = f.beacon_id
  JOIN public."user" u ON u.id = b.user_id
  WHERE f.phantom_id = p.id AND f.sender_id = p.owner_id AND f.state = 'pending'
    AND (\$3::text IS NULL OR f.beacon_id = \$3)
  ORDER BY f.created_at DESC, f.id DESC LIMIT 1
) share ON true
WHERE p.id = ANY(\$1::text[]) AND p.owner_id = \$2
''',
          variables: [
            Variable(ids, PgTypes.textArray),
            Variable.withString(ownerId),
            Variable<String>(requestId),
          ],
        )
        .get();
    final byId = {
      for (final person in people) person.read<String>('id'): person,
    };
    final result = <PhantomInvite>[];
    for (final id in ids) {
      final person = byId[id];
      if (person == null) {
        result.add(PhantomInvite.skipped(id, PhantomInviteSkip.notFound));
      } else if (person.read<bool>('merged')) {
        result.add(PhantomInvite.skipped(id, PhantomInviteSkip.merged));
      } else if (person.read<bool>('joining')) {
        result.add(PhantomInvite.skipped(id, PhantomInviteSkip.joining));
      } else {
        final live = person.readNullable<String>('invitation_id');
        if (live == null && !createMissing) {
          result.add(PhantomInvite.skipped(id, PhantomInviteSkip.notFound));
          continue;
        }
        final request = person.readNullable<String>('request_id');
        result.add(
          PhantomInvite.ready(
            id,
            live ??
                await _insertInvite(
                  ownerId,
                  id,
                  person.read<String>('display_name'),
                ),
            created: live == null,
            share: request == null
                ? null
                : (
                    id: request,
                    title: person.read<String>('title'),
                    authorId: person.read<String>('author_id'),
                    author: person.read<String>('author'),
                  ),
          ),
        );
      }
    }
    return result;
  }

  @override
  Future<String?> saveInvite(
    OwnerGraphScope scope, {
    required String ownerId,
    required String id,
    required bool rotate,
  }) async {
    requireOwnerGraphScope(_database, scope, ownerId);
    final person = await _database
        .customSelect(
          '''
SELECT p.display_name, i.id AS invitation_id
FROM public.phantom p
$_liveInvite
WHERE p.id = \$1 AND p.owner_id = \$2 AND p.merged_at IS NULL
''',
          variables: [Variable.withString(id), Variable.withString(ownerId)],
        )
        .getSingleOrNull();
    if (person == null) return null;

    final invitationId = person.readNullable<String>('invitation_id');
    if (rotate) {
      if (invitationId == null) return null;
      final deleted =
          await (_database.delete(_database.invitations)..where(
                (row) => row.id.equals(invitationId) & row.invitedId.isNull(),
              ))
              .go();
      if (deleted == 0) return null;
    } else if (invitationId != null) {
      return invitationId;
    }

    return _insertInvite(ownerId, id, person.read<String>('display_name'));
  }

  Future<String> _insertInvite(String ownerId, String id, String name) async {
    final invitation = await _database.managers.invitations.createReturning(
      (insert) => insert(
        userId: ownerId,
        phantomId: Value(id),
        addresseeName: Value(name),
      ),
    );
    return invitation.id;
  }

  @override
  Future<bool> delete(
    OwnerGraphScope scope, {
    required String ownerId,
    required String id,
  }) async {
    requireOwnerGraphScope(_database, scope, ownerId);
    final count = await _database.customUpdate(
      r'''
DELETE FROM public.phantom p
WHERE p.id = $1 AND p.owner_id = $2
  AND NOT EXISTS (
    SELECT 1 FROM public.invitation i
    WHERE i.phantom_id = p.id AND i.invited_id IS NOT NULL
  )
  AND NOT EXISTS (
    SELECT 1 FROM public.phantom_merge m
    WHERE m.phantom_id = p.id AND m.undone_at IS NULL
  )
''',
      variables: [Variable.withString(id), Variable.withString(ownerId)],
    );
    return count != 0;
  }

  /// Operator-only lookup. The email comparison uses every configured key.
  Stream<({String id, String ownerId})> eraseByEmail(String normalizedEmail) {
    final hashes = _contactKeys
        .candidateHashesForNormalizedEmail(
          normalizedEmail,
          _contactKeys.versions,
        )
        .toList();
    if (hashes.isEmpty) {
      throw StateError(
        '${ContactMatchKeyRing.envName} is required for email lookup.',
      );
    }
    return _eraseMatching(
      '''
EXISTS (
  SELECT 1
  $phantomEmailMatchRowsSql
  WHERE contact.phantom_id = p.id
)
''',
      [
        for (final parameter in emailMatchParameters(hashes))
          Variable(parameter),
      ],
    );
  }

  Stream<({String id, String ownerId})> eraseByName(
    String ownerId,
    String name,
  ) => _eraseMatching(
    r'p.display_name = $1',
    [Variable.withString(name)],
    ownerId: ownerId,
  );

  Stream<({String id, String ownerId})> _eraseMatching(
    String predicate,
    List<Variable> variables, {
    String? ownerId,
  }) async* {
    final owners = ownerId != null
        ? [ownerId]
        : await _database.withConnectionScope(
            () async {
              final rows = await _database
                  .customSelect(
                    'SELECT DISTINCT p.owner_id FROM public.phantom p WHERE $predicate',
                    variables: variables,
                  )
                  .get();
              return [for (final row in rows) row.read<String>('owner_id')];
            },
          );
    final OwnerGraphTransactionPort ownerGraph = OwnerGraphUnitOfWork(
      _database,
    );
    for (final owner in owners) {
      final deleted = await ownerGraph.run({owner}, owner, (scope) async {
        // Recheck the lookup after taking the owner lock. A display name or
        // contact point can change between finding an owner and locking it.
        final matches = await _database
            .customSelect(
              'SELECT p.id FROM public.phantom p WHERE $predicate '
              'AND p.owner_id = \$${variables.length + 1} ORDER BY p.id',
              variables: [...variables, Variable.withString(owner)],
            )
            .get();
        final ids = <String>[];
        for (final match in matches) {
          final id = match.read<String>('id');
          final joining = await lockInvitesAndFindJoiningName(
            scope,
            ownerId: owner,
            id: id,
          );
          if (joining == null && await delete(scope, ownerId: owner, id: id)) {
            ids.add(id);
          }
        }
        return ids;
      });
      for (final id in deleted) {
        yield (id: id, ownerId: owner);
      }
    }
  }

  @override
  Future<bool> dismissLinkHint(
    OwnerGraphScope scope, {
    required String ownerId,
    required String phantomId,
    required String userId,
  }) async {
    requireOwnerGraphScope(_database, scope, ownerId);
    final rows = await _database.customWriteReturning(
      r'''
WITH owned AS (
  SELECT id FROM public.phantom WHERE id = $1 AND owner_id = $2
), dismissed AS (
  INSERT INTO public.phantom_link_hint_dismissal (phantom_id, user_id)
  SELECT owned.id, u.id FROM owned JOIN public."user" u ON u.id = $3
  ON CONFLICT (phantom_id, user_id) DO NOTHING
)
SELECT id FROM owned
''',
      variables: [
        Variable.withString(phantomId),
        Variable.withString(ownerId),
        Variable.withString(userId),
      ],
    );
    return rows.isNotEmpty;
  }
}
