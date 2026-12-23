@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../requests/mcp_fact_fixture.dart';
import 'mcp_coverage_fixture.dart';
import 'mcp_parity_fixture.dart';
import 'mcp_transport_fixture.dart';

const _evidence = 'packages/server/test/agent/parity/f01_pg_test.dart';

Future<void> main() async {
  for (final entry in factActions.entries) {
    test(
      '${entry.key} records full coverage, read tools and executable evidence in both inventories',
      () {
        final inventory = readInventory();
        final row = rowById(inventory, entry.key);
        expect(row['status'], 'full');
        expect(row['testPath'], _evidence);
        expect(File('$repoRoot/$_evidence').existsSync(), isTrue);
        final report = coverageArtifact('md');
        expect(report, contains(_evidence));
        final name = entry.value;
        expect(names(row, 'tools'), contains(name));
        expect(
          actionDescriptors(inventory)[name],
          allOf(
            containsPair('kind', 'read'),
            containsPair('scopes', ['tentura.read']),
          ),
        );
        expect(
          report.split('\n'),
          contains(
            allOf(
              contains('`${entry.key}`'),
              contains('full'),
              contains(name),
            ),
          ),
        );
      },
    );
  }
  for (final language in ['en', 'ru']) {
    test(
      '$language Request guide documents fact reads and how to fetch fact attachments',
      () {
        final guide = File(
          'assets/agent_guide/$language/requests.md',
        ).readAsStringSync();
        for (final name in factTools) {
          expect(
            RegExp('\\b$name\\b').hasMatch(guide),
            isTrue,
            reason: 'Missing $name in $language',
          );
        }
        final sections = guide.split(RegExp('^#{1,4} ', multiLine: true));
        final fact = RegExp(
          language == 'en' ? r'\bfacts?\b' : 'факт',
          caseSensitive: false,
        );
        final attachment = RegExp(
          language == 'en'
              ? r'\b(attachments?|files?|images?)\b'
              : 'вложени|файл|изображени|прикрепл',
          caseSensitive: false,
        );
        final instruction = RegExp(
          language == 'en'
              ? r'\b(read|fetch|retrieve|download|pass|supply|call|use|get|open)\b'
              : 'чита|чтен|скача|получ|переда|укаж|использ|вызов|откр',
          caseSensitive: false,
        );
        expect(
          sections.any((section) {
            if (!fact.hasMatch(section)) return false;
            return section
                .split(RegExp(r'\n\s*\n'))
                .any(
                  (paragraph) =>
                      paragraph.contains(attachmentRead) &&
                      attachment.hasMatch(paragraph) &&
                      instruction.hasMatch(paragraph),
                );
          }),
          isTrue,
          reason:
              'Explain how to read a fact attachment with $attachmentRead in $language',
        );
      },
    );
  }

  await McpPgFixture.register('fact_discovery', (fixture) {
    test(
      'read-only discovery under tentura.read advertises all six fact tools as non-destructive',
      () async {
        final api = fixture();
        final token = (await api.issue(scopes: ['tentura.read'])).access;
        final tools = listedMcpTools(await listMcpTools(api.probe, token));
        for (final name in factTools) {
          final tool = tools.singleWhere(
            (t) => t['name'] == name,
            orElse: () => {},
          );
          expect(
            tool,
            containsPair(
              'annotations',
              allOf(
                containsPair('readOnlyHint', true),
                containsPair('destructiveHint', false),
              ),
            ),
            reason: name,
          );
        }
      },
    );
    test(
      'a discussion writer must acquire tentura.read before accessing any fact tool',
      () async {
        final api = fixture();
        final token = (await api.issue(scopes: ['discussions.write'])).access;
        for (final name in factTools) {
          final response = await callPeopleReadTool(
            api,
            token,
            name,
            factArgs(name, legacyCallRequest, 'F0a1b2c3d4e5f'),
          );
          expectMcpScopeDenial(response, 'tentura.read');
        }
      },
    );
    test(
      'legacy discovery serves every frozen input and output, fact schemas and attachment reads included',
      () async {
        final api = fixture();
        final token = (await api.issue(scopes: authorizeScopes)).access;
        final tools = listedMcpTools(await listMcpTools(api.probe, token));
        final live = {for (final tool in tools) tool['name']: tool};
        final snapshot =
            jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
                as JsonObject;
        final frozen = snapshot['tools']! as JsonObject;
        for (final entry in frozen.entries) {
          expect(live, contains(entry.key));
          for (final key in ['inputSchema', 'outputSchema']) {
            expect(
              live[entry.key]![key],
              (entry.value! as JsonObject)[key],
              reason: '${entry.key} $key',
            );
          }
        }
        expect(frozen.keys, containsAll(factTools));
      },
    );
  });

  test(
    'live MCP coverage audit accepts the documented fact actions and their parity tests',
    () async {
      expectAccepted(await checkCoverage(), 'Fact read coverage');
      expect(coverageArtifact('md'), contains(_evidence));
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
