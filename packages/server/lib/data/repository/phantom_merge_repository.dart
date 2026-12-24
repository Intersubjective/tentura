import 'dart:convert';

import 'package:drift_postgres/drift_postgres.dart' show PgTypes;
import 'package:injectable/injectable.dart';
import 'package:postgres/postgres.dart' show Type, TypedValue;
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/consts/people_tag_consts.dart';
import 'package:tentura_server/domain/capability/capability_event_source.dart';
import 'package:tentura_server/domain/entity/leased_job_retry.dart';

import 'package:tentura_server/domain/port/constellation_anchor_repository_port.dart';
import 'package:tentura_server/domain/port/lock_step_hook.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';
import 'package:tentura_server/domain/port/phantom_merge_repository_port.dart';
import 'package:tentura_server/domain/port/phantom_repository_port.dart';
import 'package:tentura_server/domain/port/user_contact_repository_port.dart';
import 'package:tentura_server/domain/port/user_repository_port.dart';
import 'package:tentura_server/domain/use_case/attention_intent_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../database/tentura_db.dart' hide ConstellationAnchor;
import 'attention_dispatch_repository.dart';
import 'capability_evidence_repository.dart';
import 'constellation_viewer_tx.dart';
import 'field_population_sql.dart';
import 'owner_graph_unit_of_work.dart';
import 'people_tag_capacity.dart';
import 'phantom_tag_transfer.dart';
import 'post_lock_repository.dart';
import 'statement_review_delivery_repository.dart';

// Separate keys and lifetimes, but identical claim, fencing and retry rules.
enum _Queue {
  invitations('public.phantom_merge_job', 'id'),
  labels('public.phantom_merge_label_job', 'merge_id');

  const _Queue(this.table, this.key);
  final String table;
  final String key;
}

extension on PhantomMergeJobLease {
  _Queue get queue => invitation == null ? _Queue.labels : _Queue.invitations;

  String get claimed =>
      '${queue.key}'
      r" = $1 AND lease_owner = $2 AND attempts = $3 AND state = 'queued'";
}

typedef _PinUndo = ({
  ConstellationAnchorPosition phantomPosition,
  ConstellationAnchorPosition? previousPersonPosition,
  int personWatermark,
});

@LazySingleton(as: PhantomMergeRepositoryPort)
final class PhantomMergeRepository implements PhantomMergeRepositoryPort {
  const PhantomMergeRepository(
    this._database,
    this._anchors,
    this._contacts,
    this._attention,
    this._lockStepHook,
    this._users,
    this._attentionIntents,
    this._phantoms,
  );

  final TenturaDb _database;
  final ScopedConstellationAnchorRepositoryPort _anchors;
  final UserContactRepositoryPort _contacts;
  final AttentionDispatchRepository _attention;
  final LockStepHook _lockStepHook;
  final UserRepositoryPort _users;
  final AttentionIntentCase _attentionIntents;
  final PhantomRepositoryPort _phantoms;

  @override
  Future<bool> lockOwnerParent(OwnerGraphScope scope, String ownerId) {
    requireOwnerGraphScope(_database, scope, ownerId);
    return _lockAccountParent(ownerId);
  }

  @override
  Future<({String displayName, bool active})?> lockEntry(
    OwnerGraphScope scope,
    PhantomMergeTarget target,
  ) async {
    requireOwnerGraphScope(_database, scope, target.ownerId);
    final row = await _database
        .customSelect(
          r'''
SELECT display_name, merged_at IS NULL AS active FROM public.phantom
WHERE owner_id = $1 AND id = $2
FOR UPDATE
''',
          variables: [
            Variable.withString(target.ownerId),
            Variable.withString(target.phantomId),
          ],
        )
        .getSingleOrNull();
    return row == null
        ? null
        : (
            displayName: row.read<String>('display_name'),
            active: row.read<bool>('active'),
          );
  }

  @override
  Future<bool> isInFieldPopulation(
    OwnerGraphScope scope,
    PhantomMergeTarget target,
  ) async {
    final (:ownerId, :userId, phantomId: _) = target;
    requireOwnerGraphScope(_database, scope, ownerId);
    final row = await _database
        .customSelect(
          '''
WITH $fieldPopulationCtesSql
SELECT EXISTS (
  SELECT 1 FROM public."user" u
  WHERE u.id = \$3 AND NOT public.block_hides(\$1, u.id)
    AND u.id IN (SELECT id FROM population)
) AS eligible
''',
          variables: [
            Variable.withString(ownerId),
            Variable.withString(kConstellationContext),
            Variable.withString(userId),
          ],
        )
        .getSingle();
    return row.read<bool>('eligible');
  }

  @override
  Future<List<PhantomMergeJobLease>> claimJobs({
    required String leaseOwner,
    required DateTime now,
  }) async => [
    for (final queue in _Queue.values) ...await _claim(queue, leaseOwner, now),
  ];

