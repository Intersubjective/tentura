import 'package:freezed_annotation/freezed_annotation.dart';

part 'agent_grant.freezed.dart';

enum AgentConfirmMode {
  negativeOnly('negative_only'),
  allOutward('all_outward'),
  none('none');

  const AgentConfirmMode(this.wireValue);

  final String wireValue;
}

enum AgentAdmissionMode {
  any('any'),
  knownOnly('known_only'),
  off('off');

  const AgentAdmissionMode(this.wireValue);

  final String wireValue;
}

@freezed
abstract class AgentGrantPolicy with _$AgentGrantPolicy {
  const factory AgentGrantPolicy({
    required AgentConfirmMode confirmMode,
    required AgentAdmissionMode admissionMode,
    required int? dailyOutwardBudget,
  }) = _AgentGrantPolicy;
}

@freezed
abstract class AgentGrant with _$AgentGrant {
  const factory AgentGrant({
    required String id,
    required String version,
    required String? clientName,
    required bool verified,
    required List<String> scopes,
    required AgentGrantPolicy policy,
    required DateTime? lastUsedAt,
    required bool revoked,
    @Default(0) int preapprovalCount,
  }) = _AgentGrant;
}
