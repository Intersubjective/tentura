/// The stored current revision must still match both supplied identities.
typedef StatementCandidate = ({
  String authorId,
  String subjectId,
  String revisionId,
});

typedef StatementIds = ({String statementId, String revisionId});

typedef StatementRequest = ({String beaconId, String title});

// Rolling submission policy (docs/plans/statement-search/policy.json).
const statementAuthorLimit = 30;
const statementPairLimit = 15;
const statementPairWindow = Duration(days: 30);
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

enum SearchQuoteSource { published, ownUnapproved, ownNote }

/// The fields ranking and quotation need, without a review decision. For a
/// note the two opaque search keys are namespaced, not editable statement IDs.
abstract interface class SearchPassage {
  String get statementId;
  String get revisionId;
  String get authorId;
  String get subjectId;
  String get text;
  String? get requestId;
  String? get requestTitle;
  SearchQuoteSource get source;
}

final class OwnNotePassage implements SearchPassage {
  const OwnNotePassage({
    required this.statementId,
    required this.revisionId,
    required this.authorId,
    required this.subjectId,
    required this.text,
  });

  @override
  final String statementId;
  @override
  final String revisionId;
  @override
  final String authorId;
  @override
  final String subjectId;
  @override
  final String text;
  @override
  String? get requestId => null;
  @override
  String? get requestTitle => null;
  @override
  SearchQuoteSource get source => SearchQuoteSource.ownNote;
}

/// Only an authorized reader projection can carry a Request title. The
/// stored ID is never copied independently of the visible association.
final class VisibleStatementRevision extends StatementRevisionView
    implements SearchPassage {
  VisibleStatementRevision(
    StatementRevisionView revision,
    StatementRequest? request, {
    this.removed = false,
  }) : requestTitle = request?.title,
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

  @override
  final String? requestTitle;
  final bool removed;

  @override
  SearchQuoteSource get source =>
      !removed && review?.outcome == StatementOutcome.approved
      ? SearchQuoteSource.published
      : SearchQuoteSource.ownUnapproved;
}

/// A return note together with what it answers, for the statement's author
/// alone. It carries no Request, whose access is a separate question.
final class StatementResponse {
  const StatementResponse({
    required this.revisionId,
    required this.authorId,
    required this.subjectId,
    required this.text,
    required this.outcome,
    required this.note,
  });

  final String revisionId;
  final String authorId;
  final String subjectId;

  /// The wording that was reviewed, even if the statement was edited later.
  final String text;
  final StatementOutcome outcome;
  final String note;
}

enum OwnStatementStatus { submitted, published }

/// All an author learns about a submission. It deliberately carries no
/// review, delivery or visibility state.
base class StatementReceipt {
  const StatementReceipt({
    required this.statementId,
    required this.revisionId,
    required this.subjectId,
    required this.status,
    required this.submittedAt,
  });

  final String statementId;
  final String revisionId;

  /// The reference the author supplied, whether or not it is an account.
  final String subjectId;
  final OwnStatementStatus status;
  final DateTime submittedAt;

  /// A published self-description awaits no review, so it does not expire.
  DateTime? get expiresAt => switch (status) {
    OwnStatementStatus.submitted => submittedAt.add(statementPendingExpiry),
    OwnStatementStatus.published => null,
  };
}

final class OwnStatement extends StatementReceipt {
  OwnStatement(
    StatementReceipt receipt, {
    required this.text,
    required this.request,
    this.decision,
    this.earlierPublishedRevisionId,
  }) : super(
         statementId: receipt.statementId,
         revisionId: receipt.revisionId,
         subjectId: receipt.subjectId,
         status: receipt.status,
         submittedAt: receipt.submittedAt,
       );

  final StatementOutcome? decision;
  final String? earlierPublishedRevisionId;
  final String text;

  /// Absent when the pair no longer shares the linked Request.
  final StatementRequest? request;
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
  /// Self-publications have their own daily count, without the pair limit that protects other people.
  Future<void> reserveSubmission({
    required String authorId,
    required String subjectId,
    required String submissionKey,
  });

  /// Makes the author's other writes wait for the current transaction, then
  /// returns what an earlier one with this key has saved.
  Future<StatementReceipt?> findSubmission({
    required String authorId,
    required String submissionKey,
  });

  Future<StatementReceipt> readReceipt(String revisionId);

  /// Current, not withdrawn, newest submission first.
  Future<List<OwnStatement>> listOwn(String authorId);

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

  /// Serialize author edits against a review of the same text.
  Future<StatementRevisionView?> lockForEdit({
    required String statementId,
    required String authorId,
  });
  Future<StatementRevisionView?> readRevision(String revisionId);

  /// IDs only. The visibility reader must authorize and recheck the batch.
  Future<List<StatementCandidate>> currentCandidates(String subjectId);

  /// Serialize a subject action against author writes, blocks and decisions.
  /// Removal targets the published text; decisions target the newest edit.
  Future<({StatementRevisionView current, bool removed})> lockForReview({
    required String subjectId,
    required String revisionId,
    bool forRemoval = false,
  });

  Future<void> removeApproval(String revisionId);

  Future<void> decide({
    required String statementId,
    required String revisionId,
    required String decision,
  });

  Future<void> respond({
    required String statementId,
    required String revisionId,
    required String? text,
  });

  Future<String?> readResponse({
    required String revisionId,
    required String viewerId,
  });

  /// By the ID of the reviewed revision or of its Activity receipt. The caller
  /// must still check that the two people see each other.
  Future<StatementResponse?> findResponse({
    required String authorId,
    required String responseId,
  });

  /// False when [actorId] has no such statement left to withdraw.
  Future<bool> withdraw({required String statementId, required String actorId});
}
