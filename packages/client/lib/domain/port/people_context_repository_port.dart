import 'package:tentura/domain/capability/friend_context.dart';
import 'package:tentura/domain/capability/invite_seed_prompt_state.dart';

abstract interface class PeopleContextRepositoryPort {
  Future<Map<String, FriendContext>> fetchFriendContextsBatch({
    required List<String> subjectIds,
  });

  Future<InviteSeedPromptState> fetchInviteSeedPromptState(String subjectId);

  Future<Map<String, InviteSeedPromptState>> fetchInviteSeedPromptStates(
    Set<String> subjectIds,
  );

  Future<void> inviteSeedPromptAnswer(String subjectId);

  Future<void> inviteSeedPromptSkip(String subjectId);
}
