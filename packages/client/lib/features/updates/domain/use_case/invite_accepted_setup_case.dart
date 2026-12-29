import 'package:injectable/injectable.dart';

import 'package:tentura/domain/capability/invite_seed_prompt_state.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/port/people_context_repository_port.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';

/// Orchestrates the optional setup attached to a new-account invite receipt.
abstract interface class InviteAcceptedSetupPort {
  Future<Profile> fetchProfile(String subjectId);

  Future<InviteSeedPromptState> fetchPrompt(String subjectId);

  Future<Map<String, InviteSeedPromptState>> fetchPrompts(
    Set<String> subjectIds,
  );

  Future<void> rename({
    required String subjectId,
    required String privateName,
  });

  /// Settles the prompt once a statement about [subjectId] was sent.
  Future<void> answer(String subjectId);

  Future<void> skip(String subjectId);
}

/// Production implementation of the invite-accepted setup boundary.
@Singleton(as: InviteAcceptedSetupPort)
final class InviteAcceptedSetupCase implements InviteAcceptedSetupPort {
  InviteAcceptedSetupCase(
    this._profiles,
    this._peopleContext,
    this._contacts,
  );

  final ProfileRepositoryPort _profiles;
  final PeopleContextRepositoryPort _peopleContext;
  final ContactsCase _contacts;

  @override
  Future<Profile> fetchProfile(String subjectId) async {
    final profile = await _profiles.fetchById(subjectId);
    final privateName = _contacts.nameOf(subjectId);
    return privateName == null
        ? profile
        : profile.copyWith(contactName: privateName);
  }

  @override
  Future<InviteSeedPromptState> fetchPrompt(String subjectId) =>
      _peopleContext.fetchInviteSeedPromptState(subjectId);

  @override
  Future<Map<String, InviteSeedPromptState>> fetchPrompts(
    Set<String> subjectIds,
  ) => _peopleContext.fetchInviteSeedPromptStates(subjectIds);

  @override
  Future<void> rename({
    required String subjectId,
    required String privateName,
  }) => _contacts.rename(
    subjectId: subjectId,
    contactName: privateName,
  );

  @override
  Future<void> answer(String subjectId) =>
      _peopleContext.inviteSeedPromptAnswer(subjectId);

  @override
  Future<void> skip(String subjectId) =>
      _peopleContext.inviteSeedPromptSkip(subjectId);
}
