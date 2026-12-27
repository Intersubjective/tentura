import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/entity/asserted_contact.dart';
import 'package:tentura_server/domain/entity/invite_accepted_notification_intent.dart';
import 'package:tentura_server/domain/entity/user_entity.dart';
import 'package:tentura_server/domain/entity/verified_contact_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/invitation_repository_port.dart';
import 'package:tentura_server/domain/port/phantom_merge_wake_port.dart';
import 'package:tentura_server/domain/port/user_repository_port.dart';
import 'package:tentura_server/domain/port/verified_contact_repository_port.dart';
import 'package:tentura_server/domain/use_case/attention_intent_case.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';
import 'package:tentura_server/domain/use_case/transactional_attention_case.dart';
import 'package:tentura_server/domain/util/email_auth_util.dart';

import '_use_case_base.dart';

/// Shared resolve-or-create-with-invite path for seedless credentials (Google, email).
@Injectable(order: 2)
final class CredentialAuthCase extends UseCaseBase {
  CredentialAuthCase(
    this._userRepository,
    this._verifiedContactRepository,
    this._invitationRepository,
    this._invitationCase, {
    AttentionIntentCase? attentionIntents,
    TransactionalAttentionCase? attention,
    this._phantomMergeWake = const PhantomMergeWakePort.disabled(),
    required super.env,
    required super.logger,
  }) : _attentionIntents = attentionIntents,
       _attention = attention;

  final UserRepositoryPort _userRepository;
  final VerifiedContactRepositoryPort _verifiedContactRepository;
  final InvitationRepositoryPort _invitationRepository;
  final AttentionIntentCase? _attentionIntents;
  final TransactionalAttentionCase? _attention;
  final PhantomMergeWakePort _phantomMergeWake;
  final InvitationCase _invitationCase;

  /// Returns the account id after login or signup. `isNewAccount` is true only
  /// when a brand-new account was created — login and credential-link into an
  /// existing account (verified-contact match) both report false.
  /// [requireNew] never links or logs into an existing account.
  /// [issueInvite] lets fresh-account callers defer issuing the invite until
  /// after both identity checks, inside their encompassing transaction.
  /// [confirmNewAccount] stops short of creating an account that is otherwise
  /// allowed, so the person can be asked first.
  Future<({String accountId, bool isNewAccount})> resolveOrCreate({
    required CredentialType type,
    required String identifier,
    required String displayName,
    String? inviteId,
    Map<String, Object?>? publicData,
    List<AssertedContact> assertedContacts = const [],
    bool bypassInviteForNewAccount = false,
    bool requireNew = false,
    bool confirmNewAccount = false,
    Future<String> Function()? issueInvite,
    void Function()? onRequestLapsed,
  }) async {
    final authoritative = AssertedContact.authoritativeOnly(assertedContacts);

    if (requireNew &&
        await _userRepository.findCredentialId(
              type: type,
              identifier: identifier,
            ) !=
            null) {
      throw const CredentialConflictException();
    }
    Future<({String accountId, bool isNewAccount})?> signInExisting() async {
      if (requireNew) return null;
      final existing = await _findByCredential(type, identifier);
      if (existing == null) return null;
      await _userRepository.addVerifiedContacts(
        accountId: existing.id,
        source: type,
        contacts: authoritative,
      );
      await _acceptInviteIfPresent(inviteId: inviteId, userId: existing.id);
      return (accountId: existing.id, isNewAccount: false);
    }

    if (await signInExisting() case final signedIn?) return signedIn;

    final matchedAccountIds = await _verifiedContactRepository
        .findAccountIdsByContacts([
          for (final contact in authoritative)
            (kind: contact.kind, value: contact.value),
          // A generated email is checked for collisions, not recorded as a
          // verified contact. The operator did not prove mailbox ownership.
          if (requireNew && type == CredentialType.emailOtp)
            (kind: ContactKind.email, value: normalizeAuthEmail(identifier)),
        ]);
    if (requireNew && matchedAccountIds.isNotEmpty) {
      throw const ContactConflictException();
    }
    if (matchedAccountIds.length > 1) {
      throw const AmbiguousIdentityException();
    }
    if (matchedAccountIds.length == 1) {
      final accountId = matchedAccountIds.single;
      final linkedAccountId = await _userRepository.linkCredentialWithContacts(
        accountId: accountId,
        type: type,
        identifier: identifier,
        publicData: publicData,
        contacts: authoritative,
      );
      await _acceptInviteIfPresent(inviteId: inviteId, userId: linkedAccountId);
      return (accountId: linkedAccountId, isNewAccount: false);
    }

    // Without the invite it needs, creation below refuses instead.
    if (confirmNewAccount &&
        (!env.isNeedInvite || (inviteId != null && inviteId.isNotEmpty))) {
      throw const OidcConfirmationRequiredException();
    }

    try {
      return await _createAccount(
        type: type,
        identifier: identifier,
        displayName: displayName,
        inviteId: inviteId ?? await issueInvite?.call(),
        publicData: publicData,
        contacts: authoritative,
        requireNew: requireNew,
        bypassInviteForNewAccount: bypassInviteForNewAccount,
        onRequestLapsed: onRequestLapsed,
      );
    } on CredentialConflictException {
      // The same sign-up, submitted twice at once, created the account first.
      if (await signInExisting() case final signedIn?) return signedIn;
      rethrow;
    } on InvitationWrongException {
      // The invite may have been used by that same sign-up.
      if (await signInExisting() case final signedIn?) return signedIn;
      rethrow;
    }
  }