  Future<List<PhantomMergeJobLease>> _claim(
    _Queue queue,
    String leaseOwner,
    DateTime now,
  ) async {
    final rows = await _database
        .customSelect(
          '''
WITH due AS (
  SELECT ${queue.key} AS job_id, attempts
  FROM ${queue.table}
  WHERE state = 'queued' AND next_attempt_at <= \$2::timestamptz
    AND (lease_until IS NULL OR lease_until <= \$2::timestamptz)
  ORDER BY next_attempt_at, created_at, ${queue.key}
  FOR UPDATE SKIP LOCKED
  LIMIT 32
)
UPDATE ${queue.table} AS job
SET lease_owner = \$1, lease_until = \$2::timestamptz + interval '2 minutes',
    attempts = LEAST(due.attempts + 1, \$3)
FROM due
WHERE job.${queue.key} = due.job_id
RETURNING job.*, due.attempts >= \$3 AS exhausted
''',
          variables: [
            Variable.withString(leaseOwner),
            Variable(TypedValue(Type.timestampTz, now.toUtc())),
            Variable.withInt(kLeasedJobMaxAttempts),
          ],
        )
        .get();
    return [
      for (final row in rows)
        (
          id: row.read<String>(queue.key),
          target: (
            ownerId: row.read<String>('owner_id'),
            phantomId: row.read<String>('phantom_id'),
            userId: row.read<String>('user_id'),
          ),
          invitation: queue == _Queue.invitations
              ? (
                  origin: PhantomMergeOrigin.fromCode(row.read<int>('origin')),
                  deferredConnectionInviteId:
                      row.read<bool>('connect_after_merge')
                      ? row.read<String>('invitation_id')
                      : null,
                )
              : null,
          leaseOwner: leaseOwner,
          attempts: row.read<int>('attempts'),
          exhausted: row.read<bool>('exhausted'),
        ),
    ];
  }

  List<Variable<Object>> _claimVariables(
    OwnerGraphScope scope,
    PhantomMergeJobLease job,
  ) {
    requireOwnerGraphScope(_database, scope, job.target.ownerId);
    return _leaseVariables(job);
  }

  List<Variable<Object>> _leaseVariables(PhantomMergeJobLease job) => [
    Variable.withString(job.id),
    Variable.withString(job.leaseOwner),
    Variable.withInt(job.attempts),
  ];

  @override
  Future<({T value})?> tryInOwnerScope<T>(
    PhantomMergeJobLease job,
    Future<T> Function(OwnerGraphScope scope) body,
  ) => OwnerGraphUnitOfWork(_database).tryRun(job.target.ownerId, body);

  @override
  Future<void> deferBusyJob(
    PhantomMergeJobLease job,
    DateTime retryAt, {
    required bool restoreAttempt,
  }) async {
    await _database.customUpdate(
      'UPDATE ${job.queue.table} '
      r'''
SET attempts = attempts - $4,
    next_attempt_at = $5,
    lease_owner = NULL,
    lease_until = NULL
WHERE '''
      '${job.claimed}',
      variables: [
        ..._leaseVariables(job),
        Variable.withInt(restoreAttempt && !job.exhausted ? 1 : 0),
        Variable(TypedValue(Type.timestampTz, retryAt.toUtc())),
      ],
      updateKind: UpdateKind.update,
    );
  }

  @override
  Future<bool> lockClaim(
    OwnerGraphScope scope,
    PhantomMergeJobLease job,
  ) async {
    final variables = _claimVariables(scope, job);
    // Erasure locks the account before cascading to the job. Match that order
    // so a worker waiting on the account never holds the job row.
    if (!await _lockAccountParent(job.target.userId)) return false;
    final row = await _database
        .customSelect(
          'SELECT 1 FROM ${job.queue.table} WHERE ${job.claimed} FOR UPDATE',
          variables: variables,
        )
        .getSingleOrNull();
    return row != null;
  }

  Future<bool> _lockAccountParent(String userId) async {
    final account = await _database
        .customSelect(
          r'SELECT id FROM public."user" WHERE id = $1 FOR KEY SHARE',
          variables: [Variable.withString(userId)],
        )
        .getSingleOrNull();
    return account != null;
  }

  @override
  Future<void> copyLabels(
    OwnerGraphScope scope,
    PhantomMergeTarget target, {
    required String mergeId,
  }) async {
    final (:ownerId, :phantomId, :userId) = target;
    requireOwnerGraphScope(_database, scope, ownerId);
    final copied = await CapabilityEvidenceRepository(_database)
        .editSeedAttestation(
          observerId: ownerId,
          subjectId: userId,
          edit: (current) async {
            await _lockStepHook.pause(LockStepHook.mergeAfterScope);
            // A stale lease must not copy from a deleted, undone or re-linked entry.
            final labels = await _database
                .customSelect(
                  r'''
SELECT l.tag_slug
FROM public.phantom_merge m
JOIN public.phantom p ON p.current_merge_id = m.id AND p.id = m.phantom_id
JOIN public.phantom_capability_label l ON l.phantom_id = p.id AND l.owner_id = m.owner_id
WHERE m.id = $1 AND m.owner_id = $2 AND m.user_id = $3 AND m.phantom_id = $4
  AND m.undone_at IS NULL AND p.merged_user_id = m.user_id
FOR UPDATE OF p, m
''',
                  variables: [
                    Variable.withString(mergeId),
                    Variable.withString(ownerId),
                    Variable.withString(userId),
                    Variable.withString(phantomId),
                  ],
                )
                .get();
            final union = {
              ...current,
              for (final row in labels) row.read<String>('tag_slug'),
            };
            return union.length == current.length ? null : union;
          },
        );
    if (copied.isEmpty) return;
    await _database.customStatement(
      r'''
UPDATE public.phantom_merge
SET undo = undo || jsonb_build_object('copiedLabels', $2::jsonb)
WHERE id = $1
''',
      [mergeId, jsonEncode(copied)],
    );
  }

  @override
  Future<void> completeDeferredConnection(
    OwnerGraphScope scope,
    PhantomMergeTarget target, {
    required String invitationId,
  }) async {
    final (:ownerId, :userId, phantomId: _) = target;
    requireOwnerGraphScope(_database, scope, ownerId);
    if (_users case final PlaceholderInviteClaimPort claims) {
      if (await claims.completePlaceholderConnection(
        scope,
        ownerId: ownerId,
        userId: userId,
      )) {
        await _attention.record(
          await _attentionIntents.mutualConnectionFormed(
            actorUserId: ownerId,
            counterpartUserId: userId,
            sourceEventKey: 'invitation:$invitationId:mutual',
          ),
        );
      }
    } else {
      throw StateError(
        'The user repository cannot complete a placeholder connection',
      );
    }
  }

