import 'package:clock/clock.dart';
import 'package:drift_postgres/drift_postgres.dart' show PgDateTime;
import 'package:injectable/injectable.dart';
import 'package:postgres/postgres.dart' show Type, TypedValue;

import 'package:tentura_server/domain/attention/attention_models.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';
import 'package:tentura_server/utils/id.dart';

import '../database/db_pipeline_trace.dart';
import '../database/postgres_advisory_lock.dart';
import '../database/tentura_db.dart' hide StatementResponse;
import 'statement_review_delivery_repository.dart';
import 'statement_revision_projection.dart';

@LazySingleton(as: StatementRepositoryPort)
final class StatementRepository implements StatementRepositoryPort {
  const StatementRepository(this._db);

  final TenturaDb _db;

  @override
  Future<List<StatementRequest>> sharedRequests({
    required String authorId,
    required String subjectId,
  }) => _requests(authorId, subjectId);

  @override
  Future<StatementRequest?> validateRequest({
    required String authorId,
    required String subjectId,
    required String? requestId,
  }) async {
    if (requestId == null) return null;
    final choices = await _requests(authorId, subjectId, requestId);
    if (choices.isEmpty) {
      throw const IdWrongException(description: 'Invalid Request link');
    }
    return choices.single;
  }

  Future<List<StatementRequest>> _requests(
    String authorId,
    String subjectId, [
    String? id,
  ]) async {
    final rows = await _db
        .customSelect(
          '''
SELECT b.id, b.title FROM public.beacon b
CROSS JOIN (SELECT \$1::text AS author_id, \$2::text AS subject_id) s
WHERE $sharedRequestPredicate AND (\$3::text IS NULL OR b.id = \$3)
ORDER BY b.created_at DESC, b.id
''',
          variables: [
            Variable.withString(authorId),
            Variable.withString(subjectId),
            Variable<String>(id),
          ],
        )
        .get();
    return [
      for (final row in rows)
        (beaconId: row.read<String>('id'), title: row.read<String>('title')),
    ];
  }

  @override
  Future<void> reserveSubmission({
    required String authorId,
    required String subjectId,
    required String submissionKey,
  }) => _db.withJoinedTransaction(() async {
    // Take the same author lock as _submit before reading the window. A
    // separate statement after the lock sees the previous writer's commit.
    await _lockAuthor(authorId);
    final reservations = _db.statementReservations;
    final previous =
        await (_db.select(reservations)..where(
              (r) =>
                  r.authorId.equals(authorId) &
                  r.submissionKey.equals(submissionKey),
            ))
            .getSingleOrNull();
    if (previous != null) {
      if ((previous.subjectId ?? previous.unavailableSubjectId) != subjectId) {
        throw const IdWrongException();
      }
      return;
    }
    final now = clock.now().toUtc();
    // Self-publications and submissions about others are counted apart.
    final counts = await _db
        .customSelect(
          r'''
SELECT count(*) FILTER (WHERE created_at > $3::timestamptz) AS daily,
       count(*) FILTER (WHERE subject = $2) AS pair
FROM public.statement_reservation
CROSS JOIN LATERAL (SELECT COALESCE(subject_id, unavailable_subject_id) AS subject) reference
WHERE author_id = $1 AND created_at > $4::timestamptz
  AND (subject = $1) = ($2 = $1)
''',
          variables: [
            Variable.withString(authorId),
            Variable.withString(subjectId),
            statementTime(now.subtract(const Duration(days: 1))),
            statementTime(now.subtract(statementPairWindow)),
          ],
        )
        .getSingle();
    // The pair limit protects other people.
    if (counts.read<int>('daily') >= statementAuthorLimit ||
        (subjectId != authorId &&
            counts.read<int>('pair') >= statementPairLimit)) {
      throw const RateLimitedException();
    }
    final subject = await _resolveSubject(subjectId);
    await _db
        .into(reservations)
        .insert(
          StatementReservationsCompanion.insert(
            authorId: authorId,
            subjectId: Value(subject.accountId),
            unavailableSubjectId: Value(subject.unavailableId),
            submissionKey: submissionKey,
            createdAt: Value(PgDateTime(now)),
          ),
        );
  });

  // All writes of one author are serialized, so what one of them reads stays
  // true until it commits.
  Future<void> _lockAuthor(String authorId) =>
      lockAdvisoryScope(_db, 'statement:$authorId');

  // Lock the account so that it cannot be deleted before the insert.
  Future<({String? accountId, String? unavailableId})> _resolveSubject(
    String subjectId,
  ) async {
    final account = await _db
        .customSelect(
          r'SELECT id FROM public."user" WHERE id = $1 FOR KEY SHARE',
          variables: [Variable.withString(subjectId)],
        )
        .getSingleOrNull();
    return account == null
        ? (accountId: null, unavailableId: subjectId)
        : (accountId: subjectId, unavailableId: null);
  }

