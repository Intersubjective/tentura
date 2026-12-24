/// What MCP still does not do: every inventory row that is not fully covered
/// says so, remaining work has a follow-up the final gate waits for, and the
/// client matrix describes the clients as they were last tested.
@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'mcp_coverage_fixture.dart';
import 'mcp_parity_fixture.dart' show rowById;

const _parityPlan = '$plans/mcp-community-parity.md';
const _clientMatrix = '$plans/superconnector-mcp-client-matrix.md';

/// The app shows one other person's Requests. MCP has to as well, now or in
/// follow-up work.
const _personRequests = 'gql.BeaconsFetchByUserId';

/// Rows whose recorded gap is a read or an action on other people's work, not
/// app chrome: watcher lists, what was forwarded to one person, and changing
/// or cancelling a Post forward.
const _cooperationGaps = [
  _personRequests,
  'gql.BeaconInvolvementData',
  'gql.ProfileForwardedToUser',
  'gql.ForwardCancel',
  'gql.ForwardUpdate',
];

String _text(Object? value) => value is String ? value.trim() : '';

/// Delivery order rows by ID, with the IDs each one needs.
Map<String, Set<String>> _deliveryOrder() {
  final section = File(
    _parityPlan,
  ).readAsStringSync().split('## Delivery order').last.split('\n## ').first;
  final rows = {
    for (final match in RegExp(
      r'^\|\s*([A-Z]\d\d)\s*\|([^|]*)\|',
      multiLine: true,
    ).allMatches(section))
      match[1]!: _ids(match[2]!),
  };
  expect(rows.keys, containsAll(['A01', 'Z04']));
  return rows;
}

Set<String> _ids(String text) => {
  for (final match in RegExp(r'\b[A-Z]\d\d\b').allMatches(text)) match[0]!,
};

void main() {
  group('Residual inventory', () {
    test('no action is left without an MCP answer', () {
      expect([
        for (final row in inventoryRows(readInventory()))
          if (row['status'] == 'missing') row['id'],
      ], isEmpty);
    });

    test('every partly covered action says what MCP does not do', () {
      expect(
        [
          for (final row in inventoryRows(readInventory()))
            if (row['status'] == 'partial' &&
                // A follow-up ID alone does not say what is missing.
                [row['gap'], row['reviewedReason']].every(
                  (note) => !_text(note)
                      .replaceAll(RegExp(r'\b[A-Z]\d\d\b'), '')
                      .contains(RegExp('[A-Za-z]')),
                ))
              row['id'],
        ],
        isEmpty,
        reason: 'These partial rows have no gap or reviewedReason',
      );
    });

    test('follow-up work named in a gap blocks the final parity gate', () {
      final delivery = _deliveryOrder();
      for (final row in inventoryRows(readInventory())) {
        if (row['status'] != 'partial') continue;
        for (final id in _ids(_text(row['gap']))) {
          expect(
            delivery.keys,
            contains(id),
            reason: '${row['id']}: $id is no Delivery order row',
          );
          expect(
            delivery['Z04'],
            contains(id),
            reason: '${row['id']}: Z04 does not wait for $id',
          );
        }
      }
    });

    for (final id in _cooperationGaps) {
      test('$id is available through MCP or has follow-up work', () {
        final row = rowById(readInventory(), id);
        if (row['status'] == 'full') {
          expect(names(row, 'tools'), isNotEmpty);
          expect(File('$repoRoot/${row['testPath']}').existsSync(), isTrue);
          return;
        }
        expect(row['status'], 'partial', reason: 'The app offers this');
        expect(
          _ids(_text(row['gap'])),
          isNotEmpty,
          reason: 'The gap names no follow-up ID: ${row['gap']}',
        );
      });
    }

    test('the report leaves no work with a milestone already delivered', () {
      final report = coverageArtifact('md');
      expect(report, contains('\n## Missing work\n'));
      final section = report
          .split('\n## Missing work\n')
          .last
          .split('\n## ')
          .first;
      expect(
        RegExp(
          r'[^.\n]*\bstays?\s+with\s+`?(?:M01|M02|R04|R05)\b',
          caseSensitive: false,
        ).allMatches(section).map((match) => match[0]!.trim()),
        isEmpty,
      );
    });
  });

  group('Client compatibility matrix', () {
    late String matrix;
    late List<List<String>> rows;
    setUp(() {
      matrix = File(_clientMatrix).readAsStringSync();
      rows = [
        for (final line in matrix.split('\n'))
          if (line.startsWith('|'))
            line
                .split('|')
                .skip(1)
                .map((cell) => cell.trim())
                .toList(growable: false),
      ];
    });

    for (final (revision, confirmation, peers) in [
      (
        '2025-11-25',
        RegExp('confirmation[ _]id|confirm_id', caseSensitive: false),
        ['mcp_dart'],
      ),
      (
        '2026-07-28',
        RegExp(r'\bforms?\b', caseSensitive: false),
        ['mcp_dart', 'dart_mcp'],
      ),
    ]) {
      test('$revision records confirmation, guide fallback and peer results '
          'with their tests', () {
        final text = rows
            .where(
              (cells) => cells.any(
                (cell) => cell
                    .replaceAll(RegExp('[`*]'), '')
                    .startsWith(
                      revision,
                    ),
              ),
            )
            .map((cells) => cells.join(' | '))
            .join('\n');
        expect(text, isNotEmpty, reason: 'No matrix row for $revision');
        expect(text, matches(confirmation), reason: 'Confirmation path');
        expect(text, contains('tentura_guide'), reason: 'Tool-only guide');
        final cited = {
          for (final match in RegExp(
            r'([\w/.-]*\b\w+_test\.dart)\b',
          ).allMatches(text))
            match[1]!.split('/').last,
        };
        final files = {
          for (final file in Directory(
            'test/agent',
          ).listSync(recursive: true).whereType<File>())
            file.uri.pathSegments.last: file,
        };
        expect(files.keys, containsAll(cited), reason: 'Cited tests exist');
        for (final peer in peers) {
          expect(text, matches('(?<!dart_)\\b$peer\\b'));
          expect(cited, contains('${peer}_peer_pg_test.dart'));
        }
        final sources = [
          for (final name in cited) files[name]!,
        ].map((file) => file.readAsStringSync());
        expect(
          sources,
          anyElement(
            matches('confirmation_required|expectConfirmation|input_required'),
          ),
          reason: 'No cited test proves the confirmation path',
        );
        expect(
          sources,
          anyElement(contains('tentura_guide')),
          reason: 'No cited test proves the guide fallback',
        );
      });
    }

    test('an old tool count is not given as the current surface', () {
      final past = RegExp(
        r'\d{4}-\d\d-\d\d|\b(?:then|was|were|had|earlier|previous(?:ly)?|'
        r'historical(?:ly)?|at that time|no longer|since)\b',
        caseSensitive: false,
      );
      expect(
        matrix
            .split('\n')
            .where(
              (line) =>
                  RegExp(
                    r'\b(?:10|ten)\b[\w\s-]{0,20}\btools\b',
                    caseSensitive: false,
                  ).hasMatch(line) &&
                  !past.hasMatch(line),
            ),
        isEmpty,
      );
    });

    for (final client in ['Claude Desktop', 'Claude mobile']) {
      test('$client stays marked as not tested', () {
        final row = rows.singleWhere((cells) => cells.first == client);
        expect(row[1], 'not tested');
      });
    }
  });
}