  @override
  Future<bool> finishJob(
    OwnerGraphScope scope,
    PhantomMergeJobLease job, {
    String? skipReason,
  }) async {
    final outcome = skipReason == null
        ? "state = 'done'"
        : r"state = 'skipped', reason = $4";
    final count = await _database.customUpdate(
      'UPDATE ${job.queue.table} SET done_at = now(), $outcome WHERE ${job.claimed}',
      variables: [
        ..._claimVariables(scope, job),
        if (skipReason != null) Variable.withString(skipReason),
      ],
      updateKind: UpdateKind.update,
    );
    return count == 1;
  }

  @override
  Future<bool> recordJobError(
    OwnerGraphScope scope,
    PhantomMergeJobLease job, {
    required String error,
    required DateTime? retryAt,
  }) async {
    final count = await _database.customUpdate(
      'UPDATE ${job.queue.table} '
      r'''
SET last_error = left($4, 1000),
    next_attempt_at = coalesce($5, next_attempt_at),
    lease_owner = NULL,
    lease_until = NULL,
    state = CASE WHEN $5 IS NULL THEN 'failed' ELSE 'queued' END,
    done_at = CASE WHEN $5 IS NULL THEN now() END
WHERE '''
      '${job.claimed}',
      variables: [
        ..._claimVariables(scope, job),
        Variable.withString(error),
        Variable(TypedValue(Type.timestampTz, retryAt?.toUtc())),
      ],
      updateKind: UpdateKind.update,
    );
    return count == 1;
  }

  @override
  Future<void> recordLinkCard(OwnerGraphScope scope, PhantomMergeJobLease job) {
    requireOwnerGraphScope(_database, scope, job.target.ownerId);
    return _attention.recordPersonJoined(
      ownerId: job.target.ownerId,
      phantomId: job.target.phantomId,
      jobId: job.id,
      userId: job.target.userId,
    );
  }

  @override
  Future<String> merge(
    OwnerGraphScope scope,
    PhantomMergeTarget target, {
    required PhantomMergeOrigin origin,
    required String displayName,
  }) async {
    final (:ownerId, :phantomId, :userId) = target;
    requireOwnerGraphScope(_database, scope, ownerId);
    final mergeId = generateId('PM');
    await _database.customStatement(
      r'''
WITH merged AS (
  INSERT INTO public.phantom_merge (id, phantom_id, owner_id, user_id, origin, undo)
  VALUES ($1, $2, $3, $4, $5, '{}'::jsonb)
  RETURNING id, phantom_id, owner_id, user_id
)
INSERT INTO public.phantom_merge_label_job (merge_id, phantom_id, owner_id, user_id)
SELECT id, phantom_id, owner_id, user_id FROM merged
''',
      [mergeId, phantomId, ownerId, userId, origin.code],
    );

    if (origin == PhantomMergeOrigin.manualLink) {
      // Let a direct block commit during audit admission, then serialize
      // tag and forward changes with any later block.
      await PostLockRepository(_database).lockSenderBlockBarrier(ownerId);
    }
    final pinUndo = await _movePin(scope, target);
    await transferPhantomTags(
      _database,
      scope,
      ownerId: ownerId,
      mergeId: mergeId,
    );
    final copiedAvatarKey = await _copyAvatar(target);
    final contactUndo = await _writeContact(target, origin, displayName);

    final revokedInvites = await _database.customWriteReturning(
      r'''
DELETE FROM public.invitation
WHERE user_id = $1 AND phantom_id = $2 AND invited_id IS NULL
RETURNING id
''',
      variables: [
        Variable.withString(ownerId),
        Variable.withString(phantomId),
      ],
      updates: {_database.invitations},
      updateKind: UpdateKind.delete,
    );
    await _deleteTiesWithoutActiveEnd(phantomId);
    await _database.customStatement(
      r'''
UPDATE public.phantom_merge SET undo = undo || $2::jsonb WHERE id = $1
''',
      [
        mergeId,
        jsonEncode({
          // Keep the Request preview context while revoking the signup link.
          if (origin == PhantomMergeOrigin.manualLink &&
              revokedInvites.isNotEmpty)
            'revokedInviteCode': revokedInvites.single.read<String>('id'),
          'pin': ?pinUndo,
          if (copiedAvatarKey != null)
            'avatar': {'subjectUserId': userId, 'objectKey': copiedAvatarKey},
          'contactName': {
            'before': contactUndo.before,
            'written': contactUndo.written,
          },
        }),
      ],
    );
    // The existing phantom trigger refreshes the owner's map. The same
    // transaction invalidates the joiner's review.
    await _database.customStatement(
      r'''
WITH merged AS (
  UPDATE public.phantom
  SET merged_user_id = $3, merged_at = now(), merge_origin = $4,
      current_merge_id = $5, revision = revision + 1, updated_at = now()
  WHERE owner_id = $1 AND id = $2
  RETURNING merged_user_id
)
SELECT public.emit_realtime_entity_change_strict(
  'phantom', merged_user_id, 'update', ARRAY[merged_user_id]
) FROM merged
''',
      [ownerId, phantomId, userId, origin.code, mergeId],
    );
    await _database.customStatement(
      r'''
UPDATE public.phantom_link_proposal
SET state = CASE WHEN $4 THEN 'confirmed' ELSE 'withdrawn' END,
    merge_id = CASE WHEN $4 THEN $5 ELSE merge_id END
WHERE owner_id = $1 AND phantom_id = $2 AND state = 'pending'
  AND (NOT $4 OR user_id = $3)
''',
      [
        ownerId,
        phantomId,
        userId,
        origin == PhantomMergeOrigin.manualLink,
        mergeId,
      ],
    );
    // A block can commit while a manual link is waiting for audit admission.
    // Snapshot only the name this owner is allowed to see in the merge scope.
    final linkedAccount = await _database
        .customSelect(
          r'''
SELECT NULLIF(btrim(display_name), '') AS display_name
FROM public."user"
WHERE id = $2 AND NOT public.block_hides($1, id)
''',
          variables: [
            Variable.withString(ownerId),
            Variable.withString(userId),
          ],
        )
        .getSingleOrNull();
    await _attention.recordPersonMerged(
      ownerId: ownerId,
      phantomId: phantomId,
      mergeId: mergeId,
      displayName: displayName,
      linkedDisplayName: linkedAccount?.readNullable<String>('display_name'),
    );
    return mergeId;
  }

