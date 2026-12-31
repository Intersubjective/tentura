import 'package:freezed_annotation/freezed_annotation.dart';

part 'statement.freezed.dart';

/// What the subject decided about one revision, by its wire name.
extension type const StatementDecision._(String name) {
  static const approved = StatementDecision._('approved');
  static const declined = StatementDecision._('declined');

  static StatementDecision parse(String value) => switch (value) {
    'approved' => approved,
    'declined' => declined,
    _ => throw FormatException('Unknown statement decision', value),
  };
}

/// Stable submission receipt, separate from the current revision decision.
enum OwnStatementStatus { submitted, published }

/// A shared Request (internally: Beacon) that a statement can link to.
@freezed
abstract class StatementRequest with _$StatementRequest {
  const factory StatementRequest({
    required String id,
    required String title,
  }) = _StatementRequest;

  const StatementRequest._();

  /// The server hides a link by leaving it out; half a link is no link.
  static StatementRequest? link({String? id, String? title}) =>
      id == null || title == null
      ? null
      : StatementRequest(id: id, title: title);
}

/// A published statement as other people see it on the subject's profile.
@freezed
abstract class ProfileStatement with _$ProfileStatement {
  const factory ProfileStatement({
    required String statementId,
    required String revisionId,
    required String authorId,
    required String subjectId,
    required String text,
    StatementRequest? request,
  }) = _ProfileStatement;

  const ProfileStatement._();

  String? get requestId => request?.id;
  String? get requestTitle => request?.title;

  bool get isSelfDescription => authorId == subjectId;
}

/// A statement about the signed-in account; [decision] is null until made.
@freezed
abstract class StatementReview with _$StatementReview {
  const factory StatementReview({
    required String statementId,
    required String revisionId,
    required String authorId,
    required String subjectId,
    required String text,
    StatementRequest? request,
    StatementDecision? decision,
  }) = _StatementReview;

  const StatementReview._();

  String? get requestId => request?.id;
  String? get requestTitle => request?.title;
}

/// The subject's answer to the author, with the return note.
@freezed
abstract class StatementResponse with _$StatementResponse {
  const factory StatementResponse({
    required String revisionId,
    required String subjectId,
    required String text,
    required StatementDecision decision,
    required String note,
  }) = _StatementResponse;
}

/// A statement the signed-in account wrote.
@freezed
abstract class OwnStatement with _$OwnStatement {
  const factory OwnStatement({
    required String statementId,
    required String revisionId,
    required String subjectId,
    required String text,
    required OwnStatementStatus status,
    required DateTime submittedAt,
    StatementDecision? decision,
    DateTime? expiresAt,
    StatementRequest? request,
  }) = _OwnStatement;

  const OwnStatement._();

  bool get canEdit => decision != StatementDecision.approved;

  bool awaitsReview(DateTime now) =>
      status == OwnStatementStatus.submitted &&
      decision == null &&
      (expiresAt?.isAfter(now) ?? true);

  String? get requestId => request?.id;
  String? get requestTitle => request?.title;
}

/// The server's confirmation that it accepted a revision.
@freezed
abstract class StatementReceipt with _$StatementReceipt {
  const factory StatementReceipt({
    required String statementId,
    required String revisionId,
    required String subjectId,
    required OwnStatementStatus receipt,
    required DateTime submittedAt,
    DateTime? expiresAt,
  }) = _StatementReceipt;
}

/// One submission. Sending the same object again repeats the same submission:
/// the server recognizes it by [submissionKey].
///
/// Without a [subjectId] it is the author's self-description, which is
/// published at once. Any other waits for the subject's approval.
///
/// With a [base] it replaces that revision of the author's statement.
@freezed
abstract class StatementSubmission with _$StatementSubmission {
  const factory StatementSubmission({
    required String submissionKey,
    required String? subjectId,
    required String text,
    String? requestId,
    OwnStatement? base,
  }) = _StatementSubmission;
}
