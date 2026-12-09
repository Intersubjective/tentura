import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:postgres/postgres.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/port/user_repository_port.dart';
import 'package:tentura_server/domain/use_case/session_case.dart';

import 'disposable_pg_target.dart';
import 'pg_test_public_keys.dart';

final class AccessJwtPgHarness {
  AccessJwtPgHarness._(this.writer, this.api);

  static const accountId = 'U09ed39d93003';
  static final _origin = Uri.parse('http://127.0.0.1:2080');

  final Connection writer;
  final Handler api;
  final _sessions = getIt<SessionCase>();
  int _credentialSlot = 1;

  static Future<AccessJwtPgHarness> start(DisposablePgTarget target) async {
    final oldWarningSetting =
        driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    addTearDown(() {
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = oldWarningSetting;
    });
    final database = await setUpDisposablePgWriter(target: target);
    addTearDown(() => tearDownDisposablePgWriter(session: database));
    addTearDown(getIt.reset);
    await configureDependencies(target.databaseEnv);
    await getIt.allReady(ignorePendingAsyncCreation: true);
    await database.writer.execute(
      Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, 'JWT holder', @key)
'''),
      parameters: {'id': accountId, 'key': pgTestPublicKey('accessJwt', 1)},
    );
    final router = await getIt.getAsync<RootRouter>();
    return AccessJwtPgHarness._(database.writer, router.routeHandler());
  }

  Future<String> addCredential() async {
    final credential = await getIt<UserRepositoryPort>().addCredential(
      accountId: accountId,
      type: CredentialType.ed25519Device,
      identifier: pgTestPublicKey('accessJwt', ++_credentialSlot),
    );
    return credential.id;
  }

  String cookieHeader(String cookie) =>
      '${_sessions.sessionCookieName()}=$cookie';

  Future<({String cookie, String jwt})> issue({String? credentialId}) async {
    final cookie = await _sessions.createSession(
      accountId: accountId,
      credentialId: credentialId,
    );
    final response = await request(
      'POST',
      '/api/v2/session/access-token',
      cookie: cookie,
    );
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: body);
    expect(jsonDecode(body), containsPair('subject', accountId));
    final payload = jsonDecode(body) as Map<String, Object?>;
    return (cookie: cookie, jwt: payload['access_token']! as String);
  }

  Future<void> logout(String cookie) async {
    final response = await request(
      'POST',
      '/api/v2/session/logout',
      cookie: cookie,
    );
    expect(response.statusCode, 200);
    final exchange = await request(
      'POST',
      '/api/v2/session/access-token',
      cookie: cookie,
    );
    expect(
      exchange.statusCode,
      401,
      reason: 'Logout revoked the session cookie',
    );
  }

  Future<void> deleteCredential(String id) async {
    final removed = await writer.execute(
      Sql.named(
        'DELETE FROM public.account_credential WHERE id = @id RETURNING id',
      ),
      parameters: {'id': id},
    );
    expect(removed.single[0], id);
  }

  Future<Response> request(
    String method,
    String path, {
    String? bearer,
    String? cookie,
    Object? body,
  }) async => api(
    Request(
      method,
      _origin.resolve(path),
      headers: {
        if (bearer != null) 'authorization': 'Bearer $bearer',
        if (cookie != null) 'cookie': cookieHeader(cookie),
        if (body != null) 'content-type': 'application/json',
      },
      body: body,
    ),
  );
}
