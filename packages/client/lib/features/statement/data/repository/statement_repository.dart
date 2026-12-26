import 'package:injectable/injectable.dart';

import 'package:tentura/data/service/remote_api_client/fetch_cancellation_link.dart';
import 'package:tentura/data/service/remote_api_client/remote_request_client.dart';
import 'package:tentura/data/service/remote_api_service.dart';

import '../../domain/entity/statement.dart';
import '../../domain/port/statement_repository_port.dart';
import '../gql/_g/statement_decide.req.gql.dart';
import '../gql/_g/statement_edit.req.gql.dart';
import '../gql/_g/statement_own_list.req.gql.dart';
import '../gql/_g/statement_profile_detail.req.gql.dart';
import '../gql/_g/statement_profile_list.req.gql.dart';
import '../gql/_g/statement_publish.req.gql.dart';
import '../gql/_g/statement_remove.req.gql.dart';
import '../gql/_g/statement_report.req.gql.dart';
import '../gql/_g/statement_response_detail.req.gql.dart';
import '../gql/_g/statement_response_report.req.gql.dart';
import '../gql/_g/statement_review_detail.req.gql.dart';
import '../gql/_g/statement_review_list.req.gql.dart';
import '../gql/_g/statement_shared_requests.req.gql.dart';
import '../gql/_g/statement_submit.req.gql.dart';
import '../gql/_g/statement_withdraw.req.gql.dart';
import '../model/statement_mapper.dart';

/// Every call leaves the client's fetch policy alone: it stores nothing, and
/// statement text must stay out of the shared cache.
///
/// The lists that are read again after a write or an invalidation carry a
/// [SeparateRead], so they never settle for an answer already on its way.
@LazySingleton(
  as: StatementRepositoryPort,
  env: [Environment.dev, Environment.prod],
)
final class StatementRepository implements StatementRepositoryPort {
  StatementRepository(this._remote);

  final RemoteRequestClient _remote;

  Future<TData> _send<TData, TVars>(
    String label,
    OperationRequest<TData, TVars> request,
  ) async => (await _remote.request(request).firstLinkResponse(label: label))
      .dataOrThrow(label: label);

  @override
  Future<List<ProfileStatement>> profileList({
    required String subjectId,
  }) async {
    final data = await _send(
      'StatementProfileList',
      GStatementProfileListReq(
        (b) => b
          ..context = SeparateRead.context()
          ..vars.subjectId = subjectId,
      ),
    );
    return [for (final row in data.statementProfileList) row.toEntity()];
  }

  @override
  Future<ProfileStatement> profileDetail({required String revisionId}) async {
    final data = await _send(
      'StatementProfileDetail',
      GStatementProfileDetailReq((b) => b.vars.revisionId = revisionId),
    );
    return data.statementProfileDetail.toEntity();
  }

  @override
  Future<List<OwnStatement>> ownList() async {
    final data = await _send(
      'StatementOwnList',
      GStatementOwnListReq((b) => b.context = SeparateRead.context()),
    );
    return [for (final row in data.statementOwnList) row.toEntity()];
  }

  @override
  Future<List<StatementRequest>> sharedRequests({
    required String subjectId,
  }) async {
    final data = await _send(
      'StatementSharedRequests',
      GStatementSharedRequestsReq((b) => b.vars.subjectId = subjectId),
    );
    return [
      for (final row in data.statementSharedRequests)
        StatementRequest(id: row.id, title: row.title),
    ];
  }

  @override
  Future<List<StatementReview>> reviewList() async {
    final data = await _send(
      'StatementReviewList',
      GStatementReviewListReq((b) => b.context = SeparateRead.context()),
    );
    return [for (final row in data.statementReviewList) row.toEntity()];
  }

  @override
  Future<StatementReview> reviewDetail({required String revisionId}) async {
    final data = await _send(
      'StatementReviewDetail',
      GStatementReviewDetailReq((b) => b.vars.revisionId = revisionId),
    );
    return data.statementReviewDetail.toEntity();
  }

  @override
  Future<StatementResponse> responseDetail({required String responseId}) async {
    final data = await _send(
      'StatementResponseDetail',
      GStatementResponseDetailReq((b) => b.vars.responseId = responseId),
    );
    return data.statementResponseDetail.toEntity();
  }

  @override
  Future<StatementReceipt> submit({
    required String subjectId,
    required String text,
    required String submissionKey,
    String? requestId,
  }) async {
    final data = await _send(
      'StatementSubmit',
      GStatementSubmitReq(
        (b) => b.vars
          ..subjectId = subjectId
          ..text = text
          ..submissionKey = submissionKey
          ..requestId = requestId,
      ),
    );
    return data.statementSubmit.toEntity();
  }

  @override
  Future<StatementReceipt> publish({
    required String text,
    required String submissionKey,
    String? statementId,
    String? baseRevisionId,
    String? requestId,
  }) async {
    final data = await _send(
      'StatementPublish',
      GStatementPublishReq(
        (b) => b.vars
          ..text = text
          ..submissionKey = submissionKey
          ..statementId = statementId
          ..baseRevisionId = baseRevisionId
          ..requestId = requestId,
      ),
    );
    return data.statementPublish.toEntity();
  }

  @override
  Future<StatementReceipt> edit({
    required String statementId,
    required String baseRevisionId,
    required String text,
    required String submissionKey,
    String? requestId,
  }) async {
    final data = await _send(
      'StatementEdit',
      GStatementEditReq(
        (b) => b.vars
          ..statementId = statementId
          ..baseRevisionId = baseRevisionId
          ..text = text
          ..submissionKey = submissionKey
          ..requestId = requestId,
      ),
    );
    return data.statementEdit.toEntity();
  }

  @override
  Future<void> withdraw({required String statementId}) async {
    await _send(
      'StatementWithdraw',
      GStatementWithdrawReq((b) => b.vars.statementId = statementId),
    );
  }

  @override
  Future<void> decide({
    required String revisionId,
    required StatementDecision decision,
    String? note,
  }) async {
    await _send(
      'StatementDecide',
      GStatementDecideReq(
        (b) => b.vars
          ..revisionId = revisionId
          ..decision = decision.name
          ..note = note,
      ),
    );
  }

  @override
  Future<void> remove({required String revisionId}) async {
    await _send(
      'StatementRemove',
      GStatementRemoveReq((b) => b.vars.revisionId = revisionId),
    );
  }

  @override
  Future<void> report({required String revisionId}) async {
    await _send(
      'StatementReport',
      GStatementReportReq((b) => b.vars.revisionId = revisionId),
    );
  }

  @override
  Future<void> responseReport({required String revisionId}) async {
    await _send(
      'StatementResponseReport',
      GStatementResponseReportReq((b) => b.vars.revisionId = revisionId),
    );
  }
}
