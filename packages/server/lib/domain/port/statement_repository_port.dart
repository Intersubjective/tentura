typedef StatementIds = ({String statementId, String revisionId});

typedef StatementRequest = ({String beaconId, String title});

// Rolling submission policy (docs/plans/statement-search/policy.json).
const statementAuthorLimit = 10;
const statementPairLimit = 3;
const statementPairWindow = Duration(days: 30);
const statementCooldown = Duration(days: 7);
const statementPendingExpiry = Duration(days: 30);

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

/// Only an authorized reader projection can carry a Request title. The
/// stored ID is never copied independently of the visible association.
final class VisibleStatementRevision extends StatementRevisionView {
  VisibleStatementRevision(
    StatementRevisionView revision,
    StatementRequest? request,
  ) : requestTitle = request?.title,
      super(
        statementId: revision.statementId,
        revisionId: revision.revisionId,
        authorId: revision.authorId,
        subjectId: revision.subjectId,
        revisionNumber: revision.revisionNumber,
        text: revision.text,
        requestId: request?.beaconId,
        withdrawnAt: revision.withdrawnAt,
        review: revision.review,
      );

  final String? requestTitle;
}

/// Internal storage primitives. Callers authorize the subject's decision and
/// optional response together in the same unit of work.
abstract interface class StatementRepositoryPort {
  /// Unlike profile contexts, includes closed Requests and never Posts.
  Future<List<StatementRequest>> sharedRequests({
    required String authorId,
    required String subjectId,
  });

  /// Rechecks participation and current access, including for previously
  /// selected links. No link requires no collaboration.
  Future<StatementRequest?> validateRequest({
    required String authorId,
    required String subjectId,
    required String? requestId,
  });

  /// Reserve once per author/key, in the same transaction as the revision.
  /// Neither the decision nor the social graph affects this allowance.
  Future<void> reserveSubmission({
    required String authorId,
    required String subjectId,
    required String submissionKey,
  });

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