  Future<void> _deleteTiesWithoutActiveEnd(String phantomId) async {
    const touchesEntry = r'(from_phantom_id = $1 OR to_phantom_id = $1)';
    // Different owners can merge opposite ends at the same time. Lock shared
    // ties in a consistent order, then read endpoints in a fresh snapshot.
    await _database.customStatement(
      'SELECT id FROM public.phantom_tie WHERE $touchesEntry '
      'ORDER BY id FOR UPDATE',
      [phantomId],
    );
    await _database.customStatement(
      'DELETE FROM public.phantom_tie AS tie WHERE $touchesEntry'
      r'''
  AND NOT EXISTS (
    SELECT 1 FROM public.phantom AS endpoint
    WHERE endpoint.id IN (tie.from_phantom_id, tie.to_phantom_id)
      AND endpoint.id <> $1 AND endpoint.merged_at IS NULL
  )
''',
      [phantomId],
    );
  }

  @override
  Future<void> propose(OwnerGraphScope scope, PhantomMergeTarget target) async {
    final (:ownerId, :phantomId, :userId) = target;
    await withdrawLinkProposal(scope, ownerId: ownerId, phantomId: phantomId);
    // The phantom trigger refreshes the owner's map. The same transaction
    // invalidates the account's review.
    await _database.customStatement(
      r'''
WITH proposed AS (
  INSERT INTO public.phantom_link_proposal (id, owner_id, phantom_id, user_id)
  VALUES ($4, $1, $2, $3)
  RETURNING user_id
), touched AS (
  UPDATE public.phantom SET revision = revision + 1, updated_at = now()
  WHERE owner_id = $1 AND id = $2
)
SELECT public.emit_realtime_entity_change_strict(
  'phantom', user_id, 'update', ARRAY[user_id]
) FROM proposed
''',
      [ownerId, phantomId, userId, generateId('LP')],
    );
  }

  @override
  Future<bool> withdrawLinkProposal(
    OwnerGraphScope scope, {
    required String ownerId,
    required String phantomId,
  }) async {
    requireOwnerGraphScope(_database, scope, ownerId);
    // The phantom trigger refreshes the owner's map; the account's review
    // drops the proposal.
    final rows = await _database
        .customSelect(
          r'''
WITH withdrawn AS (
  UPDATE public.phantom_link_proposal SET state = 'withdrawn'
  WHERE owner_id = $1 AND phantom_id = $2 AND state = 'pending'
  RETURNING user_id
), touched AS (
  UPDATE public.phantom SET revision = revision + 1, updated_at = now()
  WHERE owner_id = $1 AND id = $2 AND EXISTS (SELECT 1 FROM withdrawn)
)
SELECT public.emit_realtime_entity_change_strict(
  'phantom', user_id, 'update', ARRAY[user_id]
) FROM withdrawn
''',
          variables: [
            Variable.withString(ownerId),
            Variable.withString(phantomId),
          ],
        )
        .get();
    return rows.isNotEmpty;
  }

  static const _pendingLinkProposalsSql = r'''
SELECT id, owner_id FROM public.phantom_link_proposal
WHERE user_id = $1 AND state = 'pending'
''';

  @override
  Future<List<String>> pendingLinkProposalIds(String userId) async {
    final rows = await _database
        .customSelect(
          '$_pendingLinkProposalsSql ORDER BY id',
          variables: [Variable.withString(userId)],
        )
        .get();
    return [for (final row in rows) row.read<String>('id')];
  }

