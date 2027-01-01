import 'package:clock/clock.dart';
import 'package:drift/drift.dart' show QueryRow, Variable;
import 'package:drift_postgres/drift_postgres.dart' show PgDateTime, PgTypes;

import 'package:tentura_server/domain/port/statement_repository_port.dart';

Variable<PgDateTime> statementTime(DateTime time) =>
    Variable(PgDateTime(time), PgTypes.timestampWithTimezone);

Variable<PgDateTime> pendingCutoff([DateTime? now]) => statementTime(
  (now ?? clock.now()).toUtc().subtract(statementPendingExpiry),
);

/// Shared by the Activity projection and digest. Callers apply the expiry
/// cutoff at the time of the read and check the pair's live visibility.
const undecidedReview = '''
  s.subject_id <> s.author_id
  AND s.withdrawn_at IS NULL
  AND NOT EXISTS (
    SELECT 1 FROM public.statement_decision d WHERE d.revision_id = r.id
  )
''';

/// Whether `s.author_id` and `s.subject_id` share the Request `b`. Membership
/// excludes drafts, deletions and nonparticipants, but survives closure.
const sharedRequestPredicate = '''
  b.kind = 0
  AND EXISTS (SELECT 1 FROM public.beacon_member m
              WHERE m.beacon_id = b.id AND m.user_id = s.author_id)
  AND EXISTS (SELECT 1 FROM public.beacon_member m
              WHERE m.beacon_id = b.id AND m.user_id = s.subject_id)
  AND public.beacon_can_read_content(b.id, s.author_id)
  AND public.beacon_can_read_content(b.id, s.subject_id)
''';

const _revisionColumns = '''
SELECT s.id, s.author_id, s.withdrawn_at, r.id AS revision_id,
       COALESCE(s.subject_id, s.unavailable_subject_id) AS subject_id,
       r.revision_number, r.body, r.created_at, d.decision, d.decided_at''';

const _revisionTables = '''
FROM public.attributed_statement s
JOIN public.statement_revision r ON r.statement_id = s.id
LEFT JOIN public.statement_decision d ON d.statement_id = s.id AND d.revision_id = r.id
''';

/// Storage needs the original identifier for revalidation, never the title.
const statementRevisionSelect =
    '$_revisionColumns, r.request_id, d.removed_at IS NOT NULL AS removed $_revisionTables';

/// Projects only the ID and title of a Request that the pair still shares and
/// the reader, bind 1, can read.
const visibleStatementSelect =
    '''
$_revisionColumns, d.removed_at IS NOT NULL AS removed, $_visibleRequest
''';

const ownStatementSelect =
    '''
$_revisionColumns, COALESCE(d.shared_with_author, false) AS shared,
NULLIF(s.published_revision_id, r.id) AS earlier_published_revision_id, $_visibleRequest
''';

const _visibleRequest =
    '''b.id AS request_id, b.title AS request_title
$_revisionTables
LEFT JOIN public.beacon b ON b.id = r.request_id
  AND $sharedRequestPredicate
  AND public.beacon_can_read_content(b.id, \$1)
''';

VisibleStatementRevision visibleStatementFromRow(QueryRow row) =>
    VisibleStatementRevision(
      statementRevisionFromRow(row),
      statementRequestFromRow(row),
      removed: row.read<bool>('removed'),
    );

StatementRequest? statementRequestFromRow(QueryRow row) {
  final id = row.readNullable<String>('request_id');
  return id == null
      ? null
      : (beaconId: id, title: row.read<String>('request_title'));
}

StatementReceipt statementReceiptFromRow(QueryRow row) {
  final subjectId = row.read<String>('subject_id');
  return StatementReceipt(
    statementId: row.read<String>('id'),
    revisionId: row.read<String>('revision_id'),
    subjectId: subjectId,
    status: subjectId == row.read<String>('author_id')
        ? OwnStatementStatus.published
        : OwnStatementStatus.submitted,
    submittedAt: row
        .readWithType(PgTypes.timestampWithTimezone, 'created_at')
        .dateTime,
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
