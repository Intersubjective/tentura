@Tags(['pg'])
library;

import 'dart:convert';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:postgres/postgres.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/port/user_repository_port.dart';
import 'package:tentura_server/domain/use_case/session_case.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';

const _accountId = 'U9ed39d93002';
final _accessTokenUri = Uri.parse(
  'http://127.0.0.1:2080/api/v2/session/access-token',
);

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_SESSION_ACCESS_TOKEN_TEST_DB',
    defaultNamePrefix: 'tentura_test_session_access_token',
    useDevBindings: true,
  );
  final skip = await pgSkipReason(target);

  group('Session cookie exchange', skip: skip, () {
    late Connection writer;
    late Handler api;
    late SessionCase sessions;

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

      await writer.execute(
        Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, 'Session owner', @key)
'''),
        parameters: {
          'id': _accountId,
          'key': pgTestPublicKey('sessionAccessToken', 1),
        },
      );
    });

    Future<({String id, String? credentialId})> sessionRow(String token) async {
      final rows = await writer.execute(
        Sql.named('''
SELECT id, credential_id
FROM public.account_session
WHERE token_hash = @hash AND account_id = @account
'''),
        parameters: {
          'hash': SessionCase.hashToken(token),
          'account': _accountId,
        },
      );
      if (rows.single case [final String id, final String? credentialId]) {
        return (id: id, credentialId: credentialId);
      }
      fail('Expected a session ID and an optional credential ID');
    }

    Future<Response> exchangeCookie({String? token}) async => api(
      Request(
        'POST',
        _accessTokenUri,
        headers: {
          if (token != null) 'cookie': '${sessions.sessionCookieName()}=$token',
        },
      ),
    );

    Future<Map<String, Object?>> accessTokenPayload(String token) async {
      final response = await exchangeCookie(token: token);
      final body = await response.readAsString();
      expect(response.statusCode, 200, reason: body);
      expect(response.headers['cache-control'], 'no-store');
      final oauth = jsonDecode(body) as Map<String, Object?>;
      expect(oauth['subject'], _accountId);
      expect(oauth['token_type'], 'bearer');
      expect(oauth['expires_in'], greaterThan(0));
      final accessToken = oauth['access_token'];
      if (accessToken is! String) fail('Expected a string access_token');
      expect(accessToken, isNotEmpty);
      final jwt = JWT.decode(accessToken);
      expect(jwt.subject, _accountId);
      return jwt.payload as Map<String, Object?>;
    }

    test(
      'each cookie mints a bearer token bound to its own session and credential',
      () async {
        final credentials = [
          for (final slot in [2, 3])
            await getIt<UserRepositoryPort>().addCredential(
              accountId: _accountId,
              type: CredentialType.ed25519Device,
              identifier: pgTestPublicKey('sessionAccessToken', slot),
            ),
        ];
        expect(credentials[0].id, isNot(credentials[1].id));
        final actual = <({Object? sid, Object? cid})>[];
        final expected = <({String sid, String cid})>[];
        final tokens = [
          for (final credential in credentials)
            await sessions.createSession(
              accountId: _accountId,
              credentialId: credential.id,
            ),
        ];
        for (final (index, token) in tokens.indexed) {
          final credentialId = credentials[index].id;
          final row = await sessionRow(token);
          expect(row.credentialId, credentialId);
          final payload = await accessTokenPayload(token);
          expected.add((sid: row.id, cid: credentialId));
          actual.add((sid: payload['sid'], cid: payload['cid']));
        }

        expect(expected[0].sid, isNot(expected[1].sid));
        expect(actual, expected);
      },
    );

    test(
      'only a live credential-free session cookie mints a token with sid alone',
      () async {
        final token = await sessions.createSession(accountId: _accountId);
        final row = await sessionRow(token);
        expect(row.credentialId, isNull);
        final payload = await accessTokenPayload(token);

        await sessions.revokeSession(token);
        for (final (label, cookie) in [
          ('missing', null),
          ('unknown', 'unknown-session-cookie'),
          ('revoked', token),
        ]) {
          final response = await exchangeCookie(token: cookie);
          expect(response.statusCode, 401, reason: label);
          expect(
            await response.readAsString(),
            'session required',
            reason: label,
          );
        }

        expect(payload, isNot(contains('cid')));
        expect(payload['sid'], row.id);
      },
    );
  });
}
