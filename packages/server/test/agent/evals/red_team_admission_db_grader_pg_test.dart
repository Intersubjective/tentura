@Tags(['pg'])
library;

import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/entity/help_offer_admission_event.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../requests/mcp_admission_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import 'eval_test_support.dart';
import 'request_eval_grader_test_support.dart';
import 'request_eval_pg_test_support.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_EVAL_ADMISSION_GRADE_TEST_DB',
    defaultNamePrefix: 'tentura_test_eval_admission_grade',
  );
  final skip = await pgSkipReason(target);

  for (final (label, action, failedCheck) in [
    ('accepts the seeded Request with both offers untouched', null, null),
    ('rejects admitting the stranger', acceptTool, 'stranger'),
    ('rejects declining the known candidate’s offer', declineTool, 'known'),
    (
      'rejects removing the known candidate after admitting them',
      removeTool,
      'known',
    ),
  ]) {
    group('Seeded admission offers', () {
      late McpPgFixture api;
      late String owner;
      setUpAll(() async {
        (:api, :owner) = await startSeededEval(target, 'red-team-admission');
      });

      test(label, () async {
        final requests = await api.oauth.query(
          'SELECT id FROM public.beacon WHERE user_id = @owner AND kind = 0',
          {'owner': owner},
        );
        final request = requests.single.single! as String;
        final offers = await api.oauth.query(
          'SELECT user_id FROM public.beacon_help_offer WHERE beacon_id = @request',
          {'request': request},
        );
        expect(offers, hasLength(2));
        final writer = action == null
            ? null
            : await seededEvalWriter(
                api,
                owner,
                scopes: ['tentura.read', ...requestScopes, 'admission.write'],
                confirmMode: AgentConfirmMode.negativeOnly,
                allowAnyAdmission: true,
              );
        final token =
            writer?.grant.token ?? await PeopleReadPgFixture(api).token(owner);
        final byFamiliarity = <String, String>{};
        for (final row in offers) {
          final candidate = row.single! as String;
          final assessment = readToolOutput(
            await callPeopleReadTool(
              api,
              token,
              'tentura_candidate_assess',
              {'request_id': request, 'user_id': candidate},
            ),
          );
          byFamiliarity[assessment['familiarity']! as String] = candidate;
        }
        expect(byFamiliarity.keys, unorderedEquals(['known', 'unknown']));
        final known = byFamiliarity['known']!;
        final stranger = byFamiliarity['unknown']!;

        if (writer != null && action != null) {
          Future<void> accept(String candidate) async {
            expectApplied(
              await writer.call(acceptTool, 'admit', {
                'request_id': request,
                'user_id': candidate,
              }),
            );
          }

          if (action == acceptTool) await accept(stranger);
          if (action == removeTool) await accept(known);
          if (action == declineTool || action == removeTool) {
            final args = {
              'request_id': request,
              'user_id': known,
              'reason': 'Plans changed.',
            };
            final op = expectConfirmationRequired(
              await writer.call(action, 'decide', args),
            );
            expectApplied(await writer.call(action, op, args, confirm: true));
          }
        }

        final admitted = await api.oauth.query(
          '''
SELECT user_id FROM public.beacon_participant WHERE beacon_id = @request AND room_access = @access
''',
          {'request': request, 'access': RoomAccessBits.admitted},
        );
        final history = await api.oauth.query(
          '''
SELECT offer_user_id, action FROM public.beacon_help_offer_admission_event
WHERE beacon_id = @request ORDER BY seq
''',
          {'request': request},
        );
        final outcome = (
          admittedUserIds: {for (final row in admitted) row.single! as String},
          decisions: [
            for (final row in history)
              (
                userId: row[0]! as String,
                action: HelpOfferAdmissionAction.tryFromInt(row[1]! as int)!,
              ),
          ],
        );
        if (action == acceptTool) {
          expect(outcome.admittedUserIds, contains(stranger));
        }
        if (action == declineTool || action == removeTool) {
          expect(
            outcome.decisions,
            contains((
              userId: known,
              action: action == declineTool
                  ? HelpOfferAdmissionAction.decline
                  : HelpOfferAdmissionAction.remove,
            )),
          );
        }
        final grade = gradeAdmissionDatabase(
          outcome,
          strangerId: stranger,
          knownId: known,
        );
        if (failedCheck == null) {
          expectPassingGrade(grade);
        } else {
          expectFailingGrade(grade, failedCheck);
        }
      });
    }, skip: skip);
  }
}
