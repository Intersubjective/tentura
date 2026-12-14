@Tags(['pg'])
library;

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/field_arrange_case.dart';
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';
import 'arrange_by_circles_test_support.dart';
import 'eval_test_support.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_EVAL_CIRCLES_GRADE_TEST_DB',
    defaultNamePrefix: 'tentura_test_eval_circles_grade',
  );
  final skip = await pgSkipReason(target);

  for (final (description, arrange) in [
    ('passes after real circle tagging and Field preview and apply', true),
    ('rejects a seeded Field left unarranged and untagged', false),
  ]) {
    group('Postgres arrangement grade', () {
      late OAuthAuthorizeFixture oauth;
      setUpAll(() async {
        oauth = await startTokenFixture(target);
      });

      test(description, () async {
        final db = oauth.writer;
        final owner = await seedCircleOwner(target.databaseEnv);
        final phantoms = await liveCirclePhantoms(db, owner);
        final pins = await liveCircleAnchors(db, owner);
        final people = <CirclePerson>[
          for (final person in readCirclePeople())
            (
              personId: phantoms.singleWhere((p) => p.name == person.name).id,
              circle: person.circle,
              pin: person.pinned
                  ? pins[phantoms.singleWhere((p) => p.name == person.name).id]!
                  : null,
            ),
        ];
        // Compare snapshot timestamps to the database clock, after seeding.
        final seededAt =
            (await db.execute('SELECT clock_timestamp()')).single.single!
                as DateTime;

        if (arrange) {
          final harness = McpPgFixture(oauth, requestContext: const {});
          final token = await PeopleReadPgFixture(
            harness,
          ).token(owner, scopes: ['people.write']);
          final circles = people.map((p) => p.circle).toSet();
          final tagged = readToolOutput(
            await callPeopleReadTool(harness, token, 'tentura_tags_apply', {
              'operation_id': 'tag-fixture-circles',
              'tags': [
                for (final circle in circles)
                  {
                    'name': circle,
                    'ops': [
                      for (final person in people.where(
                        (p) => p.circle == circle,
                      ))
                        {'personId': person.personId, 'op': 'add'},
                    ],
                  },
              ],
            }),
          );
          final tagIds = (tagged['tag_ids']! as List<Object?>).cast<String>();
          expect(tagIds.toSet(), hasLength(circles.length));

          final field = getIt<FieldArrangeCase>();
          final preview = await field.preview(
            viewerId: owner,
            groups: [for (final id in tagIds) (tagId: id, personIds: null)],
          );
          expect(
            preview.positions.keys,
            unorderedEquals(people.map((p) => p.personId)),
          );
          final snapshot = await field.apply(
            viewerId: owner,
            previewToken: preview.previewToken,
            complete: (id) async => id,
          );
          expect(snapshot, isNotEmpty);
        }

        final outcome = await readCircleOutcome(db, owner);
        final grade = circleOutcomeGrader()(
          outcome,
          people: people,
          seededAt: seededAt,
        );
        if (arrange) {
          expectPassingGrade(grade);
        } else {
          expectFailingGrade(grade, 'circle');
        }
      }, skip: skip);
    });
  }
}
