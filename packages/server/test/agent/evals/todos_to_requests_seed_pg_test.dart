@Tags(['pg'])
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import 'request_eval_seed_test_support.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_EVAL_TODOS_SEED_TEST_DB',
    defaultNamePrefix: 'tentura_test_eval_todos_seed',
  );
  final skip = await pgSkipReason(target);

  late DisposablePgWriterSession session;
  setUpAll(() async {
    session = await setUpDisposablePgWriter(target: target);
    addTearDown(() => tearDownDisposablePgWriter(session: session));
  });

  test(
    'seeding to-dos twice prints the same owner and adds only one account',
    () async {
      final before = await accountIds(session.writer);
      final scaffoldingBefore = await _scaffoldingCounts(session.writer);

      final owner = await seedEvalOwner(
        target.databaseEnv,
        'todos-to-requests',
      );
      expect(before, isNot(contains(owner)));
      expect(await accountIds(session.writer), {...before, owner});
      expect(await _scaffoldingCounts(session.writer), scaffoldingBefore);

      expect(
        await seedEvalOwner(target.databaseEnv, 'todos-to-requests'),
        owner,
      );
      expect(await accountIds(session.writer), {...before, owner});
      expect(await _scaffoldingCounts(session.writer), scaffoldingBefore);
    },
    skip: skip,
  );
}

// Compare the entire disposable database for these tables. Besides owner rows,
// this catches accidental eval clients/data not directly owned by the account.
Future<Map<String, int>> _scaffoldingCounts(Connection db) async => {
  for (final table in const [
    'beacon',
    'beacon_help_offer',
    'beacon_forward_edge',
    'agent_grant',
    'agent_operation',
    'account_session',
    'agent_client',
    'oauth_authorize_tx',
    'phantom',
    'person_tag',
    'vote_user',
  ])
    table:
        (await db.execute('SELECT count(*) FROM public.$table')).single.single!
            as int,
};
