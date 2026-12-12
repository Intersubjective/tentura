@Tags(['pg'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:clock/clock.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:postgres/postgres.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/session_case.dart';

import '../../support/access_jwt_pg_harness.dart';
import '../../support/disposable_pg_target.dart';

const _cacheTtl = Duration(seconds: 30);
const _deadline = Duration(seconds: 35);
const _probe = 'TENTURA_RUN_ACCESS_JWT_CACHE_PROBE';
const _databaseEnv = 'TENTURA_ACCESS_JWT_CACHE_TEST_DB';
const _testPath =
    'test/api/middleware/access_jwt_revocation_cache_pg_test.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: _databaseEnv,
    defaultNamePrefix: 'tentura_test_access_jwt_cache',
    useDevBindings: true,
  );
  final skip = await pgSkipReason(target);
  // Env snapshots Platform.environment. Start a fresh test process so this
  // scenario always configures 30 seconds, including in an ordinary CI run.
  if (Platform.environment[_probe] != '1') {
    test(
      'a 30-second cache expires on time and belongs to a single isolate',
      _runWithThirtySecondCache,
      skip: skip,
      timeout: const Timeout(Duration(seconds: 40)),
    );
    return;
  }

  group('Cached access-token admission', skip: skip, () {
    late AccessJwtPgHarness harness;
    late DateTime now;
    final testClock = Clock(() => now);

    setUpAll(() async {
      now = DateTime.timestamp();
      harness = await withClock(
        testClock,
        () => AccessJwtPgHarness.start(target),
      );
    });

    test('GraphQL rejects a revoked session by the cache deadline', () async {
      await withClock(testClock, () async {
        final issued = await harness.issue();
        Future<int> status() => _graphqlStatus(harness.api, issued.jwt);

        expect(await status(), 200, reason: 'Seed a positive session lookup');
        await _revokeSession(harness.writer, issued.cookie);

        const tick = Duration(milliseconds: 1);
        now = now.add(_cacheTtl - tick);
        expect(
          await status(),
          200,
          reason: 'The cached grant is live before 30 s',
        );
        now = now.add(tick);
        expect(await status(), 401, reason: 'The cached grant expires at 30 s');
      });
    }, timeout: const Timeout(_deadline));

    test('a fresh isolate ignores another isolate’s cached admission', () async {
      await withClock(testClock, () async {
        final issued = await harness.issue();
        expect(await _graphqlStatus(harness.api, issued.jwt), 200);
        await _revokeSession(harness.writer, issued.cookie);

        final warmStatus = await _graphqlStatus(harness.api, issued.jwt);
        final coldStatus = await _graphqlStatusInFreshIsolate(
          target.databaseName,
          issued.jwt,
          now,
        );
        expect(
          (warm: warmStatus, cold: coldStatus),
          (warm: 200, cold: 401),
          reason:
              'Both isolates see the same database and time, and only one cached the grant',
        );
      });
    }, timeout: const Timeout(_deadline));
  });
}

Future<void> _revokeSession(Connection writer, String cookie) async {
  // Use a separate database connection without notifying the request isolate.
  final revoked = await writer.execute(
    Sql.named('''
UPDATE public.account_session SET revoked_at = now()
WHERE token_hash = @hash AND revoked_at IS NULL
RETURNING id
'''),
    parameters: {'hash': SessionCase.hashToken(cookie)},
  );
  expect(revoked, hasLength(1));
}

Future<int> _graphqlStatus(Handler api, String bearer) async {
  final response = await api(
    Request(
      'POST',
      Uri.parse('http://127.0.0.1:2080/api/v2/graphql'),
      headers: {
        'authorization': 'Bearer $bearer',
        'content-type': 'application/json',
      },
      body: '{"query":"{ __typename }"}',
    ),
  );
  return response.statusCode;
}

Future<int> _graphqlStatusInFreshIsolate(
  String database,
  String bearer,
  DateTime now,
) => Isolate.run(
  () => withClock(Clock.fixed(now), () async {
    final target = DisposablePgTarget.fromNamedEnvironment(
      envVarName: _databaseEnv,
      defaultNamePrefix: 'tentura_test_access_jwt_cache',
      databaseNameOverride: database,
      useDevBindings: true,
    );
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    try {
      await configureDependencies(target.databaseEnv);
      await getIt.allReady(ignorePendingAsyncCreation: true);
      final router = await getIt.getAsync<RootRouter>();
      return await _graphqlStatus(router.routeHandler(), bearer);
    } finally {
      await getIt.reset();
    }
  }),
);

Future<void> _runWithThirtySecondCache() async {
  final child = await Process.start(
    Platform.resolvedExecutable,
    ['test', '--reporter', 'expanded', _testPath],
    environment: {
      _probe: '1',
      pgTestsRequiredEnvVar: '1',
      'AUTH_REVOCATION_CACHE_TTL_SECONDS': '${_cacheTtl.inSeconds}',
    },
  );
  final output = child.stdout.transform(utf8.decoder).join();
  final errors = child.stderr.transform(utf8.decoder).join();
  final exitCode = await child.exitCode.timeout(
    _deadline,
    onTimeout: () {
      child.kill(ProcessSignal.sigkill);
      fail('The cache test did not complete within ${_deadline.inSeconds} s');
    },
  );
  expect(exitCode, 0, reason: '${await output}\n${await errors}');
}
