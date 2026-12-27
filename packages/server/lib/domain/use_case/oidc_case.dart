import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/entity/oidc_identity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/user_repository_port.dart';
import 'package:tentura_server/domain/policy/contact_linking_policy.dart';
import 'package:tentura_server/domain/use_case/credential_auth_case.dart';

import '_use_case_base.dart';

@Injectable(order: 2)
final class OidcCase extends UseCaseBase {
  OidcCase(
    this._credentialAuthCase,
    this._userRepository, {
    required super.env,
    required super.logger,
  });

  final CredentialAuthCase _credentialAuthCase;
  final UserRepositoryPort _userRepository;

  /// Whether [complete] would create an account for an identity that gives no
  /// contact to recognise an existing member by. There is no account merge, so
  /// the person must confirm that they are new first.
  Future<bool> needsNewAccountConfirmation(
    OidcIdentity identity, {
    required CredentialType type,
    String? inviteId,
  }) async {
    if (assertsContacts(type)) return false;
    final mayCreateAccount =
        !env.isNeedInvite || (inviteId != null && inviteId.isNotEmpty);
    return mayCreateAccount &&
        !await _credentialAuthCase.credentialExists(
          type: type,
          identifier: identity.sub,
        );
  }

  /// Resolve or create the account for a verified OIDC identity (login).
  /// [type] names the provider that verified it.
  /// Returns the account id, the linked credential id (session attribution),
  /// and whether a brand-new account was created (drives post-signup UX).
  ///
  /// Pass `newAccountConfirmed: false` until the person has asked for a new
  /// profile: a provider without contacts then creates none, even if the
  /// account seen by [needsNewAccountConfirmation] is gone by now.
  Future<
    ({
      String accountId,
      String credentialId,
      bool isNewAccount,
      bool? requestLapsed,
    })
  >
  complete(
    OidcIdentity identity, {
    required CredentialType type,
    String? inviteId,
    bool newAccountConfirmed = true,
  }) async {
    final contacts = emailContactsForCredential(
      source: type,
      rawEmail: identity.email,
      providerEmailVerified: identity.emailVerified,
    );
    var requestLapsed = false;
    final resolved = await _credentialAuthCase.resolveOrCreate(
      type: type,
      identifier: identity.sub,
      displayName: identity.displayName,
      inviteId: inviteId,
      publicData: identity.publicData,
      assertedContacts: contacts,
      confirmNewAccount: !newAccountConfirmed && !assertsContacts(type),
      onRequestLapsed: () => requestLapsed = true,
    );
    // Removed since the account was resolved: there is nothing to sign in with.
    final credentialId =
        await _userRepository.findCredentialId(
          type: type,
          identifier: identity.sub,
        ) ??
        (throw const IdNotFoundException());
    return (
      accountId: resolved.accountId,
      credentialId: credentialId,
      isNewAccount: resolved.isNewAccount,
      requestLapsed: resolved.isNewAccount ? requestLapsed : null,
    );
  }

  /// Settings link mode: strict-link a verified OIDC identity to [accountId]
  /// (never resolve-or-create, never switch accounts). Authoritative email is
  /// attached only when the provider says it is verified.
  Future<AccountCredentialEntity> link({
    required String accountId,
    required CredentialType type,
    required OidcIdentity identity,
  }) {
    final contacts = emailContactsForCredential(
      source: type,
      rawEmail: identity.email,
      providerEmailVerified: identity.emailVerified,
    );
    return _userRepository.linkCredentialToAccountStrict(
      accountId: accountId,
      type: type,
      identifier: identity.sub,
      publicData: identity.publicData,
      contacts: contacts,
    );
  }
}
