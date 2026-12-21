@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'mcp_coverage_fixture.dart';

const _tool = 'tentura_discussion_read';
const _evidence = 'packages/server/test/agent/parity/m01_pg_test.dart';
const _structuredFields = [
  'replyTo',
  'mentions',
  'quotedFact',
  'attachments',
  'editedAt',
  'reactions',
  'event',
  'linkedItem',
  'promotedRequestId',
  'mentionSpans',
  'myReaction',
  'linkedPollingId',
  'linkedFactCardId',
];

void main() {
  for (final id in ['gql.RoomMessageList', 'gql.RoomMessageTarget']) {
    test('$id is read by $_tool with the structured-read evidence', () {
      final row = inventoryRows(readInventory()).singleWhere(
        (row) => row['id'] == id,
      );
      expect(names(row, 'tools'), contains(_tool));
      expect(row['testPath'], _evidence);
      expect(
        File('$repoRoot/$_evidence').existsSync(),
        isTrue,
        reason: 'The cited evidence must exist',
      );
      if (row['status'] != 'full') {
        expect(
          row['owner'],
          allOf(isA<String>(), isNot('M01'), isNot('')),
          reason: '$id is ${row['status']} without a later gap owner',
        );
      }
    });
  }

  for (final language in ['en', 'ru']) {
    test(
      'the $language guide explains structured items and message_id lookup',
      () {
        final guide = [
          for (final file in Directory(
            'assets/agent_guide/$language',
          ).listSync().whereType<File>())
            if (file.path.endsWith('.md')) file.readAsStringSync(),
        ].join('\n');
        expect(
          guide,
          contains('`$_tool`'),
          reason: 'The $language guide must describe `$_tool`',
        );
        expect(
          guide,
          contains('`message_id`'),
          reason: 'The $language guide must explain lookup by message_id',
        );
        // Structured items: the fields an agent reads, by their wire names.
        for (final field in _structuredFields) {
          expect(
            guide,
            contains('`$field`'),
            reason: 'The $language guide must describe `$field`',
          );
        }
      },
    );
  }
}
