import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/statement_moderation_port.dart';
import 'package:tentura_server/utils/id.dart';

import '../database/tentura_db.dart';
import 'statement_review_delivery_repository.dart';

@LazySingleton(as: StatementModerationPort)
final class StatementModerationRepository implements StatementModerationPort {
  const StatementModerationRepository(this._db);

  final TenturaDb _db;

  @override
  Future<String> saveCopy({
    required String revisionId,
    required String kind,
  }) async {
    // Snapshot the actual source, never text supplied by a reporter. A retry
    // returns the same evidence without extending its retention period.
    if (kind != 'statement' && kind != 'response') {
      throw const IdWrongException();
    }
    final saved = await _db
        .customSelect(
          r'''
INSERT INTO public.statement_report_copy AS evidence (id, revision_id, kind, body)
SELECT $1, $2, $3, body FROM (
  SELECT body FROM public.statement_revision
  WHERE id = $2 AND $3 = 'statement'
  UNION ALL
  SELECT body FROM public.statement_response
  WHERE revision_id = $2 AND $3 = 'response'
) original
ON CONFLICT (revision_id, kind) DO UPDATE SET id = evidence.id
RETURNING id
''',
          variables: [
            Variable.withString(generateId('C')),
            Variable.withString(revisionId),
            Variable.withString(kind),
          ],
        )
        .getSingleOrNull();
    if (saved == null) throw const IdNotFoundException();
    return saved.read<String>('id');
  }

  @override
  Future<StatementEvidence?> readCopy(String copyId) async {
    final row = await (_db.select(
      _db.statementReportCopies,
    )..where((t) => t.id.equals(copyId))).getSingleOrNull();
    if (row == null) return null;
    return StatementEvidence(
      revisionId: row.revisionId,
      kind: row.kind,
      text: row.body,
      createdAt: row.createdAt.dateTime,
    );
  }

  @override
  Future<void> deleteExpired(DateTime now) => _db.withTransaction(() async {
    final cutoff = now
        .toUtc()
        .subtract(const Duration(days: 90))
        .toIso8601String();
    final authors = await _db.customWriteReturning(
      r'''
WITH expired AS (
  DELETE FROM public.statement_response WHERE created_at <= $1::timestamptz
  RETURNING statement_id
)
SELECT DISTINCT s.author_id FROM expired
JOIN public.attributed_statement s ON s.id = expired.statement_id
''',
      variables: [Variable.withString(cutoff)],
    );
    await _db.customStatement(
      r'DELETE FROM public.statement_report_copy WHERE created_at <= $1::timestamptz',
      [cutoff],
    );
    await StatementReviewDeliveryRepository(
      _db,
    ).reconcile(authors.map((row) => row.read<String>('author_id')));
  });
}