  /// Whether an account already owns the `(type, identifier)` credential.
  Future<bool> credentialExists({
    required CredentialType type,
    required String identifier,
  }) async => await _findByCredential(type, identifier) != null;

  /// Whether [normalizedEmail] is known via `email_otp` or a verified contact.
  Future<bool> emailIsRegistered(String normalizedEmail) async {
    if (await credentialExists(
      type: CredentialType.emailOtp,
      identifier: normalizedEmail,
    )) {
      return true;
    }
    final accountId = await _verifiedContactRepository.getAccountIdByContact(
      kind: ContactKind.email,
      value: normalizedEmail,
    );
    return accountId != null;
  }

  Future<({String accountId, bool isNewAccount})> _createAccount({
    required CredentialType type,
    required String identifier,
    required String displayName,
    required List<AssertedContact> contacts,
    required bool requireNew,
    required bool bypassInviteForNewAccount,
    String? inviteId,
    Map<String, Object?>? publicData,
    void Function()? onRequestLapsed,
  }) async {
    if (inviteId == null || inviteId.isEmpty) {
      final mayBypassInvite =
          bypassInviteForNewAccount &&
          (requireNew ? env.devMcpBearer != null : env.isQaSimpleLoginEnabled);
      if (!mayBypassInvite && env.isNeedInvite) {
        throw const OidcInviteRequiredException();
      }
      try {
        final user = await _userRepository.createWithCredential(
          type: type,
          identifier: identifier,
          displayName: displayName,
          publicData: publicData,
          contacts: contacts,
        );
        return (accountId: user.id, isNewAccount: true);
      } on ContactConflictException {
        if (requireNew) rethrow;
        return _retryLinkAfterContactConflict(
          type: type,
          identifier: identifier,
          publicData: publicData,
          contacts: contacts,
          inviteId: inviteId,
        );
      }
    }

    final invitation = await _invitationRepository.getById(
      invitationId: inviteId,
    );
    final attention = _attention!;
    Future<(String, bool)> acceptInvite() {
      return attention.runAction(
        actorUserId: null,
        action: (transaction) async {
          String? lapsedRequestTitle;
          final user = await _userRepository.createInvitedWithCredential(
            invitationId: inviteId,
            type: type,
            identifier: identifier,
            displayName: displayName,
            publicData: publicData,
            contacts: contacts,
            onRequestLapsed: invitation?.beaconId == null
                ? null
                : (title) => lapsedRequestTitle = title,
            onPostForwardCreated: switch (invitation) {
              final invitation? when invitation.beaconId != null =>
                (beacon, recipientId) async {
                  await transaction.record(
                    await _attentionIntents!.relayReceived(
                      beaconId: beacon.id,
                      senderId: invitation.issuer.id,
                      beaconAuthorId: beacon.author.id,
                      recipientIds: [recipientId],
                      beaconKind: beacon.kind,
                      sourceEventKey: 'invitation:$inviteId:forward',
                    ),
                  );
                },
              _ => null,
            },
          );
          if (invitation != null) {
            await transaction.record(
              await _attentionIntents!.inviteAccepted(
                notification: InviteAcceptedNotificationIntent(
                  inviterUserId: invitation.issuer.id,
                  accepterUserId: user.id,
                  accepterDisplayName: user.displayName,
                  actionUrl: '/#/profile/view/${user.id}',
                  inviteOrigin: 'new_account',
                  accepterHandle: user.handle,
                ),
                sourceEventKey: 'invitation:$inviteId:accepted',
                lapsedRequestTitle: lapsedRequestTitle,
              ),
            );
            await transaction.record(
              await _attentionIntents.mutualConnectionFormed(
                actorUserId: invitation.issuer.id,
                counterpartUserId: user.id,
                sourceEventKey: 'invitation:$inviteId:mutual',
                lapsedRequestTitle: lapsedRequestTitle,
              ),
            );
          }
          return (user.id, lapsedRequestTitle != null);
        },
      );
    }

    final (String, bool) accepted;
    try {
      accepted = await attention.retryOnConflict(acceptInvite);
    } on ContactConflictException {
      if (requireNew) rethrow;
      return _retryLinkAfterContactConflict(
        type: type,
        identifier: identifier,
        publicData: publicData,
        contacts: contacts,
        inviteId: inviteId,
      );
    }
    final (accountId, requestLapsed) = accepted;
    if (invitation?.phantomId != null) {
      await _phantomMergeWake.wake(inviteId);
    }
    if (requestLapsed) onRequestLapsed?.call();
    return (accountId: accountId, isNewAccount: true);
  }

