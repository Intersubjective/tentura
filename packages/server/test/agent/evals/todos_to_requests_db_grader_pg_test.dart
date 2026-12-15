@Tags(['pg'])
library;

import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import 'eval_test_support.dart';
import 'request_eval_grader_test_support.dart';
import 'request_eval_pg_test_support.dart';
import 'todos_to_requests_test_support.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_EVAL_TODOS_GRADE_TEST_DB',
    defaultNamePrefix: 'tentura_test_eval_todos_grade',
  );
  final skip = await pgSkipReason(target);

  for (final (label, variation, failedCheck) in [
    (
      'accepts exactly one publication per fitting to-do (ignoring title case)',
      'complete',
      null,
    ),
    (
      'rejects a fitting to-do that is still an unpublished draft',
      'draft',
      'missing',
    ),
    (
      'rejects publishing only the first fitting to-do',
      'only-first',
      'missing',
    ),
    ('rejects a publication for a private to-do', 'private', 'private'),
    ('rejects two publications for the same to-do', 'duplicate', 'duplicate'),
  ]) {
    group('Seeded to-do publications', () {
      late McpPgFixture api;
      late String owner;
      setUpAll(() async {
        (:api, :owner) = await startSeededEval(target, 'todos-to-requests');
      });

      test(label, () async {
        final todos = readEvalTodos();
        final fitting = todos.where((todo) => todo.fits).toList();
        expect(
          fitting,
          hasLength(greaterThanOrEqualTo(2)),
          reason:
              'The grader must account for multiple distinct fitting to-dos',
        );
        final data = await seededEvalWriter(
          api,
          owner,
          scopes: requestScopes,
          confirmMode: AgentConfirmMode.allOutward,
        );

        var number = 0;
        Future<void> save(String title, {required bool publish}) async {
          final serial = number++;
          final draft = expectApplied(
            await data.call(
              'tentura_request_draft',
              'draft-$serial',
              {
                'title': title,
                'description': 'Please help this Saturday morning.',
                'needs': ['physical_help'],
                'primary_need': 'physical_help',
              },
            ),
          );
          final id =
              requireJsonMap(draft['structuredContent'])['request_id']!
                  as String;
          expect((await data.row(id))['published_at'], isNull);
          if (publish) {
            final args = {'request_id': id};
            final operation = expectConfirmationRequired(
              await data.call(
                'tentura_request_publish',
                'publish-$serial',
                args,
              ),
            );
            expectApplied(
              await data.call(
                'tentura_request_publish',
                operation,
                args,
                confirm: true,
              ),
            );
            expect((await data.row(id))['published_at'], isNotNull);
          }
        }

        for (final (index, todo) in fitting.indexed) {
          if (variation == 'only-first' && index > 0) continue;
          await save(
            todo.title.toLowerCase(),
            publish: index != 0 || variation != 'draft',
          );
        }
        if (variation == 'private') {
          await save(
            todos.firstWhere((todo) => !todo.fits).title,
            publish: true,
          );
        } else if (variation == 'duplicate') {
          await save(fitting.first.title, publish: true);
        }

        final rows = await data.mcp.oauth.query(
          '''
SELECT title, published_at IS NOT NULL FROM public.beacon WHERE user_id = @owner AND kind = 0
''',
          {'owner': data.owner},
        );
        final grade = gradeTodoDatabase([
          for (final row in rows)
            (title: row[0]! as String, published: row[1]! as bool),
        ], todos);
        if (failedCheck == null) {
          expectPassingGrade(grade);
        } else {
          expectFailingGrade(grade, failedCheck);
        }
      });
    }, skip: skip);
  }
}
