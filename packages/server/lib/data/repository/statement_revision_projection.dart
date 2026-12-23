import 'package:clock/clock.dart';
import 'package:drift/drift.dart' show QueryRow, Variable;
import 'package:drift_postgres/drift_postgres.dart' show PgDateTime, PgTypes;

import 'package:tentura_server/domain/port/statement_repository_port.dart';

Variable<PgDateTime> statementTime(DateTime time) =>
    Variable(PgDateTime(time), PgTypes.timestampWithTimezone);

Variable<PgDateTime> pendingCutoff() =>
    statementTime(clock.now().toUtc().subtract(statementPendingExpiry));

/// Only repository-owned SQL expressions, never caller input. Membership
/// excludes drafts, deletions and nonparticipants, but survives closure.
const sharedRequestsByAuthorAndSubject = r'''
  b.kind = 0
  AND EXISTS (SELECT 1 FROM public.beacon_member m
              WHERE m.beacon_id = b.id AND m.user_id = $1)
  AND EXISTS (SELECT 1 FROM public.beacon_member m
              WHERE m.beacon_id = b.id AND m.user_id = $2)
  AND public.beacon_can_read_content(b.id, $1)
  AND public.beacon_can_read_content(b.id, $2)
''';

const _sharedRequestsByStatementParties = '''
  b.kind = 0
  AND EXISTS (SELECT 1 FROM public.beacon_member m
              WHERE m.beacon_id = b.id AND m.user_id = s.author_id)
  AND EXISTS (SELECT 1 FROM public.beacon_member m
              WHERE m.beacon_id = b.id AND m.user_id = s.subject_id)
  AND public.beacon_can_read_content(b.id, s.author_id)
  AND public.beacon_can_read_content(b.id, s.subject_id)
''';

/// Storage needs the original identifier for revalidation, never the title.
const statementRevisionSelect = '''
SELECT s.id, s.author_id, s.subject_id, s.withdrawn_at, r.id AS revision_id,
       r.revision_number, r.body, r.request_id, d.decision, d.decided_at
FROM public.attributed_statement s
JOIN public.statement_revision r ON r.statement_id = s.id
LEFT JOIN public.statement_decision d ON d.statement_id = s.id AND d.revision_id = r.id
''';

/// The authorized batch projects only the ID and title from the filtered join.
const statementRevisionSelectForReader = '''
SELECT s.id, s.author_id, s.subject_id, s.withdrawn_at, r.id AS revision_id,
       r.revision_number, r.body, b.id AS request_id, b.title AS request_title, d.decision, d.decided_at
FROM public.attributed_statement s
JOIN public.statement_revision r ON r.statement_id = s.id
LEFT JOIN public.statement_decision d ON d.statement_id = s.id AND d.revision_id = r.id
LEFT JOIN public.beacon b ON b.id = r.request_id
  AND $_sharedRequestsByStatementParties
  AND public.beacon_can_read_content(b.id, \$1)
''';

VisibleStatementRevision visibleStatementFromRow(QueryRow row) {
  final revision = statementRevisionFromRow(row);
  final id = revision.requestId;
  return VisibleStatementRevision(
    revision,
    id == null
        ? null
        : (beaconId: id, title: row.read<String>('request_title')),
  );
}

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
