import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/entity/asserted_contact.dart';
import 'package:tentura_server/domain/entity/beacon_entity.dart';
import 'package:tentura_server/domain/entity/invite_acceptance.dart';
import 'package:tentura_server/domain/entity/user_entity.dart';

import 'owner_graph_transaction_port.dart';

abstract interface class PlaceholderInviteClaimPort {
  Future<InviteAcceptance> claimPlaceholderInvite({
    required String invitationId,
    required String userId,
  });

  /// Applies the deferred votes and reports whether reciprocal trust was formed.
  Future<bool> completePlaceholderConnection(
    OwnerGraphScope scope, {
    required String ownerId,
    required String userId,
  });
}

/// Called inside the signup transaction after inserting a new invite forward,
/// for either a Request or a Post. Existing edges do not trigger a receipt.
typedef InvitedPostForwardCreated =
    Future<void> Function(
      BeaconEntity beacon,
      String recipientId,
    );

/// Reports the title of a Request that lapsed during an otherwise valid signup.
typedef InvitedRequestLapsed = void Function(String requestTitle);

/// Persistence port for users (implemented by the server user repository).
abstract class UserRepositoryPort {
  Future<UserEntity> create({
    required String publicKey,
    required String displayName,
    String? handle,
  });

  Future<UserEntity> createInvited({
    required String invitationId,
    required String publicKey,
    required String displayName,
    String? handle,
    InvitedPostForwardCreated? onPostForwardCreated,
    InvitedRequestLapsed? onRequestLapsed,
  });

  /// Seedless account with a single non-device credential (e.g. OIDC).
  /// Throws `CredentialConflictException` when the credential is taken.
  Future<UserEntity> createWithCredential({
    required CredentialType type,
    required String identifier,
    required String displayName,
    String? handle,
    Map<String, Object?>? publicData,
    List<AssertedContact> contacts = const [],
  });

  /// Invite acceptance for seedless credential accounts (no `ed25519_device`).
  /// Throws `CredentialConflictException` when the credential is taken.
  Future<UserEntity> createInvitedWithCredential({
    required String invitationId,
    required CredentialType type,
    required String identifier,
    required String displayName,
    String? handle,
    Map<String, Object?>? publicData,
    List<AssertedContact> contacts = const [],
    InvitedPostForwardCreated? onPostForwardCreated,
    InvitedRequestLapsed? onRequestLapsed,
  });

  Future<UserEntity> getById(String id);

  Future<UserEntity> getByPublicKey(String publicKey);

  /// Resolve the account that owns the credential identified by
  /// `(type, identifier)` (the multi-credential auth lookup path).
  Future<UserEntity> getByCredential({
    required String type,
    required String identifier,
  });

  /// All credentials linked to [accountId] (Settings `Sign-in methods` list).
  Future<List<AccountCredentialEntity>> listCredentials({
    required String accountId,
  });

  /// Link a credential to [accountId]. Throws `CredentialConflictException`
  /// when the `(type, identifier)` pair is already linked to a **different**
  /// account — verified-contact unification may still auto-link by policy.
  Future<AccountCredentialEntity> addCredential({
    required String accountId,
    required CredentialType type,
    required String identifier,
    Map<String, Object?>? publicData,
  });

  /// Remove credential [credentialId] from [accountId]. Throws
  /// `LastCredentialException` if it is the account's only credential, and
  /// `IdNotFoundException` if no such credential belongs to the account.
  Future<void> removeCredential({
    required String accountId,
    required String credentialId,
  });

  /// Atomically link [type]/[identifier] and authoritative [contacts] to
  /// [accountId]. When the credential is already linked to [accountId], treats
  /// the call as idempotent. When linked elsewhere, returns that account id.
  Future<String> linkCredentialWithContacts({
    required String accountId,
    required CredentialType type,
    required String identifier,
    Map<String, Object?>? publicData,
    List<AssertedContact> contacts = const [],
  });

  /// Settings-linking primitive (NOT login/signup): strictly attach a credential
  /// to [accountId]. Unlike [linkCredentialWithContacts] it never returns another
  /// account and never auto-merges:
  /// - already linked to [accountId] → idempotent, returns the existing row;
  /// - `(type, identifier)` owned by a different account →
  ///   `CredentialConflictException`;
  /// - an authoritative contact owned by a different account →
  ///   `ContactConflictException`.
  Future<AccountCredentialEntity> linkCredentialToAccountStrict({
    required String accountId,
    required CredentialType type,
    required String identifier,
    Map<String, Object?>? publicData,
    List<AssertedContact> contacts = const [],
  });

  /// Internal id of the `(type, identifier)` credential, or null when absent.
  /// Used to attribute `account_session.credential_id` after login/link.
  Future<String?> findCredentialId({
    required CredentialType type,
    required String identifier,
  });

  /// Soft upsert for existing-credential login: attach unclaimed or same-account
  /// contacts; skip contacts owned by another account without throwing.
  Future<void> addVerifiedContacts({
    required String accountId,
    required CredentialType source,
    List<AssertedContact> contacts = const [],
  });

  Future<void> update({
    required String id,
    String? displayName,
    String? description,
    String? imageId,
    bool dropImage = false,
    bool setHandle = false,
    String? handle,
  });

  /// Deletes the account and its remaining link-owned pins in the caller's
  /// erasure transaction.
  Future<void> deleteById({required String id});

  /// Consumes a Request invite and grants admission only while it can forward.
  ///
  /// [previewedLapsed] means the user was shown the closed-Request dialog:
  /// the invite is then claimed only while the Request is still lapsed, and
  /// a Request that reopened since is left unclaimed for the user to confirm.
  ///
  /// [onForwardCreated] is the same as in [bindMutual].
  Future<InviteAcceptance> acceptRequestInvite({
    required String invitationId,
    required String userId,
    bool previewedLapsed = false,
    Future<void> Function()? onForwardCreated,
  });

  /// [onForwardCreated] runs inside the accepting transaction only when a
  /// beacon invite inserts a new forward edge, never for an existing edge.
  Future<bool> bindMutual({
    required String invitationId,
    required String userId,
    bool bindFriendship = true,
    Future<void> Function()? onForwardCreated,
  });
}
