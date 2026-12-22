import 'package:drift_postgres/drift_postgres.dart' show PgTypes;
import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';
import 'package:tentura_server/utils/id.dart';

import '../database/db_pipeline_trace.dart';
import '../database/postgres_advisory_lock.dart';
import '../database/tentura_db.dart';

@LazySingleton(as: StatementRepositoryPort)
final class StatementRepository implements StatementRepositoryPort {
  const StatementRepository(this._db);

  final TenturaDb _db;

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
  (id, statement_id, author_id, submission_key, revision_number, body, request_id)
VALUES ($1, $2, $3, $4, $5, $6, $7)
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
  Future<StatementRevisionView?> readCurrent(String statementId) =>
      _read(r's.id = $1 AND r.id = s.current_revision_id', statementId);

  @override
  Future<StatementRevisionView?> readRevision(String revisionId) =>
      _read(r'r.id = $1', revisionId);

  Future<StatementRevisionView?> _read(String predicate, String id) async {
    final row = await _db
        .customSelect(
          '''
SELECT s.id, s.author_id, s.subject_id, s.withdrawn_at, r.id AS revision_id,
       r.revision_number, r.body, r.request_id, d.decision, d.decided_at
FROM public.attributed_statement s
JOIN public.statement_revision r ON r.statement_id = s.id
LEFT JOIN public.statement_decision d ON d.statement_id = s.id AND d.revision_id = r.id
WHERE $predicate
''',
          variables: [Variable.withString(id)],
        )
        .getSingleOrNull();
    if (row == null) return null;
    final decision = row.readNullable<String>('decision');
    return StatementRevisionView(
      statementId: row.read<String>('id'),
      revisionId: row.read<String>('revision_id'),
      authorId: row.read<String>('author_id'),
      subjectId: row.read<String>('subject_id'),
      revisionNumber: row.read<int>('revision_number'),
      text: row.read<String>('body'),
      requestId: row.readNullable<String>('request_id'),
      withdrawnAt: row
          .readNullableWithType(PgTypes.timestampWithTimezone, 'withdrawn_at')
          ?.dateTime,
      review: decision == null
          ? null
          : (
              outcome: StatementOutcome.values.byName(decision),
              at: row
                  .readWithType(PgTypes.timestampWithTimezone, 'decided_at')
                  .dateTime,
            ),
    );
  }

  @override
  Future<void> decide({
    required String statementId,
    required String revisionId,
    required String decision,
  }) => _db.customStatement(
    r'INSERT INTO public.statement_decision (statement_id, revision_id, decision) VALUES ($1, $2, $3)',
    [statementId, revisionId, decision],
  );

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
