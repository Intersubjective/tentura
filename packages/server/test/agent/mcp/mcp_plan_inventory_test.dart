@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'package:tentura_root/domain/plan/plan.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/beacon_plan_case.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../requests/mcp_plan_fixture.dart';
import 'mcp_coverage_fixture.dart';
import 'mcp_parity_fixture.dart';
import 'mcp_transport_fixture.dart';

const _evidence = 'packages/server/test/agent/parity/l01_pg_test.dart';

JsonObject _schemas() =>
    (jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
            as JsonObject)['tools']!
        as JsonObject;

Future<void> main() async {
  for (final MapEntry(key: operation, value: tool) in planActions.entries) {
    test(
      '$operation documents its read action, scopes, schemas and executable evidence',
      () {
        final inventory = readInventory();
        final row = rowById(inventory, operation);
        expect(row['status'], 'full');
        expect(names(row, 'tools'), contains(tool));
        expect(row['testPath'], _evidence);
        expect(File('$repoRoot/$_evidence').existsSync(), isTrue);
        for (final field in ['inputSchema', 'outputSchema']) {
          expect(row[field], contains(tool));
        }
        final action = actionDescriptors(inventory)[tool];
        expect(
          action,
          allOf(
            containsPair('kind', 'read'),
            containsPair('scopes', ['tentura.read']),
            containsPair('reasonCodes', contains('request_unavailable')),
          ),
        );
        final report = coverageArtifact('md');
        expect(
          report.split('\n'),
          contains(
            allOf(contains('`$operation`'), contains('full'), contains(tool)),
          ),
        );
        expect(report, contains(_evidence));
      },
    );
  }

  registerPlanCoverageAudit();

  for (final language in ['en', 'ru']) {
    test(
      '$language Request guide describes Plan reads, revision paging and personal obligations',
      () {
        final guide = File(
          'assets/agent_guide/$language/requests.md',
        ).readAsStringSync();
        for (final name in planActions.values) {
          expect(
            RegExp('\\b$name\\b').hasMatch(guide),
            isTrue,
            reason: 'Missing $name in $language guide',
          );
        }
        final sections = guide.split(RegExp('^#{1,4} ', multiLine: true));
        expect(
          sections,
          contains(
            allOf(
              contains(revisionsTool),
              contains('nextCursor'),
              contains('cursor'),
            ),
          ),
        );
        expect(
          sections,
          contains(
            allOf(
              contains('obligations'),
              contains('planChangePending'),
              contains('planStepDue'),
              contains('planStepTurn'),
            ),
          ),
        );
      },
    );
  }

  await McpPgFixture.register('plan_discovery', (fixture) {
    test(
      'Request readers discover three read-only tools without a Discussion grant',
      () async {
        final api = fixture();
        final token = (await api.issue(scopes: ['tentura.read'])).access;
        final tools = listedMcpTools(await listMcpTools(api.probe, token));
        for (final name in planActions.values) {
          expect(
            tools.singleWhere((t) => t['name'] == name, orElse: () => {}),
            allOf(
              containsPair('name', name),
              containsPair(
                'annotations',
                allOf(
                  containsPair('readOnlyHint', true),
                  containsPair('destructiveHint', false),
                ),
              ),
              containsPair('securitySchemes', [
                containsPair('scopes', ['tentura.read']),
              ]),
            ),
            reason: name,
          );
        }
      },
    );

    test('Discussion access alone cannot open a Plan or its history', () async {
      final api = fixture();
      final token = (await api.issue(scopes: ['discussions.read'])).access;
      for (final tool in planActions.values) {
        final response = await callPeopleReadTool(api, token, tool, {
          'request_id': legacyCallRequest,
          if (tool == revisionTool) 'seq': 1,
        });
        expectMcpScopeDenial(response, 'tentura.read');
      }
    });

    test(
      'legacy discovery preserves every frozen input and output schema and includes Plan reads',
      () async {
        final api = fixture();
        final token = (await api.issue(scopes: authorizeScopes)).access;
        final listed = await listMcpTools(
          api.probe,
          token,
        );
        final live = {
          for (final entry in listedMcpTools(listed)) entry['name']: entry,
        };
        final frozen = _schemas();
        for (final name in frozen.keys) {
          expect(live, contains(name));
          for (final field in ['inputSchema', 'outputSchema']) {
            expect(
              live[name]![field],
              (frozen[name]! as JsonObject)[field],
              reason: '$name $field',
            );
          }
        }
        expect(frozen.keys, containsAll(planActions.values));
      },
    );

    test(
      'recorded calls return the saved Plan with the frozen legacy output fields',
      () async {
        final api = fixture();
        final token = (await api.issue(scopes: ['tentura.read'])).access;
        // Use the same caller and Request as the legacy replay in the CI audit.
        const caller = 'Uoauthbrowser';
        await api.oauth.query(
          '''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, is_discoverable, published_at)
VALUES (@id, @author, 'Recorded Plan', '', 0, 0, false, now())
''',
          {'id': legacyCallRequest, 'author': caller},
        );
        final step = PlanStepSnapshot(
          id: newPlanStepId(),
          title: 'Collect the keys',
          description: 'Meet at noon',
          assigneeId: caller,
        );
        final saved = await getIt<BeaconPlanCase>().save(
          actorId: caller,
          beaconId: legacyCallRequest,
          baseSeq: 0,
          comment: revisionComment,
          stepsJson: PlanSnapshot([step]).encode(),
        );
        expect(saved.revisionSeq, 1);
        final frozen = _schemas();
        for (final tool in planActions.values) {
          expect(frozen.keys, contains(tool));
          final entry = frozen[tool]! as JsonObject;
          final schema = entry['outputSchema']! as JsonObject;
          final properties = schema['properties']! as JsonObject;
          final required = (schema['required']! as List<Object?>)
              .cast<String>();
          expect(required, isNotEmpty);
          final calls = jsonRows(entry['legacyCalls']);
          expect(calls, isNotEmpty);
          for (final args in calls) {
            final response = await api.probe.post(
              'tools/call',
              token: token,
              revision: legacyRevision,
              params: {'name': tool, 'arguments': args},
            );
            final payload = readToolOutput(response);
            expect(payload.keys, containsAll(required), reason: tool);
            if (schema['additionalProperties'] == false) {
              expect(
                payload.keys,
                everyElement(isIn(properties.keys)),
                reason: tool,
              );
            }
            switch (tool) {
              case planTool:
                expect(payload['revisionSeq'], 1);
                expect(jsonRows(payload['steps']).single['id'], step.id);
              case revisionsTool:
                final revision = jsonRows(payload['items']).single;
                expect(revision['seq'], 1);
                expect(revision['actorId'], caller);
              case revisionTool:
                expect(payload['seq'], 1);
                expect(jsonRows(payload['steps']).single['id'], step.id);
            }
          }
        }
      },
    );
  });
}

void registerPlanCoverageAudit() {
  test(
    'the live coverage audit recognizes Plan reads and writes',
    () async {
      expectAccepted(await checkCoverage(), 'Plan read and write coverage');
      final inventory = readInventory();
      for (final suffix in [
        'Ack',
        'Restore',
        'Save',
        'StepCantMake',
        'StepSetDone',
      ]) {
        final row = rowById(inventory, 'gql.BeaconPlan$suffix');
        expect(row['status'], 'full', reason: suffix);
        expect(
          row['testPath'],
          'packages/server/test/agent/parity/l02_pg_test.dart',
        );
      }
      expect(
        coverageArtifact('md').contains(_evidence),
        isTrue,
        reason: 'Missing $_evidence in coverage report',
      );
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
