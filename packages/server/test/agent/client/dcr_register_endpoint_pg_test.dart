@Tags(['pg'])
library;

import 'dart:convert';

import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/env.dart';

import '../../support/disposable_pg_target.dart';
import 'agent_client_pg_fixture.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_DCR_REGISTER_TEST_DB',
    defaultNamePrefix: 'tentura_test_dcr_register',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late Connection writer;
  late Handler api;

  setUpAll(() async {
    writer = await setUpAgentClientDatabase(target);
    api = (await getIt.getAsync<RootRouter>()).routeHandler();
  });

  setUp(() async {
    await writer.execute("DELETE FROM public.agent_client WHERE kind = 'dcr'");
    await writer.execute('DELETE FROM public.oauth_rate_limit');
  });

  test('the agent fixture preserves the disposable target pool size', () {
    final env = getIt<Env>();
    expect(
      env.pgPoolSettings.maxConnectionCount,
      target.databaseEnv.pgPoolSettings.maxConnectionCount,
    );
    expect(
      env.constellationDbMaxConcurrent,
      target.databaseEnv.constellationDbMaxConcurrent,
    );
  });

  Future<Response> register(
    String redirect, {
    String name = 'Test app',
  }) async => api(
    Request(
      'POST',
      agentClientTestOrigin.resolve('/oauth/register'),
      headers: const {'content-type': 'application/json'},
      body: jsonEncode({
        'client_name': name,
        'redirect_uris': [redirect],
        'token_endpoint_auth_method': 'none',
      }),
    ),
  );

  Future<int> clientCount() async =>
      (await writer.execute(
            'SELECT count(*) FROM public.agent_client',
          )).single.single!
          as int;

  Future<String> expectCreated(Response response) async {
    final body = await response.readAsString();
    expect(response.statusCode, 201, reason: body);
    final json = jsonDecode(body) as Map<String, Object?>;
    expect(
      json['client_id'],
      isA<String>().having((id) => id, 'id', isNotEmpty),
    );
    expect(json['token_endpoint_auth_method'], 'none');
    return json['client_id']! as String;
  }

  group('dynamic client registration', () {
    for (final (label, redirect) in const [
      ('an HTTPS callback', 'https://app.example/cb'),
      ('an IPv4 loopback callback', 'http://127.0.0.1:53111/callback'),
      ('an IPv6 loopback callback', 'http://[::1]:8080/cb'),
      ('a localhost callback', 'http://localhost:3000/cb'),
    ]) {
      test('issues a public client id for $label', () async {
        final before = await clientCount();
        final firstId = await expectCreated(await register(redirect));
        final secondId = await expectCreated(await register(redirect));
        expect(secondId, isNot(firstId));
        final clients = await writer.execute(
          Sql.named('SELECT id FROM public.agent_client WHERE id IN (@a, @b)'),
          parameters: {'a': firstId, 'b': secondId},
        );
        expect(
          clients.map((row) => row.single),
          unorderedEquals([firstId, secondId]),
        );
        expect(await clientCount(), before + 2);
      });
    }

    for (final (label, redirect) in const [
      ('a JavaScript URI', 'javascript:alert(1)'),
      ('a non-loopback HTTP URI', 'http://evil.example/cb'),
      ('a URI with a fragment', 'https://app.example/cb#x'),
      ('a wildcard hostname', 'https://*.example/cb'),
      ('a custom scheme', 'myapp://cb'),
    ]) {
      test('rejects $label without registering a client', () async {
        final before = await clientCount();
        final response = await register(redirect);
        final body = await response.readAsString();
        expect(response.statusCode, 400, reason: body);
        final json = jsonDecode(body) as Map<String, Object?>;
        expect(json['error'], 'invalid_redirect_uri');
        expect(await clientCount(), before);
      });
    }

    test('a client calling itself Claude is stored as unverified', () async {
      final id = await expectCreated(
        await register('https://app.example/cb', name: 'Claude'),
      );
      final rows = await writer.execute(
        Sql.named(
          'SELECT kind, verified FROM public.agent_client WHERE id = @id',
        ),
        parameters: {'id': id},
      );
      expect(rows, [
        ['dcr', false],
      ]);
    });

    test(
      'refuses another registration once 10,000 DCR clients exist',
      () async {
        final seededClients = await clientCount();
        await writer.execute('''
INSERT INTO public.agent_client (id, kind, verified)
SELECT 'registered-client-' || n, 'dcr', false
FROM generate_series(1, 10000) AS n
''');
        expect(await clientCount(), seededClients + 10000);

        final response = await register('https://app.example/cb');
        final body = await response.readAsString();
        expect(response.statusCode, isNot(201), reason: body);
        expect(await clientCount(), seededClients + 10000);

        // The same request succeeds once a slot opens. A missing route or a
        // blanket registration refusal must not pass the capacity check.
        await writer.execute('''
DELETE FROM public.agent_client WHERE id = 'registered-client-10000'
''');
        expect(await clientCount(), seededClients + 9999);
        await expectCreated(await register('https://app.example/cb'));
        expect(await clientCount(), seededClients + 10000);
      },
    );
  });
}
