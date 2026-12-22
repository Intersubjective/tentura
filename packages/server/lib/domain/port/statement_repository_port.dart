typedef StatementIds = ({String statementId, String revisionId});

enum StatementOutcome { approved, declined }

/// Absence of a review is not a decline. Responses are deliberately not part
/// of this projection, even for an approved statement.
final class StatementRevisionView {
  const StatementRevisionView({
    required this.statementId,
    required this.revisionId,
    required this.authorId,
    required this.subjectId,
    required this.revisionNumber,
    required this.text,
    required this.requestId,
    required this.withdrawnAt,
    required this.review,
  });

  final String statementId;
  final String revisionId;
  final String authorId;
  final String subjectId;
  final int revisionNumber;
  final String text;
  final String? requestId;
  final DateTime? withdrawnAt;
  final ({StatementOutcome outcome, DateTime at})? review;

  String? get decision => review?.outcome.name;
  DateTime? get decidedAt => review?.at;
}

/// Internal storage primitives. Callers authorize the subject's decision and
/// optional response together in the same unit of work.
abstract interface class StatementRepositoryPort {
  Future<StatementIds> create({
    required String authorId,
    required String subjectId,
    required String text,
    required String submissionKey,
    String? requestId,
  });

  Future<StatementIds> revise({
    required String authorId,
    required String statementId,
    required String text,
    required String submissionKey,
    String? requestId,
  });

  Future<StatementRevisionView?> readCurrent(String statementId);
  Future<StatementRevisionView?> readRevision(String revisionId);

  Future<void> decide({
    required String statementId,
    required String revisionId,
    required String decision,
  });

  Future<void> respond({
    required String statementId,
    required String revisionId,
    required String text,
  });

  Future<String?> readResponse({
    required String revisionId,
    required String viewerId,
  });
  Future<void> withdraw({required String statementId, required String actorId});
}
