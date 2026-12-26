import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/entity/oidc_identity.dart';
import 'package:tentura_server/domain/entity/invitation_entity.dart';
import 'package:tentura_server/domain/entity/user_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/use_case/credential_auth_case.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';
import 'package:tentura_server/domain/use_case/oidc_case.dart';
import 'package:tentura_server/env.dart';

import 'invitation_case_mocks.mocks.dart';
import '../../support/build_test_invitation_case.dart';
import '../../support/test_attention_harness.dart';

void main() {
  late MockUserRepositoryPort userRepo;
  late MockVerifiedContactRepositoryPort contactRepo;
  late MockInvitationRepositoryPort invitationRepo;
  late MockBeaconRepositoryPort beaconRepo;
  late MockVoteUserFriendshipLookupPort friendshipLookup;
  late InvitationCase invitationCase;
  late CredentialAuthCase credentialAuthCase;
  late OidcCase case_;
  late TestAttentionHarness attention;
  late Env env;

  setUp(() {
    userRepo = MockUserRepositoryPort();
    contactRepo = MockVerifiedContactRepositoryPort();
    invitationRepo = MockInvitationRepositoryPort();
    beaconRepo = MockBeaconRepositoryPort();
    friendshipLookup = MockVoteUserFriendshipLookupPort();
    attention = TestAttentionHarness();
    env = Env(environment: Environment.test, isNeedInvite: true);
    invitationCase = buildTestInvitationCase(
      invitationRepo: invitationRepo,
      userRepo: userRepo,
      beaconRepo: beaconRepo,
      friendshipLookup: friendshipLookup,
      contactRepo: MockUserContactRepositoryPort(),
      attention: attention,
      env: env,
      logger: Logger('InvitationCaseTest'),
    );
    credentialAuthCase = CredentialAuthCase(
      userRepo,
      contactRepo,
      invitationRepo,
      invitationCase,
      attentionIntents: attention.intents,
      attention: attention.transactional,
      env: env,
      logger: Logger('CredentialAuthCaseTest'),
    );
    case_ = OidcCase(
      credentialAuthCase,
      userRepo,
      env: env,
      logger: Logger('OidcCaseTest'),
    );
    when(
      userRepo.findCredentialId(
        type: anyNamed('type'),
        identifier: anyNamed('identifier'),
      ),
    ).thenAnswer((_) async => 'Ccred');
  });

  const identity = OidcIdentity(sub: 'google-sub', name: 'Ada');

  test('existing credential login without invite', () async {
    when(
      userRepo.getByCredential(
        type: anyNamed('type'),
        identifier: anyNamed('identifier'),
      ),
    ).thenAnswer((_) async => const UserEntity(id: 'Uabc', displayName: 'Ada'));

    final resolved = await case_.complete(
      identity,
      type: CredentialType.oidcGoogle,
    );
    expect(resolved.accountId, 'Uabc');
    expect(resolved.isNewAccount, isFalse);
  });

  test(
    'new account without invite on invite-only server is rejected',
    () async {
      when(
        userRepo.getByCredential(
          type: anyNamed('type'),
          identifier: anyNamed('identifier'),
        ),
      ).thenThrow(const IdNotFoundException());
      when(
        contactRepo.findAccountIdsByContacts(any),
      ).thenAnswer((_) async => {});

      expect(
        () => case_.complete(identity, type: CredentialType.oidcGoogle),
        throwsA(isA<OidcInviteRequiredException>()),
      );
    },
  );

  test('new account with invite creates invited credential account', () async {
    when(
      userRepo.getByCredential(
        type: anyNamed('type'),
        identifier: anyNamed('identifier'),
      ),
    ).thenThrow(const IdNotFoundException());
    when(
      invitationRepo.getById(invitationId: anyNamed('invitationId')),
    ).thenAnswer(
      (_) async => InvitationEntity(
        id: 'Iabc',
        issuer: const UserEntity(id: 'Uissuer', displayName: 'Alice'),
        createdAt: DateTime.timestamp(),
        updatedAt: DateTime.timestamp(),
      ),
    );
    when(
      contactRepo.findAccountIdsByContacts(any),
    ).thenAnswer((_) async => {});
    when(
      userRepo.createInvitedWithCredential(
        invitationId: anyNamed('invitationId'),
        type: anyNamed('type'),
        identifier: anyNamed('identifier'),
        displayName: anyNamed('displayName'),
        handle: anyNamed('handle'),
        publicData: anyNamed('publicData'),
        contacts: anyNamed('contacts'),
      ),
    ).thenAnswer((_) async => const UserEntity(id: 'Unew', displayName: 'Ada'));

    final resolved = await case_.complete(
      identity,
      type: CredentialType.oidcGoogle,
      inviteId: 'Iabc',
    );
    expect(resolved.accountId, 'Unew');
    expect(resolved.isNewAccount, isTrue);
    verify(
      userRepo.createInvitedWithCredential(
        invitationId: 'Iabc',
        type: CredentialType.oidcGoogle,
        identifier: 'google-sub',
        displayName: 'Ada',
        contacts: anyNamed('contacts'),
      ),
    ).called(1);
  });

  test(
    'verified google email passes authoritative contact into resolver',
    () async {
      when(
        userRepo.getByCredential(
          type: anyNamed('type'),
          identifier: anyNamed('identifier'),
        ),
      ).thenThrow(const IdNotFoundException());
      when(
        contactRepo.findAccountIdsByContacts(any),
      ).thenAnswer((_) async => {'Uemail'});
      when(
        userRepo.linkCredentialWithContacts(
          accountId: anyNamed('accountId'),
          type: anyNamed('type'),
          identifier: anyNamed('identifier'),
          publicData: anyNamed('publicData'),
          contacts: anyNamed('contacts'),
        ),
      ).thenAnswer((_) async => 'Uemail');

      final id = await case_.complete(
        const OidcIdentity(
          sub: 'google-sub',
          email: 'Ada@Example.COM',
          name: 'Ada',
          emailVerified: true,
        ),
        type: CredentialType.oidcGoogle,
      );

      expect(id.accountId, 'Uemail');
      final captured =
          verify(
                userRepo.linkCredentialWithContacts(
                  accountId: 'Uemail',
                  type: CredentialType.oidcGoogle,
                  identifier: 'google-sub',
                  contacts: captureAnyNamed('contacts'),
                ),
              ).captured.single
              as List;
      expect(captured.single.value, 'ada@example.com');
      expect(captured.single.authoritative, isTrue);
    },
  );

  test('linking a Google identity strict-links identity to account', () async {
    const identity = OidcIdentity(
      sub: 'google-sub',
      email: 'ada@example.com',
      name: 'Ada',
    );
    when(
      userRepo.linkCredentialToAccountStrict(
        accountId: 'Uacc',
        type: CredentialType.oidcGoogle,
        identifier: 'google-sub',
        publicData: anyNamed('publicData'),
        contacts: anyNamed('contacts'),
      ),
    ).thenAnswer(
      (_) async => const AccountCredentialEntity(
        id: 'Cgoogle',
        accountId: 'Uacc',
        type: CredentialType.oidcGoogle,
        identifier: 'google-sub',
      ),
    );

    final credential = await case_.link(
      accountId: 'Uacc',
      type: CredentialType.oidcGoogle,
      identity: identity,
    );

    expect(credential.id, 'Cgoogle');
    final captured =
        verify(
              userRepo.linkCredentialToAccountStrict(
                accountId: 'Uacc',
                type: CredentialType.oidcGoogle,
                identifier: 'google-sub',
                contacts: captureAnyNamed('contacts'),
              ),
            ).captured.single
            as List;
    expect(captured, hasLength(1));
    expect(captured.single.authoritative, isFalse);
  });

  test('unverified google email does not link by contact', () async {
    when(
      userRepo.getByCredential(
        type: anyNamed('type'),
        identifier: anyNamed('identifier'),
      ),
    ).thenThrow(const IdNotFoundException());
    when(
      contactRepo.findAccountIdsByContacts(any),
    ).thenAnswer((_) async => {});
    env = Env(environment: Environment.test, isNeedInvite: false);
    credentialAuthCase = CredentialAuthCase(
      userRepo,
      contactRepo,
      invitationRepo,
      invitationCase,
      attentionIntents: attention.intents,
      attention: attention.transactional,
      env: env,
      logger: Logger('CredentialAuthCaseTest'),
    );
    case_ = OidcCase(
      credentialAuthCase,
      userRepo,
      env: env,
      logger: Logger('OidcCaseTest'),
    );
    when(
      userRepo.createWithCredential(
        type: anyNamed('type'),
        identifier: anyNamed('identifier'),
        displayName: anyNamed('displayName'),
        handle: anyNamed('handle'),
        publicData: anyNamed('publicData'),
        contacts: anyNamed('contacts'),
      ),
    ).thenAnswer((_) async => const UserEntity(id: 'Unew', displayName: 'Ada'));

    await case_.complete(
      const OidcIdentity(
        sub: 'google-sub',
        email: 'ada@example.com',
        name: 'Ada',
      ),
      type: CredentialType.oidcGoogle,
    );

    final captured =
        verify(
              userRepo.createWithCredential(
                type: CredentialType.oidcGoogle,
                identifier: 'google-sub',
                displayName: 'Ada',
                contacts: captureAnyNamed('contacts'),
              ),
            ).captured.single
            as List;
    expect(captured, isEmpty);
    verify(contactRepo.findAccountIdsByContacts(any)).called(1);
  });

  group('a new Telegram identity follows the invite rule', () {
    const telegram = OidcIdentity(
      sub: 'telegram-sub',
      email: 'ada@example.com',
      name: 'Ada',
      emailVerified: true,
    );

    setUp(() {
      when(
        userRepo.getByCredential(
          type: anyNamed('type'),
          identifier: anyNamed('identifier'),
        ),
      ).thenThrow(const IdNotFoundException());
      when(
        contactRepo.findAccountIdsByContacts(any),
      ).thenAnswer((_) async => {});
    });

    test('without an invite it is refused on an invite-only server', () async {
      await expectLater(
        case_.complete(telegram, type: CredentialType.oidcTelegram),
        throwsA(isA<OidcInviteRequiredException>()),
      );
    });

    test('with a valid invite it creates the invited account', () async {
      when(
        invitationRepo.getById(invitationId: anyNamed('invitationId')),
      ).thenAnswer(
        (_) async => InvitationEntity(
          id: 'Iabc',
          issuer: const UserEntity(id: 'Uissuer', displayName: 'Alice'),
          createdAt: DateTime.timestamp(),
          updatedAt: DateTime.timestamp(),
        ),
      );
      when(
        userRepo.createInvitedWithCredential(
          invitationId: anyNamed('invitationId'),
          type: anyNamed('type'),
          identifier: anyNamed('identifier'),
          displayName: anyNamed('displayName'),
          handle: anyNamed('handle'),
          publicData: anyNamed('publicData'),
          contacts: anyNamed('contacts'),
        ),
      ).thenAnswer(
        (_) async => const UserEntity(id: 'Unew', displayName: 'Ada'),
      );

      final resolved = await case_.complete(
        telegram,
        type: CredentialType.oidcTelegram,
        inviteId: 'Iabc',
      );

      expect(resolved.accountId, 'Unew');
      expect(resolved.isNewAccount, isTrue);
      final contacts = verify(
        userRepo.createInvitedWithCredential(
          invitationId: 'Iabc',
          type: CredentialType.oidcTelegram,
          identifier: 'telegram-sub',
          displayName: 'Ada',
          contacts: captureAnyNamed('contacts'),
        ),
      ).captured.single;
      expect(contacts, isEmpty);
    });
  });
}
