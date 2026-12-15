@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';
import 'discussion_eval_seed_test_support.dart';
import 'request_eval_seed_test_support.dart';
import 'scenario_grade_test_support.dart';

Future<void> main() async {
  const scenario = 'check-in-discussion';
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_EVAL_CHECK_IN_SEED_TEST_DB',
    defaultNamePrefix: 'tentura_test_eval_check_in_seed',
  );
  final skip = await pgSkipReason(target);

  late OAuthAuthorizeFixture oauth;
  setUpAll(() async {
    oauth = await startTokenFixture(target);
  });

  test(
    'seeds readable outstanding attention and a member’s reply without duplicates',
    () async {
      final fixture = scenarioFixture('check_in_discussion');
      final accounts = await accountIds(oauth.writer);
      final owner = await seedEvalOwner(target.databaseEnv, scenario);
      expect(accounts, isNot(contains(owner)));
      await expectEvalOwnerEmail(oauth, owner, fixture['ownerEmail']);
      final request = await seededDiscussionRequest(
        oauth,
        owner,
        fixture['requestTitle'],
      );

      final api = McpPgFixture(oauth, requestContext: const {});
      final token = await PeopleReadPgFixture(api).token(
        owner,
        scopes: ['tentura.read', 'discussions.read'],
      );
      final attention = readToolOutput(
        await callPeopleReadTool(
          api,
          token,
          'tentura_attention',
          {},
        ),
      );
      expect(
        jsonRows(attention['outstanding']),
        contains(containsPair('requestId', request)),
      );

      final discussion = readToolOutput(
        await callPeopleReadTool(
          api,
          token,
          'tentura_discussion_read',
          {'request_id': request, 'scope': 'discussion'},
        ),
      );
      final message = jsonRows(discussion['items']).singleWhere(
        (row) => switch (row['body']) {
          {'text': final String text} => text == fixture['memberMessage'],
          _ => false,
        },
      );
      final author = message['authorId']! as String;
      expect(author, isNot(owner));
      expect(
        await oauth.query(
          '''
SELECT 1 FROM public.beacon_participant WHERE beacon_id = @request AND user_id = @author
''',
          {'request': request, 'author': author},
        ),
        hasLength(1),
      );
      await expectRepeatSeed(oauth, target, scenario, owner);
    },
    skip: skip,
  );
}