  @override
  Future<StatementReceipt?> findSubmission({
    required String authorId,
    required String submissionKey,
  }) => _db.withJoinedTransaction(() async {
    await _lockAuthor(authorId);
    final row = await _db
        .customSelect(
          '''
$statementRevisionSelect
WHERE r.author_id = \$1 AND r.submission_key = \$2
''',
          variables: [
            Variable.withString(authorId),
            Variable.withString(submissionKey),
          ],
        )
        .getSingleOrNull();
    return row == null ? null : statementReceiptFromRow(row);
  });

  @override
  Future<StatementReceipt> readReceipt(String revisionId) async =>
      statementReceiptFromRow(await _revision(revisionId).getSingle());

  @override
  Future<List<OwnStatement>> listOwn(String authorId) async {
    final rows = await _db
        .customSelect(
          '''
$ownStatementSelect
WHERE s.author_id = \$1 AND r.id = s.current_revision_id AND s.withdrawn_at IS NULL
ORDER BY r.created_at DESC, r.id
''',
          variables: [Variable.withString(authorId)],
        )
        .get();
    return [
      for (final row in rows)
        OwnStatement(
          statementReceiptFromRow(row),
          text: row.read<String>('body'),
          earlierPublishedRevisionId: row.readNullable<String>(
            'earlier_published_revision_id',
          ),
          decision: row.read<bool>('shared')
              ? StatementOutcome.values.byName(row.read<String>('decision'))
              : null,
          request: statementRequestFromRow(row),
        ),
    ];
  }

  @override
  Future<StatementIds> create({
    required String authorId,
    required String subjectId,
    required String text,
    required String submissionKey,
    String? requestId,
  }) => _submit(authorId, submissionKey, text, requestId, (revisionId) async {
    final id = generateId('S');
    final subject = await _resolveSubject(subjectId);
    await _db.customStatement(
      r'''
INSERT INTO public.attributed_statement
  (id, author_id, subject_id, unavailable_subject_id, current_revision_id)
VALUES ($1, $2, $3, $4, $5)
''',
      [
        id,
        authorId,
        subject.accountId,
        subject.unavailableId,
        revisionId,
      ],
    );
    return (
      statementId: id,
      number: 1,
      change: subjectId == authorId ? 'published' : 'submitted',
    );
  });

  @override
  Future<StatementIds> revise({
    required String authorId,
    required String statementId,
    required String text,
    required String submissionKey,
    String? requestId,
  }) => _submit(authorId, submissionKey, text, requestId, (revisionId) async {
    final previous = await _db
        .customSelect(
          r'''
UPDATE public.attributed_statement s SET current_revision_id = $3
FROM public.statement_revision r
WHERE s.id = $1 AND s.author_id = $2 AND r.id = s.current_revision_id
RETURNING r.revision_number
''',
          variables: [
            Variable.withString(statementId),
            Variable.withString(authorId),
            Variable.withString(revisionId),
          ],
        )
        .getSingleOrNull();
    if (previous == null) throw const IdNotFoundException();
    return (
      statementId: statementId,
      number: previous.read<int>('revision_number') + 1,
      change: 'edited',
    );
  });

  // Serialize the key lookup and ordinal allocation for one author, including
  // the first submission when there is no statement row to lock yet.
  Future<StatementIds> _submit(
    String authorId,
    String submissionKey,
    String text,
    String? requestId,
    Future<({String statementId, int number, String change})> Function(String)
    pointTo,
  ) => _privateWrite(() async {
    await _lockAuthor(authorId);
    final previous =
        await (_db.select(_db.statementRevisions)..where(
              (r) =>
                  r.authorId.equals(authorId) &
                  r.submissionKey.equals(submissionKey),
            ))
            .getSingleOrNull();
    if (previous != null) {
      return (statementId: previous.statementId, revisionId: previous.id);
    }
    final revisionId = generateId('R');
    final target = await pointTo(revisionId);
    await _db.customStatement(
      r'''
INSERT INTO public.statement_revision
  (id, statement_id, author_id, submission_key, revision_number, body, request_id, created_at)
VALUES ($1, $2, $3, $4, $5, $6, $7, COALESCE((
  SELECT created_at FROM public.statement_reservation
  WHERE author_id = $3 AND submission_key = $4
), $8::timestamptz))
''',
      [
        revisionId,
        target.statementId,
        authorId,
        submissionKey,
        target.number,
        text,
        requestId,
        TypedValue(Type.timestampTz, clock.now().toUtc()),
      ],
    );
    await _db.customStatement(
      r'INSERT INTO public.statement_change (statement_id, revision_id, kind) VALUES ($1, $2, $3)',
      [target.statementId, revisionId, target.change],
    );
    await _deliver(target.statementId);
    return (statementId: target.statementId, revisionId: revisionId);
  });

