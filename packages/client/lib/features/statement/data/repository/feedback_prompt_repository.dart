import 'package:injectable/injectable.dart';

import 'package:tentura/data/model/feedback_collaborator_model.dart';
import 'package:tentura/data/service/remote_api_client/fetch_cancellation_link.dart';
import 'package:tentura/data/service/remote_api_client/remote_request_client.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/domain/attention/entity/feedback_prompt.dart';

import '../../domain/port/feedback_prompt_repository_port.dart';
import '../gql/_g/feedback_prompt_detail.req.gql.dart';
import '../gql/_g/feedback_prompt_dismiss.req.gql.dart';
import '../gql/_g/feedback_prompt_later.req.gql.dart';
import '../gql/_g/feedback_prompt_undo.req.gql.dart';

@LazySingleton(
  as: FeedbackPromptRepositoryPort,
  env: [Environment.dev, Environment.prod],
)
final class FeedbackPromptRepository implements FeedbackPromptRepositoryPort {
  FeedbackPromptRepository(this._remote);

  final RemoteRequestClient _remote;

  Future<TData> _send<TData, TVars>(
    String label,
    OperationRequest<TData, TVars> request,
  ) async => (await _remote.request(request).firstLinkResponse(label: label))
      .dataOrThrow(label: label);

  @override
  Future<List<FeedbackCollaborator>> collaborators({
    required String cardId,
  }) async {
    final data = await _send(
      'FeedbackPromptDetail',
      GFeedbackPromptDetailReq(
        (b) => b
          // Read again after an invalidation, it must not settle for an answer
          // already on its way.
          ..context = SeparateRead.context()
          ..vars.cardId = cardId,
      ),
    );
    return [
      for (final row in data.feedbackPromptDetail.collaborators)
        feedbackCollaborator(
          userId: row.userId,
          displayName: row.displayName,
          imageId: row.imageId,
          submitted: row.submitted,
        ),
    ];
  }

  @override
  Future<String> later({
    required String cardId,
    required String actionKey,
  }) async {
    final data = await _send(
      'FeedbackPromptLater',
      GFeedbackPromptLaterReq(
        (b) => b.vars
          ..cardId = cardId
          ..actionKey = actionKey,
      ),
    );
    return data.feedbackPromptLater;
  }

  @override
  Future<String> dismiss({
    required String cardId,
    required String actionKey,
  }) async {
    final data = await _send(
      'FeedbackPromptDismiss',
      GFeedbackPromptDismissReq(
        (b) => b.vars
          ..cardId = cardId
          ..actionKey = actionKey,
      ),
    );
    return data.feedbackPromptDismiss;
  }

  @override
  Future<bool> undo({required String cardId, required String actionId}) async {
    final data = await _send(
      'FeedbackPromptUndo',
      GFeedbackPromptUndoReq(
        (b) => b.vars
          ..cardId = cardId
          ..actionId = actionId,
      ),
    );
    return data.feedbackPromptUndo;
  }
}