  @override
  Future<PhantomJoinerReview> joinerReview(String userId) async {
    // Read both lists from the same statement snapshot as proposals can be
    // confirmed or withdrawn concurrently.
    final rows = await _database
        .customSelect(
          '''
WITH review_entries AS (
  SELECT DISTINCT m.owner_id, m.owner_id AS id, true AS is_owner
  FROM public.phantom_merge AS m
  JOIN public.phantom AS p ON m.id = p.current_merge_id
    AND m.phantom_id = p.id AND m.owner_id = p.owner_id
    AND m.user_id = p.merged_user_id AND m.origin = p.merge_origin
  WHERE m.user_id = \$1 AND p.merged_at IS NOT NULL AND m.undone_at IS NULL
    AND (m.origin <> \$2 OR EXISTS (
      SELECT 1 FROM public.phantom_link_proposal AS proposal
      WHERE proposal.merge_id = m.id AND proposal.state = 'confirmed'
    ))
  UNION ALL
  SELECT owner_id, id, false FROM ($_pendingLinkProposalsSql) AS pending
)
SELECT entry.id, entry.is_owner, account.display_name AS title,
  COALESCE(entry.id = ANY(CASE WHEN entry.is_owner THEN ack.owner_ids
    ELSE ack.proposal_ids END), false) AS acknowledged
FROM review_entries AS entry JOIN public."user" AS account ON account.id = entry.owner_id
LEFT JOIN public.joiner_review_acknowledgement AS ack ON ack.user_id = \$1
WHERE NOT public.block_hides(\$1, entry.owner_id)
  AND (entry.is_owner OR NOT COALESCE(entry.id = ANY(ack.dismissed_proposal_ids), false))
ORDER BY entry.id
''',
          variables: [
            Variable.withString(userId),
            Variable.withInt(PhantomMergeOrigin.manualLink.code),
          ],
        )
        .get();
    final owners = <({String id, String title})>[];
    final pendingProposals = <({String id, String ownerTitle})>[];
    var acknowledged = true;
    for (final row in rows) {
      acknowledged &= row.read<bool>('acknowledged');
      final id = row.read<String>('id');
      final title = row.read<String>('title');
      if (row.read<bool>('is_owner')) {
        owners.add((id: id, title: title));
      } else {
        pendingProposals.add((id: id, ownerTitle: title));
      }
    }
    return (
      owners: owners,
      pendingProposals: pendingProposals,
      acknowledged: acknowledged,
    );
  }

  @override
  Future<void> acknowledgeJoinerReview(
    String userId, {
    required Set<String> proposalIds,
    required Set<String> ownerIds,
    bool dismissProposals = false,
  }) => _database.customUpdate(
    r'''
INSERT INTO public.joiner_review_acknowledgement AS ack
  (user_id, proposal_ids, owner_ids, dismissed_proposal_ids)
VALUES ($1, $2, $3, $4)
ON CONFLICT (user_id) DO UPDATE SET proposal_ids = excluded.proposal_ids,
  owner_ids = excluded.owner_ids, updated_at = clock_timestamp(),
  dismissed_proposal_ids = ARRAY(
    SELECT id FROM public.phantom_link_proposal
    WHERE user_id = $1 AND state = 'pending'
      AND id = ANY(ack.dismissed_proposal_ids || excluded.dismissed_proposal_ids)
  )
''',
    variables: [
      Variable.withString(userId),
      Variable<List<String>>(proposalIds.toList(), PgTypes.textArray),
      Variable<List<String>>(ownerIds.toList(), PgTypes.textArray),
      Variable<List<String>>(
        dismissProposals ? proposalIds.toList() : [],
        PgTypes.textArray,
      ),
    ],
  );

  static const _answerableProposalSql = r'''
FROM public.phantom_link_proposal
WHERE id = $1 AND user_id = $2 AND state = 'pending'
  AND NOT public.block_hides(user_id, owner_id)
''';

  @override
  Future<String?> linkProposalOwner({
    required String id,
    required String userId,
  }) async {
    final row = await _database
        .customSelect(
          'SELECT owner_id $_answerableProposalSql',
          variables: [Variable.withString(id), Variable.withString(userId)],
        )
        .getSingleOrNull();
    return row?.read<String>('owner_id');
  }

  @override
  Future<({PhantomMergeTarget target, String? mergeId})?> lockLinkProposal(
    OwnerGraphScope scope, {
    required String ownerId,
    required String id,
    required String userId,
  }) async {
    requireOwnerGraphScope(_database, scope, ownerId);
    final row = await _database
        .customSelect(
          'SELECT phantom_id, merge_id $_answerableProposalSql'
          r' AND owner_id = $3 FOR UPDATE',
          variables: [
            Variable.withString(id),
            Variable.withString(userId),
            Variable.withString(ownerId),
          ],
        )
        .getSingleOrNull();
    return row == null
        ? null
        : (
            target: (
              ownerId: ownerId,
              phantomId: row.read<String>('phantom_id'),
              userId: userId,
            ),
            mergeId: row.readNullable<String>('merge_id'),
          );
  }

  @override
  Future<void> settleLinkProposal(
    OwnerGraphScope scope, {
    required String ownerId,
    required String id,
    required bool confirmed,
  }) async {
    requireOwnerGraphScope(_database, scope, ownerId);
    // The phantom trigger refreshes the owner's map.
    await _database.customStatement(
      r'''
WITH settled AS (
  UPDATE public.phantom_link_proposal
  SET state = CASE WHEN $3 THEN 'confirmed' ELSE 'rejected' END
  WHERE owner_id = $1 AND id = $2 AND state = 'pending'
  RETURNING phantom_id
)
UPDATE public.phantom SET revision = revision + 1, updated_at = now()
WHERE owner_id = $1 AND id IN (SELECT phantom_id FROM settled)
''',
      [ownerId, id, confirmed],
    );
  }

