import 'package:tentura/ui/bloc/state_base.dart';

import '../../domain/entity/agent_grant.dart';
import '../../domain/entity/credential_entity.dart';
import '../../domain/entity/credential_link_policy.dart';
import '../../domain/entity/credential_types.dart';

export 'package:tentura/ui/bloc/state_base.dart';

part 'credentials_state.freezed.dart';

@Freezed(makeCollectionsUnmodifiable: false)
abstract class CredentialsState extends StateBase with _$CredentialsState {
  const factory CredentialsState({
    required DateTime updatedAt,
    @Default([]) List<CredentialEntity> credentials,
    @Default({}) Set<String> linkableProviders,
    @Default(false) bool isWeb,
    List<AgentGrant>? agentGrants,
    @Default(false) bool isUpdatingGrant,
    @Default(StateIsSuccess()) StateStatus status,
  }) = _CredentialsState;

  const CredentialsState._();

  bool get canAddGoogle =>
      CredentialLinkPolicy.canLink(CredentialTypes.oidcGoogle, credentials);

  /// Web only, and only where the server has Telegram sign-in configured.
  bool get canAddTelegram =>
      isWeb &&
      linkableProviders.contains(CredentialTypes.oidcTelegram) &&
      CredentialLinkPolicy.canLink(CredentialTypes.oidcTelegram, credentials);

  bool get canAddEmail =>
      CredentialLinkPolicy.canLink(CredentialTypes.emailOtp, credentials);

  bool get canAddRecoverySeed =>
      CredentialLinkPolicy.canLink(CredentialTypes.ed25519Device, credentials);

  bool get showAddSection =>
      canAddGoogle || canAddTelegram || canAddEmail || canAddRecoverySeed;
}
