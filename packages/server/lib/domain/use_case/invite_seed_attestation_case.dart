import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/capability/capability_evidence_models.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/invite_genealogy_repository_port.dart';
import 'package:tentura_server/domain/port/invite_seed_prompt_port.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';
import 'package:tentura_server/domain/port/user_block_repository_port.dart';

import '_use_case_base.dart';

@Singleton(order: 2)
final class InviteSeedAttestationCase extends UseCaseBase {
  InviteSeedAttestationCase(
    this._inviteSeedPrompt,
    this._inviteGenealogy,
    this._userBlockRepository,
    this._unitOfWork, {
    required super.env,
    required super.logger,
  });

  final InviteSeedPromptPort _inviteSeedPrompt;
  final InviteGenealogyRepositoryPort _inviteGenealogy;
  final UserBlockRepositoryPort _userBlockRepository;
  final MutatingUnitOfWorkPort _unitOfWork;

  Future<InviteSeedPromptView> promptStateFor({
    required String actorId,
    required String subjectId,
  }) async {
    final prompt = await _authorizeInviter(
      actorId: actorId,
      subjectId: subjectId,
    );
    return _viewForPrompt(prompt);
  }

  /// Authorized prompt states for [subjectIds]; omits unauthorized, blocked,
  /// and unknown subjects (no error, no synthetic pending).
  Future<List<InviteSeedPromptView>> promptStatesFor({
    required String actorId,
    required List<String> subjectIds,
  }) async {
    if (subjectIds.isEmpty) {
      return const [];
    }
    final eligibleInviteeIds = <String>[];
    for (final subjectId in subjectIds) {
      if (actorId == subjectId) {
        continue;
      }
      if (await _userBlockRepository.isBlockedPair(
        a: actorId,
        b: subjectId,
      )) {
        continue;
      }
      final directInviter = await _inviteGenealogy.inviterOf(subjectId);
      if (directInviter != actorId) {
        continue;
      }
      eligibleInviteeIds.add(subjectId);
    }
    if (eligibleInviteeIds.isEmpty) {
      return const [];
    }
    final prompts = await _inviteSeedPrompt.statesForInvitees(
      inviterId: actorId,
      inviteeIds: eligibleInviteeIds,
    );
    return prompts.map(_viewForPrompt).toList(growable: false);
  }

  static InviteSeedPromptView _viewForPrompt(PromptState prompt) =>
      InviteSeedPromptView(
        inviterUserId: prompt.inviterUserId,
        inviteeUserId: prompt.inviteeUserId,
        state: prompt.state,
      );

  // Keep the legacy input for old clients. Only prompt state can change.
  Future<void> answer({
    required String actorId,
    required String subjectId,
    required List<String>? slugs,
  }) async {
    await _authorizeInviter(actorId: actorId, subjectId: subjectId);
    await _unitOfWork.run(
      actorUserId: actorId,
      action: () async {
        await _inviteSeedPrompt.markAnswered(
          inviterId: actorId,
          inviteeId: subjectId,
        );
      },
    );
  }

  Future<void> skip({
    required String actorId,
    required String subjectId,
  }) async {
    await _authorizeInviter(actorId: actorId, subjectId: subjectId);
    await _unitOfWork.run(
      actorUserId: actorId,
      action: () async {
        await _inviteSeedPrompt.markSkipped(
          inviterId: actorId,
          inviteeId: subjectId,
        );
      },
    );
  }

  Future<void> replaceAttestation({
    required String actorId,
    required String subjectId,
    required List<String>? slugs,
  }) async {
    await _authorizeInviter(actorId: actorId, subjectId: subjectId);
  }

  Future<void> withdraw({
    required String actorId,
    required String subjectId,
  }) async {
    await replaceAttestation(
      actorId: actorId,
      subjectId: subjectId,
      slugs: const [],
    );
  }

  Future<PromptState> _authorizeInviter({
    required String actorId,
    required String subjectId,
  }) async {
    if (actorId == subjectId) {
      throw const UnauthorizedException(
        description: 'Cannot seed yourself',
      );
    }
    if (await _userBlockRepository.isBlockedPair(a: actorId, b: subjectId)) {
      throw const UnauthorizedException(
        description: 'Blocked user pair',
      );
    }
    final directInviter = await _inviteGenealogy.inviterOf(subjectId);
    if (directInviter != actorId) {
      throw const UnauthorizedException(
        description: 'Only the direct inviter may seed this user',
      );
    }
    final prompt = await _inviteSeedPrompt.stateFor(
      inviterId: actorId,
      inviteeId: subjectId,
    );
    if (prompt == null) {
      throw const UnauthorizedException(
        description: 'No invite-seed prompt for this pair',
      );
    }
    return prompt;
  }
}