  @override
  Future<Set<String>> removeFromMaps(
    OwnerGraphScope scope, {
    required String userId,
  }) async {
    final links = await _database
        .customSelect(
          r'''
SELECT owner_id, NULL AS phantom_id FROM public.phantom_link_proposal
WHERE user_id = $1 AND state = 'pending'
UNION ALL
SELECT owner_id, id FROM public.phantom
WHERE merged_user_id = $1 AND merged_at IS NOT NULL
ORDER BY owner_id, phantom_id
''',
          variables: [Variable.withString(userId)],
        )
        .get();
    final unlockedOwners = {
      for (final row in links)
        if (!scope.ownerIds.contains(row.read<String>('owner_id')))
          row.read<String>('owner_id'),
    };
    if (unlockedOwners.isNotEmpty) return unlockedOwners;

    // Each affected entry gets a mark visible only to its owner.
    await _database.customStatement(
      r'''
WITH rejected AS (
  UPDATE public.phantom_link_proposal SET state = 'rejected'
  WHERE user_id = $1 AND state = 'pending'
  RETURNING owner_id, phantom_id
), merged AS (
  SELECT owner_id, id AS phantom_id FROM public.phantom
  WHERE merged_user_id = $1 AND merged_at IS NOT NULL
)
UPDATE public.phantom AS p SET removal_requested_at = now()
WHERE (p.owner_id, p.id) IN (
  SELECT owner_id, phantom_id FROM rejected
  UNION SELECT owner_id, phantom_id FROM merged
) AND p.removal_requested_at IS NULL
''',
      [userId],
    );
    for (final row in links) {
      final ownerId = row.read<String>('owner_id');
      final phantomId = row.readNullable<String>('phantom_id');
      if (phantomId == null) continue;
      final mergeId = await lockCurrentMerge(
        scope,
        ownerId: ownerId,
        phantomId: phantomId,
      );
      if (mergeId != null) {
        await unmerge(scope, ownerId: ownerId, mergeId: mergeId);
      }
    }
    return const {};
  }

  @override
  Future<String?> lockCurrentMerge(
    OwnerGraphScope scope, {
    required String ownerId,
    required String phantomId,
  }) async {
    requireOwnerGraphScope(_database, scope, ownerId);
    final row = await _database
        .customSelect(
          r'''
SELECT m.id FROM public.phantom p
JOIN public.phantom_merge m ON m.id = p.current_merge_id
  AND m.phantom_id = p.id AND m.owner_id = p.owner_id
  AND m.user_id = p.merged_user_id AND m.origin = p.merge_origin
WHERE p.owner_id = $1 AND p.id = $2 AND p.merged_at IS NOT NULL
  AND m.undone_at IS NULL
FOR UPDATE OF p, m
''',
          variables: [
            Variable.withString(ownerId),
            Variable.withString(phantomId),
          ],
        )
        .getSingleOrNull();
    return row?.read<String>('id');
  }

  @override
  Future<void> unmerge(
    OwnerGraphScope scope, {
    required String ownerId,
    required String mergeId,
  }) async {
    requireOwnerGraphScope(_database, scope, ownerId);
    await _phantoms.requireActiveCapacity(scope, ownerId);
    final merge = await _database
        .customSelect(
          r'''
SELECT phantom_id, user_id, origin, undo->>'pin' AS pin,
       CASE WHEN undo #>> '{avatar,subjectUserId}' = user_id
            THEN undo #>> '{avatar,objectKey}' END AS copied_avatar_key,
       undo #>> '{contactName,before}' AS previous_name,
       undo #>> '{contactName,written}' AS written_name
FROM public.phantom_merge WHERE owner_id = $1 AND id = $2
''',
          variables: [
            Variable.withString(ownerId),
            Variable.withString(mergeId),
          ],
        )
        .getSingle();
    final target = (
      ownerId: ownerId,
      phantomId: merge.read<String>('phantom_id'),
      userId: merge.read<String>('user_id'),
    );
    await CapabilityEvidenceRepository(_database).editSeedAttestation(
      observerId: ownerId,
      subjectId: target.userId,
      edit: (current) async {
        // A removed and re-added slug has a new event ID and belongs to the owner.
        final unchanged = await _database
            .customSelect(
              r'''
SELECT e.tag_slug
FROM public.phantom_merge m
JOIN public.person_capability_event e
  ON e.observer_user_id = m.owner_id AND e.subject_user_id = m.user_id
WHERE m.id = $1 AND e.source_type = $2 AND e.deleted_at IS NULL
  AND m.undo->'copiedLabels'->>e.tag_slug = e.id
''',
              variables: [
                Variable.withString(mergeId),
                Variable.withInt(CapabilityEventSource.privateLabel.dbValue),
              ],
            )
            .get();
        if (unchanged.isEmpty) return null;
        return current.difference({
          for (final row in unchanged) row.read<String>('tag_slug'),
        });
      },
    );
    final origin = PhantomMergeOrigin.fromCode(merge.read<int>('origin'));
    final pin = _decodePinUndo(merge.readNullable<String>('pin'));
    await _database.customStatement(
      r'''
DELETE FROM public.person_tag_member AS member
USING public.phantom_merge AS m
WHERE m.id = $3 AND member.owner_id = $1 AND member.person_id = $2
  AND member.membership_id IN (
    SELECT value::uuid FROM jsonb_array_elements_text(m.undo->'insertedMembershipIds')
  )
''',
      [ownerId, target.userId, mergeId],
    );
    // The statement sees the entry as still merged, after undo removed any
    // copied account memberships. Only tags with no slot left lose the entry.
    await _database.customStatement(
      '''
WITH reactivated AS (
  UPDATE public.phantom
  SET merged_user_id = NULL, merged_at = NULL, merge_origin = NULL,
      current_merge_id = NULL, revision = revision + 1, updated_at = now()
  WHERE owner_id = \$1 AND current_merge_id = \$2 AND id = \$3
  RETURNING id
), skipped_tags AS (
  DELETE FROM public.phantom_tag_member AS member
  USING reactivated
  WHERE member.owner_id = \$1 AND member.phantom_id = reactivated.id
    AND (SELECT count(*) FROM ($personTagCapacityMembersSql) existing
         WHERE existing.tag_id = member.tag_id) >= \$4
  RETURNING member.tag_id
), restored_forwards AS (
  UPDATE public.phantom_pending_forward
  SET state = 'pending', merge_id = NULL, recipient_id = NULL
  WHERE sender_id = \$1 AND merge_id = \$2
    AND phantom_id IN (SELECT id FROM reactivated)
    AND state IN ('claimed', 'offered')
), withdrawn_proposal AS (
  UPDATE public.phantom_link_proposal SET state = 'withdrawn'
  WHERE merge_id = \$2 AND state = 'pending'
    AND EXISTS (SELECT 1 FROM reactivated)
)
UPDATE public.phantom_merge
SET undone_at = now(),
    undo = undo || COALESCE((
      SELECT jsonb_build_object('skippedTagIds', jsonb_agg(tag_id ORDER BY tag_id))
      FROM skipped_tags HAVING count(*) > 0
    ), '{}'::jsonb)
WHERE id = \$2 AND phantom_id IN (SELECT id FROM reactivated)
''',
      [ownerId, mergeId, target.phantomId, kPersonTagMaxMembers],
    );
    await _restorePins(scope, target, pin);
    final copiedAvatarKey = merge.readNullable<String>('copied_avatar_key');
    if (copiedAvatarKey != null) {
      await _removeCopiedAvatar(target, copiedAvatarKey);
    }
    await _restoreContactName(
      target,
      previous: merge.readNullable<String>('previous_name'),
      written: merge.readNullable<String>('written_name'),
    );
    if (origin != PhantomMergeOrigin.manualLink) {
      final pair = [ownerId, target.userId];
      // Like vote writes and Block, change the vote before locking its
      // projection. Projecting takes the pair lock itself.
      await _database.customStatement(
        r'DELETE FROM public.vote_user WHERE subject = $1 AND object = $2',
        pair,
      );
      await _lockStepHook.pause(LockStepHook.unmergeAfterVoteDelete);
      await _database.customStatement(
        r'SELECT public.trust_project_pair($1, $2)',
        pair,
      );
      await StatementReviewDeliveryRepository(_database).reconcile(pair);
    }
  }

