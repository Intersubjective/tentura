import 'package:drift/drift.dart';
import 'package:drift_postgres/drift_postgres.dart';

import 'beacons.dart';
import 'users.dart';

// Composite foreign keys and the deferred current pointer are enforced in SQL,
// as is exactly one of subjectId and unavailableSubjectId.
class AttributedStatements extends Table {
  late final id = text()();
  @ReferenceName('statementAuthor')
  late final authorId = text().references(
    Users,
    #id,
    onDelete: KeyAction.cascade,
  )();
  @ReferenceName('statementSubject')
  late final subjectId = text().nullable().references(
    Users,
    #id,
    onDelete: KeyAction.cascade,
  )();
  late final unavailableSubjectId = text().nullable()();
  late final currentRevisionId = text()();
  late final publishedRevisionId = text().nullable()();
  late final withdrawnAt = customType(
    PgTypes.timestampWithTimezone,
  ).nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {id, authorId},
  ];

  @override
  String get tableName => 'attributed_statement';
}

mixin _CreatedAt on Table {
  late final createdAt = customType(
    PgTypes.timestampWithTimezone,
  ).withDefault(const CustomExpression('now()'))();
}

class StatementRevisions extends Table with _CreatedAt {
  late final id = text()();
  late final statementId = text()();
  late final authorId = text()();
  late final submissionKey = text()();
  late final revisionNumber = integer()();
  late final body = text()();
  late final requestId = text().nullable().references(
    Beacons,
    #id,
    onDelete: KeyAction.setNull,
  )();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {statementId, id},
    {statementId, revisionNumber},
    {authorId, submissionKey},
  ];

  @override
  String get tableName => 'statement_revision';
}

mixin _RevisionKey on Table {
  late final statementId = text()();
  late final revisionId = text()();

  @override
  Set<Column<Object>> get primaryKey => {statementId, revisionId};
}

class StatementDecisions extends Table with _RevisionKey {
  late final sharedWithAuthor = boolean().withDefault(const Constant(true))();
  late final removedAt = customType(PgTypes.timestampWithTimezone).nullable()();
  late final decision = text()();
  late final decidedAt = customType(
    PgTypes.timestampWithTimezone,
  ).withDefault(const CustomExpression('now()'))();

  @override
  String get tableName => 'statement_decision';
}

/// One document for each current, non-withdrawn revision. SQL maintains the
/// composite FK and keys; the search reader enforces publication or authorship.
class StatementDocuments extends Table with _RevisionKey {
  late final keys = customType(PgTypes.textArray)();

  @override
  String get tableName => 'statement_lexical';
}

class StatementResponses extends Table with _RevisionKey, _CreatedAt {
  late final body = text().nullable()();

  @override
  String get tableName => 'statement_response';
}

class StatementChanges extends Table with _CreatedAt {
  late final statementId = text()();
  late final revisionId = text()();
  late final kind = text()();

  @override
  Set<Column<Object>> get primaryKey => {statementId, revisionId, kind};

  @override
  String get tableName => 'statement_change';
}

class StatementReportCopies extends Table with _CreatedAt {
  late final id = text()();
  late final revisionId = text()();
  late final kind = text()();
  late final body = text()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {revisionId, kind},
  ];

  @override
  String get tableName => 'statement_report_copy';
}

class StatementReservations extends Table with _CreatedAt {
  @ReferenceName('reservationAuthor')
  late final authorId = text().references(
    Users,
    #id,
    onDelete: KeyAction.cascade,
  )();
  late final submissionKey = text()();
  @ReferenceName('reservationSubject')
  late final subjectId = text().nullable().references(
    Users,
    #id,
    onDelete: KeyAction.cascade,
  )();

  late final unavailableSubjectId = text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {authorId, submissionKey};

  @override
  String get tableName => 'statement_reservation';
}

/// Revisions already covered by an email review summary.
class StatementReviewDigestReceipts extends Table {
  late final revisionId = text().references(
    StatementRevisions,
    #id,
    onDelete: KeyAction.cascade,
  )();

  @override
  Set<Column<Object>> get primaryKey => {revisionId};

  @override
  String get tableName => 'statement_review_digest_receipt';
}