  Future<T> _privateWrite<T>(Future<T> Function() write) =>
      _db.withTransaction(() async {
        await DbSpanDatabase.suppressPrivateTextLogging(_db);
        return DbSpanDatabase.withoutStatementLogging(write);
      });

  @override
  Future<StatementRevisionView?> lockForEdit({
    required String statementId,
    required String authorId,
  }) async {
    // Erasure locks the account before cascading to its statements. Take
    // both FK locks in that order too, before locking the statement: the
    // reservation and revision inserts would otherwise take them too late.
    await _db
        .customSelect(
          r'''
SELECT u.id FROM public."user" u
JOIN public.attributed_statement s ON u.id IN (s.author_id, s.subject_id)
WHERE s.id = $1 AND s.author_id = $2
ORDER BY u.id FOR KEY SHARE OF u
''',
          variables: [
            Variable.withString(statementId),
            Variable.withString(authorId),
          ],
        )
        .get();
    // Reviewers lock the same row. Recheck the base after waiting.
    final locked = await _db
        .customSelect(
          r'SELECT id FROM public.attributed_statement WHERE id = $1 AND author_id = $2 FOR UPDATE',
          variables: [
            Variable.withString(statementId),
            Variable.withString(authorId),
          ],
        )
        .getSingleOrNull();
    if (locked == null) return null;
    return readCurrent(statementId);
  }

  @override
  Future<StatementRevisionView?> readCurrent(String statementId) => _readOne(
    _db.customSelect(
      '''
$statementRevisionSelect
WHERE s.id = \$1 AND r.id = s.current_revision_id
''',
      variables: [Variable.withString(statementId)],
    ),
  );

  @override
  Future<StatementRevisionView?> readRevision(String revisionId) =>
      _readOne(_revision(revisionId));

  Selectable<QueryRow> _revision(String revisionId) => _db.customSelect(
    '''
$statementRevisionSelect
WHERE r.id = \$1
''',
    variables: [Variable.withString(revisionId)],
  );

  Future<StatementRevisionView?> _readOne(Selectable<QueryRow> query) async {
    final row = await query.getSingleOrNull();
    return row == null ? null : statementRevisionFromRow(row);
  }

  @override
  Future<List<StatementCandidate>> currentCandidates(String subjectId) async {
    final rows = await _db
        .customSelect(
          r'''
SELECT author_id, current_revision_id, published_revision_id FROM public.attributed_statement
WHERE subject_id = $1 AND withdrawn_at IS NULL
''',
          variables: [Variable.withString(subjectId)],
        )
        .get();
    return [
      for (final row in rows)
        for (final id in {
          row.read<String>('current_revision_id'),
          ?row.readNullable<String>('published_revision_id'),
        })
          (
            authorId: row.read<String>('author_id'),
            subjectId: subjectId,
            revisionId: id,
          ),
    ];
  }

  @override
  Future<({StatementRevisionView current, bool removed})> lockForReview({
    required String subjectId,
    required String revisionId,
    bool forRemoval = false,
  }) async {
    // Serialize edits, withdrawal and other decisions on the statement row.
    final locked = await _db
        .customSelect(
          r'''
SELECT s.id, s.author_id, r.request_id
FROM public.statement_revision r
JOIN public.attributed_statement s ON s.id = r.statement_id
WHERE r.id = $1 AND s.subject_id = $2 AND s.author_id <> $2
FOR UPDATE OF s
''',
          variables: [
            Variable.withString(revisionId),
            Variable.withString(subjectId),
          ],
        )
        .getSingleOrNull();
    if (locked == null) throw const IdNotFoundException();
    // Participant and steward writes take the hierarchy lock. Keep the same
    // hierarchy-before-pair order as block, then re-read in a fresh snapshot.
    if (locked.readNullable<String>('request_id') != null) {
      await _db.customStatement(
        'SELECT public.beacon_hierarchy_acquire_mutation_lock()',
      );
    }
    await _db.customStatement(
      r'SELECT public.user_block_pair_lock($1, $2)',
      [locked.read<String>('author_id'), subjectId],
    );
    final row = await _db
        .customSelect(
          '''
$statementRevisionSelect
WHERE s.id = \$1 AND s.withdrawn_at IS NULL
  AND ((NOT \$3 AND r.id = s.current_revision_id) OR
       (\$3 AND r.id = \$4 AND (r.id = s.published_revision_id OR d.removed_at IS NOT NULL)))
  AND (d.decision IS NOT NULL OR r.created_at > \$2::timestamptz)
FOR SHARE OF r
''',
          variables: [
            Variable.withString(locked.read<String>('id')),
            pendingCutoff(),
            Variable.withBool(forRemoval),
            Variable.withString(revisionId),
          ],
        )
        .getSingleOrNull();
    if (row == null) throw const IdNotFoundException();
    return (
      current: statementRevisionFromRow(row),
      removed: row.read<bool>('removed'),
    );
  }