  Future<String?> _copyAvatar(PhantomMergeTarget target) async {
    final (:ownerId, :phantomId, :userId) = target;
    final rows = await _database.customWriteReturning(
      r'''
INSERT INTO public.person_private_avatar
  (owner_id, subject_user_id, object_key, blurhash, width, height)
SELECT owner_id, $3, object_key, blurhash, width, height
FROM public.person_private_avatar
WHERE owner_id = $1 AND subject_phantom_id = $2
ON CONFLICT (owner_id, subject_user_id, subject_phantom_id) DO NOTHING
RETURNING object_key
''',
      variables: [
        Variable.withString(ownerId),
        Variable.withString(phantomId),
        Variable.withString(userId),
      ],
    );
    return rows.singleOrNull?.read<String>('object_key');
  }

  Future<void> _removeCopiedAvatar(
    PhantomMergeTarget target,
    String objectKey,
  ) async {
    final removed = await _database.customUpdate(
      r'''
DELETE FROM public.person_private_avatar
WHERE owner_id = $1 AND subject_user_id = $2 AND object_key = $3
''',
      variables: [
        Variable.withString(target.ownerId),
        Variable.withString(target.userId),
        Variable.withString(objectKey),
      ],
      updateKind: UpdateKind.delete,
    );
    if (removed == 0) return;

    // The delete trigger queued this key and holds its GC lock until commit.
    // A removal of the last reference will enqueue again under the same lock.
    await _database.customStatement(
      r'''
DELETE FROM public.private_object_gc gc
WHERE gc.object_key = $1 AND EXISTS (
  SELECT 1 FROM public.person_private_avatar WHERE object_key = gc.object_key
)
''',
      [objectKey],
    );
  }

  Future<void> _restorePins(
    OwnerGraphScope scope,
    PhantomMergeTarget target,
    _PinUndo? pin,
  ) async {
    final (:ownerId, :phantomId, :userId) = target;
    final person = ConstellationAnchorPersonTarget(userId);
    final phantom = ConstellationAnchorPhantomTarget(phantomId);
    if (pin == null ||
        pin.personWatermark != await _targetWatermark(ownerId, person)) {
      await _anchors.advanceScopedWatermarks(
        scope: scope,
        viewerId: ownerId,
        targets: {person, phantom},
      );
      return;
    }

    final prior = pin.previousPersonPosition;
    if (prior == null) {
      await _deletePin(ownerId, person);
    } else {
      await placeAnchorInOwnerScope(
        _database,
        scope: scope,
        viewerId: ownerId,
        target: person,
        position: prior,
        additionalWatermarkTargets: const {},
        forceRevision: true,
      );
    }
    await placeAnchorInOwnerScope(
      _database,
      scope: scope,
      viewerId: ownerId,
      target: phantom,
      position: pin.phantomPosition,
      additionalWatermarkTargets: {if (prior == null) person},
      forceRevision: true,
    );
  }

  static _PinUndo? _decodePinUndo(String? pin) => pin == null
      ? null
      : switch (jsonDecode(pin)) {
          {
            'phantomPosition': final phantom,
            'previousPersonPosition': final previous,
            'personWatermark': final int watermark,
          } =>
            (
              phantomPosition: _decodePosition(phantom),
              previousPersonPosition: previous == null
                  ? null
                  : _decodePosition(previous),
              personWatermark: watermark,
            ),
          _ => throw StateError('Invalid merge pin undo record'),
        };