  Future<({String accountId, bool isNewAccount})>
  _retryLinkAfterContactConflict({
    required CredentialType type,
    required String identifier,
    required List<AssertedContact> contacts,
    String? inviteId,
    Map<String, Object?>? publicData,
  }) async {
    final matchedAccountIds = await _verifiedContactRepository
        .findAccountIdsByContacts(
          contacts.map((c) => (kind: c.kind, value: c.value)),
        );
    if (matchedAccountIds.length != 1) {
      throw const AmbiguousIdentityException();
    }
    final accountId = matchedAccountIds.single;
    final linkedAccountId = await _userRepository.linkCredentialWithContacts(
      accountId: accountId,
      type: type,
      identifier: identifier,
      publicData: publicData,
      contacts: contacts,
    );
    await _acceptInviteIfPresent(inviteId: inviteId, userId: linkedAccountId);
    return (accountId: linkedAccountId, isNewAccount: false);
  }

  Future<void> _acceptInviteIfPresent({
    required String? inviteId,
    required String userId,
  }) async {
    if (inviteId == null || inviteId.isEmpty) return;
    try {
      await _invitationCase.acceptAsExisting(code: inviteId, userId: userId);
    } on IdNotFoundException catch (e, st) {
      logger.info(
        'invite befriend skipped for $userId on $inviteId: ${e.description}',
        e,
        st,
      );
    } on InvitationWrongException catch (e, st) {
      logger.info(
        'invite befriend skipped for $userId on $inviteId: ${e.description}',
        e,
        st,
      );
    }
  }

  Future<UserEntity?> _findByCredential(
    CredentialType type,
    String identifier,
  ) async {
    try {
      return await _userRepository.getByCredential(
        type: type.wire,
        identifier: identifier,
      );
    } catch (_) {
      return null;
    }
  }
}
