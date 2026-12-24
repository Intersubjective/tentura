@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart';
import 'dev_mcp_pg_fixture.dart';
import 'dev_puppet_pg_fixture.dart';
import 'dev_user_tools_test_support.dart';

Future<void> main() => DevPuppetPgFixture.register('daily_quota', (fixture) {
  test(
    'daily cap refuses puppet 501 even after a successful erasure',
    () async {
      final db = fixture();
      final router = await DevMcpRouterFixture.start();
      // Use real creates so the test works with any durable quota store.
      const run = 'daily-quota';
      final erased = await createDevUser(router, run, 'first');
      for (var i = 2; i <= 500; i++) {
        await createDevUser(router, run, 'puppet-$i');
      }
      expect(
        devToolOutput(await router.call('dev_user_erase', {'user_id': erased})),
        {'user_id': erased},
      );

      Future<List<Object?>> counts() async => (await db.query('''
SELECT (SELECT count(*) FROM public."user"),
       (SELECT count(*) FROM public.dev_puppet)
''')).single.toList();

      final before = await counts();
      expect(before, [499, 499]);
      final response = await requestDevUser(router, 'another-run', 'extra');
      expect(
        [requireResult(response), await counts()],
        [
          allOf(
            containsPair('isError', true),
            containsPair(
              'structuredContent',
              containsPair('code', 'rate_limited'),
            ),
          ),
          before,
        ],
        reason: response.body,
      );
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
});
