@Tags(['pg'])
library;

import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:postgres/postgres.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/oidc_provider_lookup.dart';
import 'package:tentura_server/domain/port/oidc_provider_port.dart';
import 'package:tentura_server/domain/port/user_repository_port.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/credential_case.dart';
import 'package:tentura_server/domain/use_case/oidc_case.dart';
import 'package:tentura_server/domain/use_case/session_case.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';
import 'invitation_case_mocks.mocks.dart' show MockUserRepositoryPort;

const _origin = 'http://127.0.0.1:2080';
const _account = 'U9ed39d93001';
const _deleteFailure = 'credential delete failed after session revocation';

typedef _IssuedSession = ({String credentialId, String token});

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_CREDENTIAL_REMOVAL_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_credential_removal',
    useDevBindings: true,
  );
  final skip = await pgSkipReason(target);

  group('Credential removal and its sessions', skip: skip, () {
    late Connection writer;
    late Handler api;
    late SessionCase sessions;
    late CredentialCase credentials;

    setUpAll(() async {
      final warnSetting = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(() {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = warnSetting;
      });
      final database = await setUpDisposablePgWriter(target: target);
      addTearDown(() => tearDownDisposablePgWriter(session: database));
      writer = database.writer;
      addTearDown(getIt.reset);
      await configureDependencies(target.databaseEnv);
      await getIt.allReady(ignorePendingAsyncCreation: true);
      api = (await getIt.getAsync<RootRouter>()).routeHandler();
      sessions = getIt<SessionCase>();
      credentials = getIt<CredentialCase>();
    });

    setUp(() async {
      await writer.execute('TRUNCATE TABLE public."user" CASCADE');
      await writer.execute(
        Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, 'Credential owner', @key)
'''),
        parameters: {
          'id': _account,
          'key': pgTestPublicKey('credentialRemoval', 3),
        },
      );
    });

    Future<Response> exchangeCookie(_IssuedSession session) async => api(
      Request(
        'POST',
        Uri.parse('$_origin/api/v2/session/access-token'),
        headers: {'cookie': '${sessions.sessionCookieName()}=${session.token}'},
      ),
    );

    Future<void> expectLiveCookie(_IssuedSession session) async {
      final response = await exchangeCookie(session);
      final body = await response.readAsString();
      expect(response.statusCode, 200, reason: body);
      expect(
        jsonDecode(body),
        containsPair(
          'access_token',
          isA<String>().having((token) => token, 'value', isNotEmpty),
        ),
      );
    }

    Future<({String? credentialId, DateTime? revokedAt})> sessionRow(
      _IssuedSession session,
    ) async {
      final result = await writer.execute(
        Sql.named('''
SELECT credential_id, revoked_at
FROM public.account_session
WHERE token_hash = @hash AND account_id = @account
'''),
        parameters: {
          'hash': SessionCase.hashToken(session.token),
          'account': _account,
        },
      );
      return (
        credentialId: result.single[0] as String?,
        revokedAt: result.single[1] as DateTime?,
      );
    }

    Future<_IssuedSession> issueSession(int device) async {
      final credential = await getIt<UserRepositoryPort>().addCredential(
        accountId: _account,
        type: CredentialType.ed25519Device,
        identifier: pgTestPublicKey('credentialRemoval', device),
      );
      final token = await sessions.createSession(
        accountId: _account,
        credentialId: credential.id,
      );
      final session = (credentialId: credential.id, token: token);
      expect(await sessionRow(session), (
        credentialId: credential.id,
        revokedAt: null,
      ));
      await expectLiveCookie(session);
      return session;
    }

    Future<void> remove(_IssuedSession session) => credentials.remove(
      accountId: _account,
      credentialId: session.credentialId,
    );

    Future<Iterable<String>> credentialIds() async =>
        (await credentials.list(accountId: _account)).map((row) => row.id);

    test(
      'remove sends only the requested removal to the user repository',
      () async {
        const credentialId = 'C9ed39d93001';
        final userRepo = MockUserRepositoryPort();
        when(
          userRepo.removeCredential(
            accountId: _account,
            credentialId: credentialId,
          ),
        ).thenAnswer((_) async {});
        final credentialCase = CredentialCase(
          userRepo,
          getIt<AuthCase>(),
          getIt<OidcProviderPort>(),
          getIt<OidcProviderLookup>(),
          getIt<OidcCase>(),
          env: target.databaseEnv,
          logger: Logger('CredentialRemovalTest'),
        );

        await credentialCase.remove(
          accountId: _account,
          credentialId: credentialId,
        );

        verify(
          userRepo.removeCredential(
            accountId: _account,
            credentialId: credentialId,
          ),
        ).called(1);
        verifyNoMoreInteractions(userRepo);
      },
    );

    test(
      'a removed credential’s session cookie can no longer mint a token',
      () async {
        final removed = await issueSession(1);
        final retained = await issueSession(2);

        await remove(removed);

        expect(await credentialIds(), [retained.credentialId]);
        expect((await sessionRow(removed)).revokedAt, isNotNull);
        final response = await exchangeCookie(removed);
        expect(response.statusCode, 401, reason: await response.readAsString());
      },
    );

    test(
      'another credential’s session on the same account stays live',
      () async {
        final removed = await issueSession(1);
        final retained = await issueSession(2);

        await remove(removed);

        expect(await credentialIds(), [retained.credentialId]);
        expect(await sessionRow(retained), (
          credentialId: retained.credentialId,
          revokedAt: null,
        ));
        await expectLiveCookie(retained);
      },
    );

    test(
      'refusing to remove the last credential preserves its session',
      () async {
        final last = await issueSession(1);

        await expectLater(
          remove(last),
          throwsA(isA<LastCredentialException>()),
        );

        expect(await credentialIds(), [last.credentialId]);
        expect(await sessionRow(last), (
          credentialId: last.credentialId,
          revokedAt: null,
        ));
        await expectLiveCookie(last);
      },
    );

    test(
      'a delete failure rolls back the credential removal and revocation',
      () async {
        final removed = await issueSession(1);
        final retained = await issueSession(2);
        await writer.execute('''
CREATE FUNCTION public.test_refuse_credential_delete() RETURNS trigger
LANGUAGE plpgsql AS \$\$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.account_session
    WHERE credential_id = OLD.id AND revoked_at IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'credential delete ran before its session was revoked';
  END IF;
  RAISE EXCEPTION '$_deleteFailure';
END;
\$\$
''');
        await writer.execute('''
CREATE TRIGGER test_refuse_credential_delete
BEFORE DELETE ON public.account_credential
FOR EACH ROW EXECUTE FUNCTION public.test_refuse_credential_delete()
''');
        addTearDown(() async {
          await writer.execute('''
DROP TRIGGER test_refuse_credential_delete ON public.account_credential
''');
          await writer.execute(
            'DROP FUNCTION public.test_refuse_credential_delete()',
          );
        });

        await expectLater(
          remove(removed),
          throwsA(
            isA<ServerException>().having(
              (error) => error.message,
              'message',
              _deleteFailure,
            ),
          ),
        );

        expect(
          await credentialIds(),
          unorderedEquals([removed.credentialId, retained.credentialId]),
        );
        expect(await sessionRow(removed), (
          credentialId: removed.credentialId,
          revokedAt: null,
        ));
        await expectLiveCookie(removed);
      },
    );
  });
}
