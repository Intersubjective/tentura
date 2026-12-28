import 'package:built_collection/built_collection.dart';
import 'package:injectable/injectable.dart';

import 'package:tentura/data/service/remote_api_client/remote_request_client.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/domain/capability/friend_context.dart';
import 'package:tentura/domain/capability/invite_seed_prompt_state.dart';
import 'package:tentura/domain/capability/prompt_state_value.dart';
import 'package:tentura/domain/port/people_context_repository_port.dart';

import '../gql/_g/invite_prompt_states.data.gql.dart';
import '../gql/_g/invite_prompt_states.req.gql.dart';
import '../gql/_g/invite_seed_prompt_answer.req.gql.dart';
import '../gql/_g/invite_seed_prompt_fetch.data.gql.dart';
import '../gql/_g/invite_seed_prompt_fetch.req.gql.dart';
import '../gql/_g/invite_seed_prompt_skip.req.gql.dart';
import '../gql/_g/person_friend_context_batch_fetch.req.gql.dart';

@LazySingleton(
  as: PeopleContextRepositoryPort,
  env: [Environment.dev, Environment.prod],
)
class PeopleContextRepository implements PeopleContextRepositoryPort {
  PeopleContextRepository(this._remoteApiService);

  final RemoteRequestClient _remoteApiService;

  @override
  Future<Map<String, FriendContext>> fetchFriendContextsBatch({
    required List<String> subjectIds,
  }) {
    if (subjectIds.isEmpty) return Future.value({});

    return _remoteApiService
        .request(
          GPersonFriendContextBatchReq(
            (r) => r..vars.subjectUserIds.addAll(subjectIds),
          ),
        )
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).personFriendContextBatch)
        .then(
          (rows) => {
            for (final row in [...?rows])
              row.subjectId: FriendContext(
                activeForwardsToCount: row.activeForwardsToCount,
                coInvolvedBeaconsCount: row.coInvolvedBeaconsCount,
              ),
          },
        );
  }

  @override
  Future<InviteSeedPromptState> fetchInviteSeedPromptState(
    String subjectId,
  ) => _remoteApiService
      .request(
        GInviteSeedPromptStateReq((r) => r..vars.subjectId = subjectId),
      )
      .firstLinkResponse(label: _label)
      .then((r) => r.dataOrThrow(label: _label).inviteSeedPromptState)
      .then(_inviteSeedPromptStateFromGql);

  @override
  Future<Map<String, InviteSeedPromptState>> fetchInviteSeedPromptStates(
    Set<String> subjectIds,
  ) {
    if (subjectIds.isEmpty) return Future.value(const {});
    final ids = subjectIds.take(100).toList(growable: false);
    return _remoteApiService
        .request(
          GInvitePromptStatesReq((r) => r..vars.subjectIds.addAll(ids)),
        )
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).invitePromptStates)
        .then(_inviteSeedPromptStatesFromGql);
  }

  @override
  Future<void> inviteSeedPromptAnswer(String subjectId) => _remoteApiService
      .request(
        GInviteSeedPromptAnswerReq((r) => r..vars.subjectId = subjectId),
      )
      .firstLinkResponse(label: _label)
      .then((r) => r.dataOrThrow(label: _label));

  @override
  Future<void> inviteSeedPromptSkip(String subjectId) => _remoteApiService
      .request(
        GInviteSeedPromptSkipReq((r) => r..vars.subjectId = subjectId),
      )
      .firstLinkResponse(label: _label)
      .then((r) => r.dataOrThrow(label: _label));

  InviteSeedPromptState _inviteSeedPromptStateFromGql(
    GInviteSeedPromptStateData_inviteSeedPromptState row,
  ) => InviteSeedPromptState(
    inviterUserId: row.inviterUserId,
    inviteeUserId: row.inviteeUserId,
    state: PromptStateValue.fromWire(row.state),
  );

  InviteSeedPromptState _inviteSeedPromptStateFromBatchRow(
    GInvitePromptStatesData_invitePromptStates row,
  ) => InviteSeedPromptState(
    inviterUserId: row.inviterUserId,
    inviteeUserId: row.inviteeUserId,
    state: PromptStateValue.fromWire(row.state),
  );

  Map<String, InviteSeedPromptState> _inviteSeedPromptStatesFromGql(
    BuiltList<GInvitePromptStatesData_invitePromptStates> rows,
  ) => {
    for (final row in rows)
      row.inviteeUserId: _inviteSeedPromptStateFromBatchRow(row),
  };

  static const _label = 'PeopleContext';
}
