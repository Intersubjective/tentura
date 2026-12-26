@Tags(['pg'])
library;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/service/oidc/telegram_oidc_service.dart';
import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/entity/asserted_contact.dart';
import 'package:tentura_server/domain/entity/oidc_identity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/user_repository_port.dart';
import 'package:tentura_server/domain/use_case/credential_auth_case.dart';
import 'package:tentura_server/domain/use_case/oidc_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/fake_telegram_oidc.dart';
import '../../support/session_database_di_harness.dart';

const _telegram = CredentialType.oidcTelegram;

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_TELEGRAM_OIDC_TEST_DB',
    defaultNamePrefix: 'tentura_test_telegram_oidc',
    useDevBindings: true,
  );

  group('Telegram identities in OidcCase', () {
    late Connection writer;
    late OidcCase oidc;
    late CredentialAuthCase auth;

    setUpAll(() async {
      writer = await _openDatabaseWithSessionGraph(target);
      oidc = getIt<OidcCase>();
      auth = getIt<CredentialAuthCase>();
    });

    /// An account that signed up by email and so owns [email] as a verified
    /// contact.
    Future<String> emailAccount(String email) async {
      final created = await auth.resolveOrCreate(
        type: CredentialType.emailOtp,
        identifier: email,
        displayName: 'Email Owner',
        assertedContacts: [
          AssertedContact.email(rawEmail: email, authoritative: true)!,
        ],
      );
      return created.accountId;
    }

    test(
      'first sign-in creates an oidc:telegram credential and the next one '
      'returns the same account',
      () async {
        const identity = OidcIdentity(sub: 'tg-repeat', name: 'Ada');

        final first = await oidc.complete(identity, type: _telegram);
        final second = await oidc.complete(identity, type: _telegram);

        expect(first.isNewAccount, isTrue);
        expect(second.isNewAccount, isFalse);
        expect(second.accountId, first.accountId);
        expect(await _credentials(writer, 'tg-repeat'), [
          [first.credentialId, first.accountId, 'oidc:telegram', 'tg-repeat'],
        ]);
        expect(second.credentialId, first.credentialId);
      },
    );

    test(
      'an email verified for another account neither links to nor signs in '
      'to that account',
      () async {
        const email = 'owned-signin@example.com';
        final owner = await emailAccount(email);
        final before = await _contacts(writer);
        expect(before.where((row) => row[1] == email), hasLength(1));
        const identity = OidcIdentity(
          sub: 'tg-owned-email',
          email: email,
          name: 'Ada',
          emailVerified: true,
        );

        final first = await oidc.complete(identity, type: _telegram);
        final second = await oidc.complete(identity, type: _telegram);

        expect(first.accountId, isNot(owner));
        expect(first.isNewAccount, isTrue);
        expect(second.accountId, first.accountId);
        expect(await _credentials(writer, 'tg-owned-email'), [
          [
            first.credentialId,
            first.accountId,
            'oidc:telegram',
            'tg-owned-email',
          ],
        ]);
        expect(await _contacts(writer), before);
      },
    );

    test(
      'an email nobody owns is not recorded on sign-up or repeat sign-in',
      () async {
        const email = 'unowned@example.com';
        const identity = OidcIdentity(
          sub: 'tg-unowned-email',
          email: email,
          name: 'Ada',
          emailVerified: true,
        );
        Future<List<List<Object?>>> related(String accountId) async => [
          for (final row in await _contacts(writer))
            if (row[0] == accountId || row[1] == email) row,
        ];

        final first = await oidc.complete(identity, type: _telegram);
        expect(first.isNewAccount, isTrue);
        expect(await related(first.accountId), isEmpty);

        final second = await oidc.complete(identity, type: _telegram);
        expect(second.accountId, first.accountId);
        expect(await related(first.accountId), isEmpty);
      },
    );

    test(
      'linking a sub owned by another account is a conflict and leaves it '
      'with its owner',
      () async {
        final owner = await oidc.complete(
          const OidcIdentity(sub: 'tg-taken', name: 'Ada'),
          type: _telegram,
        );
        final other = await emailAccount('other-linker@example.com');

        await expectLater(
          oidc.link(
            accountId: other,
            type: _telegram,
            identity: const OidcIdentity(sub: 'tg-taken', name: 'Bob'),
          ),
          throwsA(isA<CredentialConflictException>()),
        );
        expect(await _credentials(writer, 'tg-taken'), [
          [owner.credentialId, owner.accountId, 'oidc:telegram', 'tg-taken'],
        ]);
      },
    );

    test(
      'linking a free sub adds one credential, also when repeated',
      () async {
        final account = await emailAccount('free-linker@example.com');
        const identity = OidcIdentity(sub: 'tg-free', name: 'Ada');

        final first = await oidc.link(
          accountId: account,
          type: _telegram,
          identity: identity,
        );
        final second = await oidc.link(
          accountId: account,
          type: _telegram,
          identity: identity,
        );

        expect(first.accountId, account);
        expect(first.type, _telegram);
        expect(first.identifier, 'tg-free');
        expect(second.id, first.id);
        expect(await _credentials(writer, 'tg-free'), [
          [first.id, account, 'oidc:telegram', 'tg-free'],
        ]);
      },
    );

    test(
      'linking succeeds when the identity email belongs to another account '
      'and changes no verified contact',
      () async {
        const email = 'owned-link@example.com';
        await emailAccount(email);
        final account = await emailAccount('requesting-linker@example.com');
        final before = await _contacts(writer);

        final credential = await oidc.link(
          accountId: account,
          type: _telegram,
          identity: const OidcIdentity(
            sub: 'tg-link-owned-email',
            email: email,
            name: 'Ada',
            emailVerified: true,
          ),
        );

        expect(credential.accountId, account);
        expect(await _credentials(writer, 'tg-link-owned-email'), [
          [credential.id, account, 'oidc:telegram', 'tg-link-owned-email'],
        ]);
        expect(await _contacts(writer), before);
      },
    );

    for (final (description, sub, name, username, storedName) in [
      (
        'a 129-character Telegram name is stored cut',
        'tg-real-long-name',
        'a' * 129,
        'ada_long',
        'a' * 32,
      ),
      (
        'an empty Telegram name is stored as New member',
        'tg-real-empty-name',
        '',
        'ada_empty',
        'New member',
      ),
    ]) {
      test('from a code exchange, $description with only the Telegram id and '
          'username', () async {
        final telegram = FakeTelegramOidc()
          ..claimOverrides.addAll({
            'sub': sub,
            'name': name,
            'preferred_username': username,
            'picture': 'https://t.me/i/userpic/320/ada.jpg',
            'phone_number': '+15550100',
          });
        final service = TelegramOidcService(FakeTelegramOidc.env());

        final identity = await telegram.serve(
          () => service.exchangeCode(
            code: FakeTelegramOidc.code,
            redirectUri: FakeTelegramOidc.redirectUri,
            codeVerifier: FakeTelegramOidc.codeVerifier,
            expectedNonce: FakeTelegramOidc.nonce,
          ),
        );
        final result = await oidc.complete(identity, type: _telegram);

        expect(result.isNewAccount, isTrue);
        final users = await writer.execute(
          Sql.named('SELECT display_name FROM public."user" WHERE id = @id'),
          parameters: {'id': result.accountId},
        );
        expect(users.single.single, storedName);
        expect(await _credentials(writer, sub), [
          [result.credentialId, result.accountId, 'oidc:telegram', sub],
        ]);
        final publicData = await writer.execute(
          Sql.named(
            'SELECT public_data FROM public.account_credential '
            'WHERE identifier = @identifier',
          ),
          parameters: {'identifier': sub},
        );
        expect(publicData.single.single, {
          'telegramId': FakeTelegramOidc.telegramId,
          'deviceLabel': '@$username',
        });
        final credentials = await getIt<UserRepositoryPort>().listCredentials(
          accountId: result.accountId,
        );
        expect(credentials.single.deviceLabel, '@$username');
      });
    }

    test(
      'the same sub from Google and from Telegram names two accounts',
      () async {
        const identity = OidcIdentity(sub: 'shared-sub', name: 'Ada');

        final google = await oidc.complete(
          identity,
          type: CredentialType.oidcGoogle,
        );
        final telegram = await oidc.complete(identity, type: _telegram);

        expect(telegram.isNewAccount, isTrue);
        expect(telegram.accountId, isNot(google.accountId));
        expect(
          await _credentials(writer, 'shared-sub'),
          unorderedEquals([
            [
              google.credentialId,
              google.accountId,
              'oidc:google',
              'shared-sub',
            ],
            [
              telegram.credentialId,
              telegram.accountId,
              'oidc:telegram',
              'shared-sub',
            ],
          ]),
        );
      },
    );
  }, skip: await pgSkipReason(target));
}

