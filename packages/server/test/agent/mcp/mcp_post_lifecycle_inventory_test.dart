@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../posts/mcp_post_tools_fixture.dart';
import 'mcp_coverage_fixture.dart';
import 'mcp_parity_fixture.dart' show legacySchemaSnapshot;

const _evidence = 'packages/server/test/agent/parity/p01_pg_test.dart';

// The arguments every existing Post caller already sends: still the only
// required ones, so old payloads keep working.
const _legacyRequired = {
  'tentura_post_get': ['post_id'],
  'tentura_post_recipients': ['post_id'],
  'tentura_post_draft': ['operation_id', 'body'],
  'tentura_post_attachment_add': ['operation_id', 'post_id', 'file'],
  'tentura_post_attachment_remove': [
    'operation_id',
    'post_id',
    'attachment_id',
  ],
};

// A guide can name each action in its own heading, list, table or prose.
// A bare registry dump is not guidance. The legacy summary already appears
// in the composer guide, so distinguish participation from draft editing.
bool _documents(String paragraph, PostAction action, String language) {
  if (!RegExp('\\b${RegExp.escape(action.tool)}\\b').hasMatch(paragraph)) {
    return false;
  }
  final prose = paragraph.replaceAll(RegExp(r'tentura_\w+'), '');
  final localized = language == 'ru'
      ? RegExp('[а-яё]', caseSensitive: false)
      : RegExp('[a-z]', caseSensitive: false);
  if (!localized.hasMatch(prose)) return false;
  if (action == PostAction.participation) {
    return RegExp(
      'participat|member|role|addressee|recipient|left|участ|роль|роли|адресат|выш|покин',
      caseSensitive: false,
    ).hasMatch(prose);
  }
  return true;
}

void main() {
  Map<String, InventoryJson> rows() => {
    for (final row in inventoryRows(readInventory())) row['id']! as String: row,
  };

  for (final action in PostAction.values) {
    final id = action.id;
    test('$id has Post lifecycle coverage and cites the regression suite', () {
      final row = rows()[id];
      expect(row, isNotNull, reason: '$id left the inventory');
      expect(row!['status'], anyOf('full', 'partial', 'excluded'), reason: id);
      if (row['status'] == 'excluded') {
        expect(
          row['exclusionReason'],
          isA<String>().having((s) => s.trim(), 'reason', isNotEmpty),
        );
      } else {
        expect(names(row, 'tools'), contains(action.tool), reason: id);
        expect(action.tool, startsWith('tentura_'));
        if (row['status'] == 'partial') {
          expect(
            [
              row['reviewedReason'],
              row['partialReason'],
              row['reason'],
              row['gap'],
            ].whereType<String>().any((s) => s.trim().isNotEmpty),
            isTrue,
            reason: '$id needs a reason for partial coverage',
          );
        }
      }
      expect(row['testPath'], _evidence, reason: id);
      expect(
        File('$repoRoot/$_evidence').existsSync(),
        isTrue,
        reason: 'The cited evidence must exist',
      );
    });
  }

  test(
    'the inventory identifies a Post state read without changing legacy arguments',
    () {
      final tools = _snapshotTools();
      for (final MapEntry(key: tool, value: required)
          in _legacyRequired.entries) {
        expect(_input(tools, tool)['required'], unorderedEquals(required));
      }
      expect(
        _input(tools, 'tentura_post_publish')['required'],
        unorderedEquals(['post_id', 'body', 'recipient_ids']),
      );
      final state = rows()['gql.BeaconKindFetch']!;
      if (state['status'] != 'excluded') {
        expect(names(state, 'tools'), contains(PostAction.state.tool));
      } else {
        expect(state['exclusionReason'], isNotEmpty);
      }
    },
  );

  test('the coverage report cites the complete Post lifecycle pg suite', () {
    final source = File('$repoRoot/$_evidence').readAsStringSync();
    expect(source, contains(RegExp(r"@Tags\(\['pg'")));
    for (final suite in [
      'mcp_post_first_responses_pg_test.dart',
      'mcp_post_lifecycle_pg_test.dart',
      'mcp_post_mute_pg_test.dart',
      'mcp_post_visibility_pg_test.dart',
      'mcp_post_shorten_close_pg_test.dart',
      'mcp_post_chat_access_pg_test.dart',
      'mcp_post_lifecycle_inventory_test.dart',
    ]) {
      expect(source, contains(suite));
    }
    final report = coverageArtifact('md');
    for (final action in PostAction.values) {
      expect(report, contains(action.id));
    }
    expect(report, contains(_evidence));
  });

  for (final language in ['en', 'ru']) {
    for (final action in PostAction.values.where(
      (a) => a != PostAction.state,
    )) {
      test('the $language guide documents the Post action ${action.id}', () {
        final paragraphs = Directory('assets/agent_guide/$language')
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => file.path.endsWith('.md'))
            .expand(
              (file) => file.readAsStringSync().split(RegExp(r'\n\s*\n')),
            );
        expect(
          paragraphs.any((p) => _documents(p, action, language)),
          isTrue,
          reason:
              'Missing $language guide entry for ${action.tool} (${action.id})',
        );
      });
    }
  }
}

InventoryJson _snapshotTools() =>
    (jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
            as InventoryJson)['tools']!
        as InventoryJson;

InventoryJson _input(InventoryJson tools, String tool) {
  expect(tools, contains(tool), reason: '$tool is not frozen');
  return (tools[tool]! as InventoryJson)['inputSchema']! as InventoryJson;
}
