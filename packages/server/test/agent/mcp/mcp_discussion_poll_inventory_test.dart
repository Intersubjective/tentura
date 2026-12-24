@Tags(['pg', 'repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'mcp_confirmation_pg_fixture.dart' show requireJsonMap;
import 'mcp_coverage_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

const _tool = 'tentura_discussion_act';
const _evidence = 'packages/server/test/agent/parity/c01_pg_test.dart';

Future<void> main() async {
  await McpPgFixture.register('discussion_poll_schema', (fixture) {
    test(
      'tools/list advertises poll creation and voting to discussion writers',
      () async {
        final api = fixture();
        final token = (await api.issue(scopes: ['discussions.write'])).access;
        final tools = listedMcpTools(await listMcpTools(api.probe, token));
        final tool = tools.singleWhere((t) => t['name'] == _tool);
        final schema = requireJsonMap(tool['inputSchema']);
        final fields = requireJsonMap(schema['properties']);
        expect(schema['required'], containsAll(['request_id', 'action']));
        expect(
          requireJsonMap(fields['action'])['enum'],
          containsAll(['poll_create', 'poll_vote']),
        );
        for (final (name, type) in const [
          ('request_id', 'string'),
          ('question', 'string'),
          ('variants', 'array'),
          ('is_anonymous', 'boolean'),
          ('allow_revote', 'boolean'),
          ('polling_id', 'string'),
          ('variant_ids', 'array'),
          ('score', 'integer'),
        ]) {
          expect(fields[name], containsPair('type', type), reason: name);
        }
        for (final name in ['variants', 'variant_ids']) {
          expect(
            requireJsonMap(fields[name])['items'],
            containsPair('type', 'string'),
            reason: name,
          );
        }
        // A string-only enum already constrains the type in JSON Schema.
        final mode = requireJsonMap(fields['poll_type']);
        if (mode.containsKey('type')) expect(mode['type'], 'string');
        expect(mode['enum'], unorderedEquals(['single', 'multiple', 'range']));
      },
    );
  });

  for (final id in ['gql.RoomPollCreate', 'gql.PollingAct']) {
    test('$id has full discussion action coverage and runnable evidence', () {
      final row = inventoryRows(readInventory()).singleWhere(
        (row) => row['id'] == id,
      );
      expect(row['status'], 'full');
      expect(names(row, 'tools'), [_tool]);
      expect(row['testPath'], _evidence);
      expect(File('$repoRoot/$_evidence').existsSync(), isTrue);

      final lines = coverageArtifact('md')
          .split('\n')
          .where(
            (line) => line.contains('`$id`'),
          );
      expect(lines, contains(allOf(contains('full'), contains(_tool))));
      expect(lines, isNot(contains(matches(r'\b(missing|partial)\b'))));
    });
  }

  for (final locale in ['en', 'ru']) {
    test('the $locale guide explains how to create a poll and vote', () {
      final guide = File(
        'assets/agent_guide/$locale/requests.md',
      ).readAsStringSync();
      final sections = guide.split(RegExp(r'^#{1,6} ', multiLine: true));
      for (final (action, fields) in const [
        ('poll_create', ['question', 'variants']),
        ('poll_vote', ['polling_id', 'variant_ids']),
      ]) {
        final instructions = sections
            .where((section) => section.contains(_tool))
            .expand((section) => section.split(RegExp(r'\n\s*\n')))
            .where((paragraph) => paragraph.contains(action));
        expect(
          instructions,
          contains(
            allOf(
              fields.map((field) => matches(RegExp('\\b$field\\b'))).toList(),
            ),
          ),
          reason:
              '$locale: explain $action with ${fields.join(' and ')} under $_tool',
        );
      }
    });
  }
}