  static ConstellationAnchorPosition _decodePosition(Object? value) =>
      switch (value) {
        {
          'xUnits': final num x,
          'yUnits': final num y,
          'coordinateSpaceVersion': final int version,
        } =>
          ConstellationAnchorPosition(
            xUnits: x.toDouble(),
            yUnits: y.toDouble(),
            coordinateSpaceVersion: version,
          ),
        _ => throw StateError('Invalid merge pin position'),
      };

  Future<Map<String, Object?>?> _movePin(
    OwnerGraphScope scope,
    PhantomMergeTarget target,
  ) async {
    final (:ownerId, :phantomId, :userId) = target;
    final rows = await _database
        .customSelect(
          r'''
SELECT target_kind, tombstone_at IS NOT NULL AS tombstoned,
       x_units, y_units, coordinate_space_version
FROM public.constellation_anchor
WHERE viewer_id = $1 AND NOT is_unpinned AND (
  (target_kind = 'PHANTOM' AND target_id = $2)
  OR (target_kind = 'PERSON' AND target_id = $3)
)
''',
          variables: [
            Variable.withString(ownerId),
            Variable.withString(phantomId),
            Variable.withString(userId),
          ],
        )
        .get();
    final positions = <String, ConstellationAnchorPosition>{};
    for (final row in rows) {
      if (row.read<bool>('tombstoned')) {
        throw StateError('Cannot merge a tombstoned anchor for a live target');
      }
      positions[row.read<String>('target_kind')] = ConstellationAnchorPosition(
        xUnits: row.read<double>('x_units'),
        yUnits: row.read<double>('y_units'),
        coordinateSpaceVersion: row.read<int>('coordinate_space_version'),
      );
    }
    final phantomPosition = positions['PHANTOM'];
    if (phantomPosition == null) return null;
    final person = ConstellationAnchorPersonTarget(userId);
    final phantom = ConstellationAnchorPhantomTarget(phantomId);

    await placeAnchorInOwnerScope(
      _database,
      scope: scope,
      viewerId: ownerId,
      target: person,
      position: phantomPosition,
      additionalWatermarkTargets: {phantom},
      forceRevision: true,
    );
    await _deletePin(ownerId, phantom);
    final watermark = await _targetWatermark(ownerId, person);
    if (watermark == null) throw StateError('Merge pin watermark is missing');
    return {
      'phantomPosition': _positionJson(phantomPosition),
      'previousPersonPosition': _positionJson(positions['PERSON']),
      'personWatermark': watermark,
    };
  }

  Future<void> _deletePin(String ownerId, ConstellationAnchorTarget target) =>
      _database.customStatement(
        r'''
DELETE FROM public.constellation_anchor
WHERE viewer_id = $1 AND target_kind = $2 AND target_id = $3
''',
        [ownerId, target.kind.wireValue, target.id],
      );

  Future<int?> _targetWatermark(
    String ownerId,
    ConstellationAnchorTarget target,
  ) async {
    final row = await _database
        .customSelect(
          r'''
SELECT revision FROM public.constellation_anchor_target_watermark
WHERE viewer_id = $1 AND target_kind = $2 AND target_id = $3
''',
          variables: [
            Variable.withString(ownerId),
            Variable.withString(target.kind.wireValue),
            Variable.withString(target.id),
          ],
        )
        .getSingleOrNull();
    return row?.read<int>('revision');
  }

  static Map<String, Object>? _positionJson(
    ConstellationAnchorPosition? position,
  ) => position == null
      ? null
      : {
          'xUnits': position.xUnits,
          'yUnits': position.yUnits,
          'coordinateSpaceVersion': position.coordinateSpaceVersion,
        };

  Future<({String? before, String? written})> _writeContact(
    PhantomMergeTarget target,
    PhantomMergeOrigin origin,
    String displayName,
  ) async {
    final (:ownerId, :userId, phantomId: _) = target;
    final pair = [Variable.withString(ownerId), Variable.withString(userId)];

    while (true) {
      final before = await _lockContactName(ownerId, userId);
      if (before != null) {
        if (origin == PhantomMergeOrigin.manualLink) {
          return (before: before, written: null);
        }
        await _contacts.upsert(
          viewerId: ownerId,
          subjectId: userId,
          contactName: displayName,
        );
        return (before: before, written: displayName);
      }

      final inserted = await _database.customWriteReturning(
        r'''
INSERT INTO public.user_contact (viewer_id, subject_id, contact_name)
VALUES ($1, $2, $3)
ON CONFLICT (viewer_id, subject_id) DO NOTHING
RETURNING 1
''',
        variables: [...pair, Variable.withString(displayName)],
      );
      if (inserted.isNotEmpty) return (before: null, written: displayName);

      // An unscoped contact edit inserted the row after our read. Lock and
      // read it on a fresh snapshot before deciding what to record or write.
    }
  }

  Future<void> _restoreContactName(
    PhantomMergeTarget target, {
    required String? previous,
    required String? written,
  }) async {
    if (written == null || previous == written) return;
    final (:ownerId, :userId, phantomId: _) = target;
    if (await _lockContactName(ownerId, userId) != written) return;
    if (previous == null) {
      await _contacts.delete(viewerId: ownerId, subjectId: userId);
    } else {
      await _contacts.upsert(
        viewerId: ownerId,
        subjectId: userId,
        contactName: previous,
      );
    }
  }

  Future<String?> _lockContactName(String ownerId, String userId) async {
    final row = await _database
        .customSelect(
          r'''
SELECT contact_name FROM public.user_contact
WHERE viewer_id = $1 AND subject_id = $2 FOR UPDATE
''',
          variables: [
            Variable.withString(ownerId),
            Variable.withString(userId),
          ],
        )
        .getSingleOrNull();
    return row?.read<String>('contact_name');
  }
}
