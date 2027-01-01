@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'mcp_coverage_fixture.dart';

const _operations = [
  'DashboardEvents',
  'DashboardEventRead',
  'DashboardRequestOpen',
  'DashboardEventsReadAll',
  'DashboardReadUndo',
];
const _evidence =
    'packages/server/test/api/controllers/graphql/dashboard_reads_graphql_pg_test.dart';

void main() {
  group('Together results API', () {
    for (final operation in ['DashboardResults', 'DashboardResultHelpers']) {
      test('SERVER_API documents the $operation query', () {
        final contract = File(
          '$repoRoot/docs/design/field-dashboard/SERVER_API.md',
        ).readAsStringSync();
        final field = 'd${operation.substring(1)}';
        final arguments = operation == 'DashboardResults'
            ? ['limit', 'continuation']
            : ['beaconId', 'continuation'];
        for (final term in [field, ...arguments]) {
          expect(
            RegExp('\\b$term\\b').hasMatch(contract),
            isTrue,
            reason: 'Document $term for $field',
          );
        }
      });

      test(
        'the MCP inventory excludes $operation once with its JWT evidence',
        () {
          final matches = inventoryRows(
            readInventory(),
          ).where((row) => row['operation'] == operation);
          expect(matches, hasLength(1), reason: operation);
          final row = matches.single;
          expect(row['status'], 'excluded');
          expect(
            row['exclusionReason'],
            isA<String>().having((s) => s.trim(), 'reason', isNotEmpty),
          );
          expect(
            row['testPath'],
            'packages/server/test/api/controllers/graphql/dashboard_results_graphql_pg_test.dart',
          );
        },
      );
    }
  });

  test(
    'the Dashboard wire reference publishes fields, event types, limits and errors',
    () {
      final file = File('$repoRoot/docs/design/field-dashboard/SERVER_API.md');
      expect(file.existsSync(), isTrue, reason: 'Missing ${file.path}');
      final contract = file.readAsStringSync();
      for (final term in [
        for (final operation in _operations)
          '${operation[0].toLowerCase()}${operation.substring(1)}',
        'displayedRequestIds',
        'continuation',
        'selection',
        'eventKey',
        'beaconId',
        'operationId',
        'receipt',
        'revision',
        'totalUnread',
        'openNew',
        'unreadRequestIds',
        'events',
        'key',
        'type',
        'title',
        'occurredAt',
        'authorId',
        'authorName',
        'authorImage',
        'id',
        'author_id',
        'hash',
        'width',
        'height',
        'newRequest',
        'closure',
        'enoughHelp',
        '150',
        '1001',
        '1002',
        '1102',
      ]) {
        expect(
          contract,
          contains(RegExp('\\b$term\\b')),
          reason: 'Document $term',
        );
      }
      expect(
        contract,
        contains(RegExp(r'\b1,?024\b')),
        reason: 'String length limit',
      );
      expect(
        contract,
        contains(
          RegExp(r'\b30[\s-]+(?:minutes?|mins?)\b', caseSensitive: false),
        ),
        reason: 'Selection lifetime',
      );
    },
  );

  test(
    'the MCP inventory excludes each Dashboard UI operation and cites its wire test',
    () {
      final rows = inventoryRows(readInventory());
      for (final operation in _operations) {
        final matches = rows.where((row) => row['operation'] == operation);
        expect(
          matches,
          hasLength(1),
          reason: 'Inventory $operation exactly once',
        );
        final row = matches.single;
        expect(row['status'], 'excluded', reason: operation);
        expect(row['testPath'], _evidence, reason: operation);
        expect(
          row['exclusionReason'],
          isA<String>().having(
            (reason) => reason.trim(),
            'Dashboard UI reason',
            allOf(
              contains(RegExp(r'\bdashboard\b', caseSensitive: false)),
              contains(
                RegExp(
                  r'\b(?:ui|interface|screen|client|display|presentation|read state|unread state)\b',
                  caseSensitive: false,
                ),
              ),
            ),
          ),
          reason: operation,
        );
      }
      final counts = RegExp(
        r'^\|\s*(full|partial|missing|excluded)\s*\|\s*(\d+)\s*\|',
        multiLine: true,
      ).allMatches(coverageArtifact('md'));
      expect(counts, hasLength(statuses.length));
      expect({
        for (final match in counts) match[1]!: int.parse(match[2]!),
      }, statusCounts(rows));
    },
  );
}
