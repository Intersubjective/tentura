import '../entity/statement.dart';

/// The server's statement operations, one method each, without the
/// `statement` prefix. The server takes the actor from the session.
///
/// A write is never repeated on its own. A write that names a revision throws
/// `StatementRevisionStaleException` when that revision is no longer current.
abstract interface class StatementRepositoryPort {
  Future<List<ProfileStatement>> profileList({required String subjectId});

  Future<ProfileStatement> profileDetail({required String revisionId});

  Future<List<OwnStatement>> ownList();

  /// Requests the account and [subjectId] took part in, in server order.
  Future<List<StatementRequest>> sharedRequests({required String subjectId});

  Future<List<StatementReview>> reviewList();

  Future<StatementReview> reviewDetail({required String revisionId});

  Future<StatementResponse> responseDetail({required String responseId});

  Future<StatementReceipt> submit({
    required String subjectId,
    required String text,
    required String submissionKey,
    String? requestId,
  });

  /// Publishes a self-description, or a new revision of [statementId].
  Future<StatementReceipt> publish({
    required String text,
    required String submissionKey,
    String? statementId,
    String? baseRevisionId,
    String? requestId,
  });

  Future<StatementReceipt> edit({
    required String statementId,
    required String baseRevisionId,
    required String text,
    required String submissionKey,
    String? requestId,
  });

  Future<void> withdraw({required String statementId});

  Future<void> decide({
    required String revisionId,
    required StatementDecision decision,
    String? note,
  });

  Future<void> remove({required String revisionId});

  Future<void> report({required String revisionId});

  /// Reports the return note attached to a decision.
  Future<void> responseReport({required String revisionId});
}
