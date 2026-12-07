@Tags(['pg', 'multi-connection'])
library;

import 'dart:isolate';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/env.dart';

import '../../support/disposable_pg_target.dart';
import '../client/agent_client_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';
import 'oauth_rate_limit_fixture.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OAUTH_SHARED_RATE_LIMIT_TEST_DB',
    defaultNamePrefix: 'tentura_test_oauth_shared_rate_limit',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late Connection writer;
  setUpAll(() async {
    writer = await setUpAgentClientDatabase(target);
  });

  test(
    'two server instances share the same registration allowance in Postgres',
    () async {
      final first = (await getIt.getAsync<RootRouter>()).routeHandler();
      for (var i = 0; i < 5; i++) {
        await expectOAuthJson(await registerClient(first), 201);
      }
      expect(await _registerOnSecondServer(getIt<Env>()), List.filled(5, 201));

      await expectRateLimited(await registerClient(first));
      final rows = await writer.execute(
        'SELECT subject_key, count FROM public.oauth_rate_limit',
      );
      expect(rows, [
        [rateLimitPeer, 10],
      ]);
    },
  );
}

Future<List<int>> _registerOnSecondServer(Env env) => Isolate.run(() async {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  await configureDependencies(env);
  try {
    final second = (await getIt.getAsync<RootRouter>()).routeHandler();
    final statuses = <int>[];
    for (var i = 0; i < 5; i++) {
      final response = await registerClient(second);
      statuses.add(response.statusCode);
      await response.readAsString();
    }
    return statuses;
  } finally {
    await getIt.reset();
  }
});
