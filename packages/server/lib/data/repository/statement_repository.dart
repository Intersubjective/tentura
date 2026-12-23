import 'package:clock/clock.dart';
import 'package:drift_postgres/drift_postgres.dart' show PgDateTime;
import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';
import 'package:tentura_server/utils/id.dart';

import '../database/db_pipeline_trace.dart';
import '../database/postgres_advisory_lock.dart';
import '../database/tentura_db.dart';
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
    final rows = id == null
        ? await _db
              .customSelect(
                '''
SELECT b.id, b.title FROM public.beacon b
WHERE $sharedRequestsByAuthorAndSubject
ORDER BY b.created_at DESC, b.id
''',
                variables: [
                  Variable.withString(authorId),
                  Variable.withString(subjectId),
                ],
              )
              .get()
        : await _db
              .customSelect(
                '''
SELECT b.id, b.title FROM public.beacon b
WHERE $sharedRequestsByAuthorAndSubject
  AND b.id = \$3
''',
                variables: [
                  Variable.withString(authorId),
                  Variable.withString(subjectId),
                  Variable.withString(id),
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
    await lockAdvisoryScope(_db, 'statement:$authorId');
    final reservations = _db.statementReservations;
    final previous =
        await (_db.select(reservations)..where(
              (r) =>
                  r.authorId.equals(authorId) &
                  r.submissionKey.equals(submissionKey),
            ))
            .getSingleOrNull();
    if (previous != null) {
      if (previous.subjectId != subjectId) throw const IdWrongException();
      return;
    }
    final now = clock.now().toUtc();
    final counts = await _db
        .customSelect(
          r'''
SELECT count(*) FILTER (WHERE created_at > $3::timestamptz) AS daily,
       count(*) FILTER (WHERE subject_id = $2) AS pair,
       count(*) FILTER (WHERE subject_id = $2 AND created_at > $4::timestamptz) AS cooling
FROM public.statement_reservation
WHERE author_id = $1 AND created_at > $5::timestamptz
''',
          variables: [
            Variable.withString(authorId),
            Variable.withString(subjectId),
            statementTime(now.subtract(const Duration(days: 1))),
            statementTime(now.subtract(statementCooldown)),
            statementTime(now.subtract(statementPairWindow)),
          ],
        )
        .getSingle();
    if (counts.read<int>('daily') >= statementAuthorLimit ||
        counts.read<int>('pair') >= statementPairLimit ||
        counts.read<int>('cooling') != 0) {
      throw const RateLimitedException();
    }
    await _db
        .into(reservations)
        .insert(
          StatementReservationsCompanion.insert(
            authorId: authorId,
            subjectId: subjectId,
            submissionKey: submissionKey,
            createdAt: Value(PgDateTime(now)),
          ),
        );
  });

  @override
  Future<StatementIds> create({
    required String authorId,
    required String subjectId,
    required String text,
    required String submissionKey,
    String? requestId,
  }) => _submit(authorId, submissionKey, text, requestId, (revisionId) async {
    final id = generateId('S');
    await _db.customStatement(
      r'''
INSERT INTO public.attributed_statement (id, author_id, subject_id, current_revision_id)
VALUES ($1, $2, $3, $4)
''',
      [id, authorId, subjectId, revisionId],
    );
    return (statementId: id, number: 1);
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
    );
  });

  // Serialize the key lookup and ordinal allocation for one author, including
  // the first submission when there is no statement row to lock yet.
  Future<StatementIds> _submit(
    String authorId,
    String submissionKey,
    String text,
    String? requestId,
    Future<({String statementId, int number})> Function(String) pointTo,
  ) => _privateWrite(() async {
    await lockAdvisoryScope(_db, 'statement:$authorId');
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
), now()))
''',
      [
        revisionId,
        target.statementId,
        authorId,
        submissionKey,
        target.number,
        text,
        requestId,
      ],
    );
    return (statementId: target.statementId, revisionId: revisionId);
  });

  Future<T> _privateWrite<T>(Future<T> Function() write) =>
      _db.withTransaction(() async {
        await DbSpanDatabase.suppressPrivateTextLogging(_db);
        return DbSpanDatabase.withoutStatementLogging(write);
      });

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
  Future<StatementRevisionView?> readRevision(String revisionId) => _readOne(
    _db.customSelect(
      '''
$statementRevisionSelect
WHERE r.id = \$1
''',
      variables: [Variable.withString(revisionId)],
    ),
  );

  Future<StatementRevisionView?> _readOne(Selectable<QueryRow> query) async {
    final row = await query.getSingleOrNull();
    return row == null ? null : statementRevisionFromRow(row);
  }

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
  }

  @override
  Future<void> respond({
    required String statementId,
    required String revisionId,
    required String text,
  }) => _privateWrite(
    () => _db.customStatement(
      r'INSERT INTO public.statement_response (statement_id, revision_id, body) VALUES ($1, $2, $3)',
      [statementId, revisionId, text],
    ),
  );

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
    return row?.read<String>('body');
  }

  @override
  Future<void> withdraw({
    required String statementId,
    required String actorId,
  }) => _db.customStatement(
    r'''
UPDATE public.attributed_statement SET withdrawn_at = now()
WHERE id = $1 AND author_id = $2 AND withdrawn_at IS NULL
''',
    [statementId, actorId],
  );
}