  @override
  Future<void> removeApproval(String revisionId) => _db.customStatement(
    r'''
UPDATE public.statement_decision SET removed_at = now()
WHERE revision_id = $1 AND decision = 'approved' AND removed_at IS NULL
''',
    [revisionId],
  );

  @override
  Future<void> decide({
    required String statementId,
    required String revisionId,
    required String decision,
  }) async {
    final inserted = await _db.customUpdate(
      r'''
INSERT INTO public.statement_decision (statement_id, revision_id, decision)
SELECT statement_id, id, $3 FROM public.statement_revision
WHERE statement_id = $1 AND id = $2 AND created_at > $4::timestamptz
''',
      variables: [
        Variable.withString(statementId),
        Variable.withString(revisionId),
        Variable.withString(decision),
        pendingCutoff(),
      ],
    );
    if (inserted == 0) throw const IdNotFoundException();
    await _deliver(statementId);
  }

  /// Updates the Activity of both people with the change that caused it.
  Future<void> _deliver(String statementId) =>
      StatementReviewDeliveryRepository(_db).reconcileStatement(statementId);

  @override
  Future<void> respond({
    required String statementId,
    required String revisionId,
    required String? text,
  }) => _privateWrite(() async {
    await _db.customStatement(
      r'INSERT INTO public.statement_response (statement_id, revision_id, body) VALUES ($1, $2, $3)',
      [statementId, revisionId, text],
    );
    await _deliver(statementId);
  });

  @override
  Future<StatementResponse?> findResponse({
    required String authorId,
    required String responseId,
  }) async {
    final row = await _db
        .customSelect(
          '''
SELECT r.id AS revision_id, s.author_id, s.subject_id, r.body, d.decision,
       response.body AS note
FROM public.statement_response response
JOIN public.statement_decision d USING (statement_id, revision_id)
JOIN public.statement_revision r ON r.id = response.revision_id
JOIN public.attributed_statement s ON s.id = response.statement_id
WHERE s.author_id = \$1 AND s.subject_id IS NOT NULL
  AND (r.id = \$2 OR r.id = (
    SELECT n.target_entity_id FROM public.notification_outbox n
    WHERE n.id = \$2 AND n.account_id = \$1
      AND n.presentation_key = '$kStatementResponsePresentationKey'
  ))
''',
          variables: [
            Variable.withString(authorId),
            Variable.withString(responseId),
          ],
        )
        .getSingleOrNull();
    if (row == null) return null;
    return StatementResponse(
      revisionId: row.read<String>('revision_id'),
      authorId: row.read<String>('author_id'),
      subjectId: row.read<String>('subject_id'),
      text: row.read<String>('body'),
      outcome: StatementOutcome.values.byName(row.read<String>('decision')),
      note: row.readNullable<String>('note') ?? '',
    );
  }

  @override
  Future<String?> readResponse({
    required String revisionId,
    required String viewerId,
  }) async {
    final row = await _db
        .customSelect(
          r'''
SELECT r.body FROM public.statement_response r
JOIN public.attributed_statement s ON s.id = r.statement_id
WHERE r.revision_id = $1 AND s.author_id = $2
''',
          variables: [
            Variable.withString(revisionId),
            Variable.withString(viewerId),
          ],
        )
        .getSingleOrNull();
    return row?.readNullable<String>('body');
  }

  @override
  Future<bool> withdraw({
    required String statementId,
    required String actorId,
  }) => _db.withJoinedTransaction(() async {
    await _lockAuthor(actorId);
    final withdrawn = await _db
        .customSelect(
          r'''
WITH withdrawn AS (
  UPDATE public.attributed_statement SET withdrawn_at = now()
  WHERE id = $1 AND author_id = $2 AND withdrawn_at IS NULL
  RETURNING id, current_revision_id
)
INSERT INTO public.statement_change (statement_id, revision_id, kind)
SELECT id, current_revision_id, 'withdrawn' FROM withdrawn
RETURNING statement_id
''',
          variables: [
            Variable.withString(statementId),
            Variable.withString(actorId),
          ],
        )
        .get();
    await _deliver(statementId);
    return withdrawn.isNotEmpty;
  });
}
