@Tags(['pg', 'multi-connection'])
library;

import 'package:http/http.dart' as http;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/env.dart';

import '../../support/pg_wait.dart';
import 'dev_closure_expire_test_support.dart';
import 'dev_mcp_pg_fixture.dart';
import 'dev_puppet_pg_fixture.dart';

Future<void> main() => DevPuppetPgFixture.register('closure_lock', (fixture) {
  test(
    'expiry waits for the Request row lock before changing the epoch',
    () async {
      final db = fixture();
      final router = await DevMcpRouterFixture.start();
      final puppet = await addMcpPuppet(db, 'locked-author');
      final request = await seedEvaluatingRequest(db, author: puppet.user);
      final before = await readClosure(db, request);
      expectNotDue(before);

      final env = getIt<Env>();
      final blocker = await Connection.open(
        env.pgEndpoint,
        settings: env.pgEndpointSettings,
      );
      addTearDown(blocker.close);
      late Future<http.Response> pending;
      await blocker.runTx((tx) async {
        final pid =
            (await tx.execute('SELECT pg_backend_pid()')).single.single! as int;
        expect(
          await tx.execute(
            Sql.named(
              'SELECT id FROM public.beacon WHERE id = @request FOR UPDATE',
            ),
            parameters: {'request': request},
          ),
          [
            [request],
          ],
        );

        http.Response? early;
        pending = expireDevClosure(
          router,
          actor: puppet.user,
          requestId: request,
        ).then((response) => early = response)..ignore();
        final wait = Stopwatch()..start();
        while (true) {
          expect(
            early,
            isNull,
            reason: 'Expiry returned while locked: ${early?.body}',
          );
          final waiting = await db.query(
            '''
SELECT EXISTS (
  SELECT 1 FROM pg_stat_activity
  WHERE datname = current_database() AND @blocker = ANY(pg_blocking_pids(pid))
)
''',
            {'blocker': pid},
          );
          if (waiting.single.single == true) break;
          if (wait.elapsed >= kStableStateWait) {
            fail('Expiry did not reach the held Request row lock');
          }
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }

        // Counting from an observed database wait avoids passing merely
        // because the HTTP request was slow to reach the router.
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(
          early,
          isNull,
          reason: 'Expiry returned while locked: ${early?.body}',
        );
        expect(await readClosure(db, request), before);
      });

      expectExpirySucceeded(await pending.timeout(kCompletionWait));
      expectFinalizedByExpiry(await readClosure(db, request));
    },
  );
});
