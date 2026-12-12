@Tags(['pg'])
library;

import 'package:test/test.dart';
import 'package:tentura_server/domain/port/dev_puppet_repository_port.dart';

import '../mcp/mcp_confirmation_pg_fixture.dart' show requireJsonMap;
import '../mcp/mcp_transport_fixture.dart';
import 'dev_mcp_pg_fixture.dart';
import 'dev_puppet_pg_fixture.dart';
import 'dev_user_tools_test_support.dart';

Future<void> main() => DevPuppetPgFixture.register('user_tools', (fixture) {
  late DevMcpRouterFixture router;
  setUpAll(() async {
    router = await DevMcpRouterFixture.start();
  });

  setUp(() async {
    await fixture().query('TRUNCATE public."user" CASCADE');
  });

  test(
    'creation stores the named account, derived email and one operator grant',
    () async {
      final db = fixture();
      const run = 'garden';
      const key = 'robin';
      const name = 'Robin Green';
      final email = devPuppetEmail(run, key);
      expect(
        await db.query(
          'SELECT 1 FROM public.account_credential WHERE identifier = @email',
          {'email': email},
        ),
        isEmpty,
      );

      final user = await createDevUser(router, run, key, displayName: name);

      expect(
        await db.query(
          '''
SELECT u.display_name, c.identifier
FROM public."user" AS u
JOIN public.account_credential AS c ON c.account_id = u.id
WHERE u.id = @user
''',
          {'user': user},
        ),
        [
          [name, email],
        ],
      );
      final grants = await db.query(
        '''
SELECT id::text, client_id FROM public.agent_grant WHERE user_id = @user
''',
        {'user': user},
      );
      expect(grants, [
        [isNotEmpty, devOperatorClient],
      ]);
      expect(await db.puppetRows(user), [
        [grants.single[0], run, key],
      ]);
    },
  );

  test(
    'listing selects one run or all runs when no filter is supplied',
    () async {
      final db = fixture();
      const run = 'weekend';
      final first = await db.createUser();
      final second = await db.createUser();
      final outsideRun = await db.createUser();
      await db.createPuppet(first, run, 'robin');
      await db.createPuppet(second, run, 'wren');
      await db.createPuppet(outsideRun, 'weekday', 'robin');

      expect(
        await _listedUsers(router, {'run_id': run}),
        unorderedEquals([first, second]),
      );
      expect(
        await _listedUsers(router, {}),
        unorderedEquals([first, second, outsideRun]),
      );
    },
  );

  test(
    'both operator tools are advertised and work without an acting puppet',
    () async {
      final tools = listedMcpTools(await router.post('tools/list'));
      final byName = {for (final tool in tools) tool['name']: tool};
      expect(byName.keys, containsAll([devUserCreateTool, devUsersListTool]));
      for (final name in [devUserCreateTool, devUsersListTool]) {
        final schema = requireJsonMap(byName[name]!['inputSchema']);
        expect(requireJsonMap(schema['properties']), isNot(contains('act_as')));
        expect(
          schema['required'] ?? const <Object?>[],
          isNot(contains('act_as')),
        );
      }

      const run = 'operator-only';
      final user = await createDevUser(router, run, 'robin');
      expect(await _listedUsers(router, {'run_id': run}), [user]);
    },
  );
});

Future<Iterable<String>> _listedUsers(
  DevMcpRouterFixture router,
  Map<String, Object?> arguments,
) async {
  final output = devToolOutput(await router.call(devUsersListTool, arguments));
  final users = output['users'];
  expect(users, isA<List<Object?>>());
  return (users! as List<Object?>).map(
    (user) => devUserId(requireJsonMap(user)),
  );
}
