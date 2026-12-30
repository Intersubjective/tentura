import 'package:freezed_annotation/freezed_annotation.dart';

part 'capability_evidence_models.freezed.dart';

/// Controls disclosure in evidence details, not the weight of the outcome.
enum ConfirmationAttribution { named, anonymous }

enum PromptStateValue { pending, answered, skipped }

@freezed
abstract class PromptState with _$PromptState {
  const factory PromptState({
    required String inviterUserId,
    required String inviteeUserId,
    required PromptStateValue state,
  }) = _PromptState;
}

/// Inviter-facing prompt FSM plus the standing seed-attestation slugs.
@freezed
abstract class InviteSeedPromptView with _$InviteSeedPromptView {
  const factory InviteSeedPromptView({
    required String inviterUserId,
    required String inviteeUserId,
    required PromptStateValue state,
    @Default([]) List<String> slugs,
  }) = _InviteSeedPromptView;
}
