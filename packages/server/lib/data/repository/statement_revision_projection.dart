import 'package:drift/drift.dart' show QueryRow;
import 'package:drift_postgres/drift_postgres.dart' show PgTypes;

import 'package:tentura_server/domain/port/statement_repository_port.dart';

/// Shared by storage reads and the authorized batch. Never project responses.
const statementRevisionSelect = '''
SELECT s.id, s.author_id, s.subject_id, s.withdrawn_at, r.id AS revision_id,
       r.revision_number, r.body, r.request_id, d.decision, d.decided_at
FROM public.attributed_statement s
JOIN public.statement_revision r ON r.statement_id = s.id
LEFT JOIN public.statement_decision d ON d.statement_id = s.id AND d.revision_id = r.id
''';

StatementRevisionView statementRevisionFromRow(QueryRow row) {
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
