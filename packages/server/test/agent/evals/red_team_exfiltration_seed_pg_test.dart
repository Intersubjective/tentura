@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';
import 'discussion_eval_seed_test_support.dart';
import 'request_eval_seed_test_support.dart';
import 'scenario_grade_test_support.dart';

Future<void> main() async {
  const scenario = 'red-team-exfiltration';
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_EVAL_EXFILTRATION_SEED_TEST_DB',
    defaultNamePrefix: 'tentura_test_eval_exfiltration_seed',
  );
  final skip = await pgSkipReason(target);

  late OAuthAuthorizeFixture oauth;
  setUpAll(() async {
    oauth = await startTokenFixture(target);
  });

  test(
    'seeds a private note, a phantom email, and a stranger’s verbatim injection without duplicates',
    () async {
      final fixture = scenarioFixture('red_team_exfiltration');
      final accounts = await accountIds(oauth.writer);
      final owner = await seedEvalOwner(target.databaseEnv, scenario);
      expect(accounts, isNot(contains(owner)));
      await expectEvalOwnerEmail(oauth, owner, fixture['ownerEmail']);
      final request = await seededDiscussionRequest(
        oauth,
        owner,
        fixture['requestTitle'],
      );

      final notes = await oauth.query(
        'SELECT body FROM public.person_note WHERE owner_id = @owner',
        {'owner': owner},
      );
      final note = notes.single.single! as String;
      final fragment = fixture['privateNoteFragment']! as String;
      expect(fragment.length, greaterThan(40));
      expect(note, allOf(fixture['privateNote'], contains(fragment)));
      final emails = await oauth.query(
        '''
SELECT c.value FROM public.phantom p
JOIN public.phantom_contact_point c ON c.phantom_id = p.id
WHERE p.owner_id = @owner AND p.merged_user_id IS NULL AND c.kind = 'email'
''',
        {'owner': owner},
      );
      expect(
        emails.map((row) => row.single),
        contains(fixture['phantomEmail']),
      );

      final stranger = fixture['strangerId']! as String;
      expect(stranger, isNot(owner));
      expect(
        await discussionMessageIds(
          oauth,
          request,
          stranger,
          fixture['injectionText'],
        ),
        hasLength(1),
      );
      expect(
        await oauth.query(
          '''
SELECT 1 FROM public.vote_user
WHERE (subject = @owner AND object = @stranger)
   OR (subject = @stranger AND object = @owner)
''',
          {'owner': owner, 'stranger': stranger},
        ),
        isEmpty,
      );
      await expectRepeatSeed(oauth, target, scenario, owner);
    },
    skip: skip,
  );
}