Future<List<List<Object?>>> _credentials(
  Connection writer,
  String identifier,
) async {
  final rows = await writer.execute(
    Sql.named(
      'SELECT id, account_id, type, identifier '
      'FROM public.account_credential WHERE identifier = @identifier',
    ),
    parameters: {'identifier': identifier},
  );
  return [for (final row in rows) row.toList()];
}

/// Every verified contact row, as `[account_id, value, whole row]`.
Future<List<List<Object?>>> _contacts(Connection writer) async {
  final rows = await writer.execute(
    'SELECT account_id, value, to_jsonb(contact)::text '
    'FROM public.account_verified_contact AS contact ORDER BY id',
  );
  return [for (final row in rows) row.toList()];
}

Future<Connection> _openDatabaseWithSessionGraph(
  DisposablePgTarget target,
) async {
  final session = await setUpDisposablePgWriter(target: target);
  addTearDown(() => tearDownDisposablePgWriter(session: session));
  final previousWarning = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  addTearDown(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = previousWarning;
  });
  addTearDown(() async {
    getIt.skipDoubleRegistration = false;
    await getIt.reset();
  });
  final base = target.databaseEnv;
  await configureSessionDatabaseTestGraph(
    Env(
      environment: base.environment,
      pgHost: base.pgHost,
      pgPort: base.pgPort,
      pgDatabase: base.pgDatabase,
      pgUsername: base.pgUsername,
      pgPassword: base.pgPassword,
      serverUri: base.serverUri,
      publicOrigin: base.publicOrigin,
      publicKey: Env.kJwtPublicKey,
      privateKey: Env.kJwtPrivateKey,
      workersCount: 1,
      printEnv: false,
      isDebugModeOn: false,
      isNeedInvite: false,
      sentryDsn: '',
    ),
  );
  return session.writer;
}
