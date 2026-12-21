@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../requests/mcp_admission_pg_fixture.dart';
import '../requests/mcp_participants_fixture.dart';
import '../requests/mcp_respond_pg_fixture.dart';
import 'mcp_coverage_fixture.dart';
import 'mcp_parity_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

const _evidence = 'packages/server/test/agent/parity/r01_pg_test.dart';

// Existing shared operation and admission errors predate these actions.
const _existingReasons = {
  'confirmation_required',
  'confirmation_refused',
  'operation_id_reused',
  'operation_in_progress',
  'rate_limited',
  'request_unavailable',
  'request_not_found',
  'admission_not_allowed',
};

Set<String> _tools() => {
  for (final action in ParticipantAction.values) action.tool,
  offerHelpTool,
  acceptTool,
  declineTool,
  removeTool,
};

Future<void> main() => McpPgFixture.register('participant_inventory', (
  fixture,
) {
  for (final action in ParticipantAction.values) {
    test(
      '${action.id} identifies a documented participant tool with authorization, schemas and evidence',
      () {
        final row = rowById(readInventory(), action.id);
        expect(row['status'], anyOf('full', 'partial'));
        expect(names(row, 'tools'), contains(action.tool));
        expect(action.tool, startsWith('tentura_'));
        expect(names(row, 'visibleUnder'), contains('full'));
        if (action == ParticipantAction.standby) {
          expect(names(row, 'tools'), contains(acceptTool));
          expect(row['authorization'], contains('admission.write'));
        }
        if (action == ParticipantAction.offer) {
          expect(names(row, 'tools'), contains(offerHelpTool));
          expect(row['authorization'], contains('requests.write'));
        }
        for (final field in ['inputSchema', 'outputSchema']) {
          expect(row[field], contains(action.tool), reason: field);
        }
        expect(
          row['authorization'],
          matches(
            RegExp(
              r'MCP|OAuth|tentura\.read|admission\.write|requests\.write',
              caseSensitive: false,
            ),
          ),
        );
        expect(row['testPath'], _evidence);
        expect(File('$repoRoot/$_evidence').existsSync(), isTrue);
        final report = coverageArtifact('md');
        final lines = report
            .split('\n')
            .where((line) => line.contains(action.id));
        expect(
          lines,
          contains(
            allOf(
              contains(action.tool),
              contains(row['status']! as String),
              isNot(contains('missing')),
            ),
          ),
        );
        expect(report, contains(_evidence));
      },
    );
  }

  test(
    'participant discovery preserves all frozen names and input and output schemas',
    () async {
      final api = fixture();
      final token = (await api.issue(scopes: authorizeScopes)).access;
      final snapshot =
          jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
              as InventoryJson;
      final listed = await listMcpTools(
        api.probe,
        token,
        revision: snapshot['revision']! as String,
      );
      final live = {
        for (final entry in listedMcpTools(listed)) entry['name']: entry,
      };
      final frozen = snapshot['tools']! as InventoryJson;
      expect(
        frozen.keys,
        containsAll([offerHelpTool, acceptTool, declineTool, removeTool]),
      );
      for (final name in frozen.keys) {
        expect(live, contains(name));
        for (final key in ['inputSchema', 'outputSchema']) {
          expect(
            live[name]![key],
            (frozen[name]! as InventoryJson)[key],
            reason: '$name $key',
          );
        }
      }
      expect(live.keys, containsAll(_tools()));
      final decline = live[ParticipantAction.declineRest.tool]!;
      expect(
        decline['outputSchema'],
        containsPair(
          'properties',
          containsPair('declined_count', containsPair('type', 'integer')),
        ),
      );
    },
  );

  for (final language in ['en', 'ru']) {
    for (final page in ['requests', 'assistant-rules']) {
      test(
        '$language $page names participant actions and their new refusal codes',
        () {
          final guide = File(
            'assets/agent_guide/$language/$page.md',
          ).readAsStringSync();
          final inventory = readInventory();
          final actions = actionDescriptors(inventory);
          for (final tool in _tools()) {
            expect(
              guide,
              matches(RegExp('\\b${RegExp.escape(tool)}\\b')),
              reason: tool,
            );
            expect(actions, contains(tool));
            for (final reason in names(
              actions[tool]!,
              'reasonCodes',
            ).toSet().difference(_existingReasons)) {
              expect(documentedReasonCodes(inventory), contains(reason));
              expect(
                guide,
                matches(RegExp('\\b${RegExp.escape(reason)}\\b')),
                reason: '$tool: $reason',
              );
            }
          }
        },
      );
    }
  }
});
