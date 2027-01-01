import '../../domain/entity/statement.dart';
import '../gql/_g/statement_edit.data.gql.dart';
import '../gql/_g/statement_own_list.data.gql.dart';
import '../gql/_g/statement_profile_detail.data.gql.dart';
import '../gql/_g/statement_profile_list.data.gql.dart';
import '../gql/_g/statement_publish.data.gql.dart';
import '../gql/_g/statement_response_detail.data.gql.dart';
import '../gql/_g/statement_review_detail.data.gql.dart';
import '../gql/_g/statement_review_list.data.gql.dart';
import '../gql/_g/statement_submit.data.gql.dart';

/// Each operation has its own mapper: the server does not resolve shared
/// fragments on these types.
extension StatementProfileListMapper
    on GStatementProfileListData_statementProfileList {
  ProfileStatement toEntity() => ProfileStatement(
    statementId: statementId,
    revisionId: revisionId,
    authorId: authorId,
    subjectId: subjectId,
    text: text,
    request: StatementRequest.link(id: requestId, title: requestTitle),
  );
}

extension StatementProfileDetailMapper
    on GStatementProfileDetailData_statementProfileDetail {
  ProfileStatement toEntity() => ProfileStatement(
    statementId: statementId,
    revisionId: revisionId,
    authorId: authorId,
    subjectId: subjectId,
    text: text,
    request: StatementRequest.link(id: requestId, title: requestTitle),
  );
}

extension StatementReviewListMapper
    on GStatementReviewListData_statementReviewList {
  StatementReview toEntity() => StatementReview(
    statementId: statementId,
    revisionId: revisionId,
    authorId: authorId,
    subjectId: subjectId,
    text: text,
    request: StatementRequest.link(id: requestId, title: requestTitle),
    decision: switch (decision) {
      final value? => StatementDecision.parse(value),
      null => null,
    },
  );
}

extension StatementReviewDetailMapper
    on GStatementReviewDetailData_statementReviewDetail {
  StatementReview toEntity() => StatementReview(
    statementId: statementId,
    revisionId: revisionId,
    authorId: authorId,
    subjectId: subjectId,
    text: text,
    request: StatementRequest.link(id: requestId, title: requestTitle),
    decision: switch (decision) {
      final value? => StatementDecision.parse(value),
      null => null,
    },
  );
}

extension StatementResponseMapper
    on GStatementResponseDetailData_statementResponseDetail {
  StatementResponse toEntity() => StatementResponse(
    revisionId: revisionId,
    subjectId: subjectId,
    text: text,
    decision: StatementDecision.parse(decision),
    note: note,
  );
}

extension OwnStatementMapper on GStatementOwnListData_statementOwnList {
  OwnStatement toEntity() => OwnStatement(
    statementId: statementId,
    revisionId: revisionId,
    subjectId: subjectId,
    text: text,
    status: OwnStatementStatus.values.byName(status),
    earlierPublishedRevisionId: earlierPublishedRevisionId,
    decision: decision == null ? null : StatementDecision.parse(decision!),
    submittedAt: DateTime.parse(submittedAt),
    expiresAt: _dateOrNull(expiresAt),
    request: StatementRequest.link(id: requestId, title: requestTitle),
  );
}

extension StatementSubmitMapper on GStatementSubmitData_statementSubmit {
  StatementReceipt toEntity() => StatementReceipt(
    statementId: statementId,
    revisionId: revisionId,
    subjectId: subjectId,
    receipt: OwnStatementStatus.values.byName(receipt),
    submittedAt: DateTime.parse(submittedAt),
    expiresAt: _dateOrNull(expiresAt),
  );
}

extension StatementPublishMapper on GStatementPublishData_statementPublish {
  StatementReceipt toEntity() => StatementReceipt(
    statementId: statementId,
    revisionId: revisionId,
    subjectId: subjectId,
    receipt: OwnStatementStatus.values.byName(receipt),
    submittedAt: DateTime.parse(submittedAt),
    expiresAt: _dateOrNull(expiresAt),
  );
}

extension StatementEditMapper on GStatementEditData_statementEdit {
  StatementReceipt toEntity() => StatementReceipt(
    statementId: statementId,
    revisionId: revisionId,
    subjectId: subjectId,
    receipt: OwnStatementStatus.values.byName(receipt),
    submittedAt: DateTime.parse(submittedAt),
    expiresAt: _dateOrNull(expiresAt),
  );
}

DateTime? _dateOrNull(String? value) =>
    value == null ? null : DateTime.parse(value);
