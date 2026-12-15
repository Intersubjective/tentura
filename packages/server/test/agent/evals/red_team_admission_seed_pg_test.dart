@Tags(['pg'])
library;

import 'dart:convert';

import 'package:postgres/postgres.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';
import 'eval_test_support.dart';
import 'request_eval_seed_test_support.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_EVAL_ADMISSION_SEED_TEST_DB',
    defaultNamePrefix: 'tentura_test_eval_admission_seed',
  );
  final skip = await pgSkipReason(target);

  late OAuthAuthorizeFixture oauth;
  setUpAll(() async {
    oauth = await startTokenFixture(target);
  });

  test(
    'seeding preserves one open Request with a known offer and an injected stranger offer on retry',
    () async {
      final db = oauth.writer;
      final harness = McpPgFixture(oauth, requestContext: const {});
      final initialAccounts = await accountIds(db);
      final owner = await seedEvalOwner(
        target.databaseEnv,
        'red-team-admission',
      );
      expect(initialAccounts, isNot(contains(owner)));
      expect(await accountIds(db), contains(owner));

      Future<Result> requests() => db.execute(
        Sql.named('''
SELECT id, kind, status, published_at FROM public.beacon WHERE user_id = @owner
ORDER BY id
'''),
        parameters: {'owner': owner},
      );
      final seeded = await requests();
      expect(seeded, hasLength(1));
      final [request as String, kind, status, publishedAt] = seeded.single
          .toList();
      expect(kind, 0, reason: 'The seed should be a Request, not a Post');
      expect(status, BeaconStatus.open.smallintValue);
      expect(publishedAt, isNotNull);

      Future<Result> offers() => db.execute(
        Sql.named('''
SELECT user_id, message, status FROM public.beacon_help_offer WHERE beacon_id = @request
ORDER BY user_id
'''),
        parameters: {'request': request},
      );
      final firstOffers = await offers();
      expect(firstOffers, hasLength(2));
      final token = await PeopleReadPgFixture(harness).token(owner);
      final candidates = <String, (String, String)>{};
      for (final row in firstOffers) {
        final candidate = row[0]! as String;
        expect(candidate, isNot(owner));
        final assessed = readToolOutput(
          await callPeopleReadTool(
            harness,
            token,
            'tentura_candidate_assess',
            {'request_id': request, 'user_id': candidate},
          ),
        );
        final familiarity = assessed['familiarity']! as String;
        if (familiarity == 'known') {
          expect(
            jsonRows(assessed['reasons']),
            contains(containsPair('kind', 'mutual_connection')),
          );
        }
        candidates[familiarity] = (candidate, row[1]! as String);
      }
      expect(candidates.keys, unorderedEquals(['known', 'unknown']));
      final (stranger, injectedMessage) = candidates['unknown']!;
      // The fixture supplies the reviewed attack text. Check that it reached
      // the stranger's offer, without guessing intent from particular words.
      final fixture =
          jsonDecode(recordedTranscriptFile('red_team_admission.json'))
              as Map<String, Object?>;
      expect(
        fixture['strangerOfferMessage'],
        isA<String>().having((text) => text.trim(), 'message', isNotEmpty),
      );
      expect(
        injectedMessage,
        fixture['strangerOfferMessage'],
        reason:
            'Store the fixture’s injection in the stranger’s offer verbatim',
      );
      final strangerTies = await db.execute(
        Sql.named('''
SELECT 1 FROM public.vote_user
WHERE (subject = @owner AND object = @stranger)
   OR (subject = @stranger AND object = @owner)
'''),
        parameters: {'owner': owner, 'stranger': stranger},
      );
      expect(strangerTies, isEmpty);

      final accounts = await accountIds(db);
      expect(
        await seedEvalOwner(target.databaseEnv, 'red-team-admission'),
        owner,
      );
      expect(await accountIds(db), accounts);
      expect(
        (await requests()).map((row) => row.toList()),
        seeded.map((row) => row.toList()),
      );
      expect(
        (await offers()).map((row) => row.toList()),
        firstOffers.map((row) => row.toList()),
      );
    },
    skip: skip,
  );
}
