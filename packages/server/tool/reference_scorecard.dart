import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:tentura_server/domain/policy/search_rank_policy.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';

typedef _Json = Map<String, Object?>;
typedef _Example = ({
  String id,
  String language,
  String text,
  List<double> vector,
});
typedef _Passage = ({_Example example, double mean});

const _policyPath = '../../docs/plans/statement-search/policy.json';

// Dot product minus mean on the committed reference vectors. Neighbours are
// at least 0.0016 apart, far beyond the CPU tolerance.
const _expectedOrders = {
  'query-nl': ['passage-nl', 'passage-en', 'passage-ru'],
  'query-en': ['passage-en', 'passage-ru', 'passage-nl'],
  'query-ru': ['passage-ru', 'passage-nl', 'passage-en'],
};

/// Reports the ranking and the measured figures of one encoder run. Called by
/// scripts/statement_search/reference_scorecard.sh with the observed vectors
/// and the raw measurements. Only a wrong or unstable ranking sets exit code 1.
void main(List<String> args) {
  final [observedPath, measuredPath] = args;
  final observed = _read(observedPath);
  final queries = _rows(observed, 'queries').map(_example).toList();
  final passages = [
    for (final row in _rows(observed, 'passages'))
      (example: _example(row), mean: (row['mean']! as num).toDouble()),
  ];

  print(
    'synthetic examples: ${[
      for (final example in [...queries, ...passages.map((p) => p.example)]) '${example.id} (${example.language})',
    ].join(', ')}',
  );
  _reportRanking(queries, passages);
  _reportFigures(_read(measuredPath), _read(_policyPath));
}

_Json _read(String path) => jsonDecode(File(path).readAsStringSync()) as _Json;

Iterable<_Json> _rows(_Json document, String key) =>
    (document[key]! as List<Object?>).cast<_Json>();

List<double> _numbers(_Json row, String key) => [
  for (final value in row[key]! as List<Object?>) (value! as num).toDouble(),
];

_Example _example(_Json row) => (
  id: row['id']! as String,
  language: row['language']! as String,
  text: row['text']! as String,
  vector: _numbers(row, 'vector'),
);

void _reportRanking(List<_Example> queries, List<_Passage> passages) {
  const same = ListEquality<String>();
  for (final query in queries) {
    final order = _rank(query, passages);
    print('ranking ${query.id}: ${order.join(', ')}');
    if (!same.equals(order, _expectedOrders[query.id])) {
      _fail('${query.id}: unexpected ranking');
    }
    if (!same.equals(order, _rank(query, passages)) ||
        !same.equals(order, _rank(query, passages.reversed))) {
      _fail('${query.id}: ranking is not deterministic');
    }
  }
}

void _fail(String message) {
  stderr.writeln('failed: $message');
  exitCode = 1;
}

/// Passage IDs in the order production ranks them, as statements about
/// different people that no keyword matches.
List<String> _rank(_Example query, Iterable<_Passage> passages) => [
  for (final hit in rankSearchResults(
    query: query.text,
    queryVector: query.vector,
    people: (
      direct: const [],
      keyword: const [],
      semantic: [
        for (final (:example, :mean) in passages)
          (
            statement: VisibleStatementRevision(
              StatementRevisionView(
                statementId: example.id,
                revisionId: example.id,
                authorId: 'author',
                subjectId: 'subject of ${example.id}',
                revisionNumber: 1,
                text: example.text,
                requestId: null,
                withdrawnAt: null,
                review: null,
              ),
              null,
            ),
            vector: example.vector,
            mean: mean,
          ),
      ],
    ),
    requests: (direct: const [], keyword: const [], semantic: const []),
    posts: (direct: const [], keyword: const [], semantic: const []),
    limit: passages.length,
  ).people)
    hit.quote!.statement.statementId,
];

void _reportFigures(_Json measured, _Json policy) {
  int reference(String key) => (policy[key]! as _Json)['value']! as int;
  String verdict(num value, num limit) =>
      value > limit ? 'miss' : 'within reference';

  final megabytes = reference('encoderRss');
  for (final state in ['cold', 'warm']) {
    final bytes = measured['${state}Bytes']! as int;
    print(
      '$state memory: $bytes bytes, encoderRss reference $megabytes MB: '
      '${verdict(bytes, megabytes * 1000000)}',
    );
  }

  final budget = reference('hybridP95');
  final cold = (measured['coldMs']! as num).toDouble();
  final queryTimes = _numbers(measured, 'queryMs')..sort();
  final p95 = queryTimes[(queryTimes.length * 0.95).ceil() - 1];
  for (final (label, value) in [
    ('cold latency', cold),
    ('warm p95 latency', p95),
  ]) {
    print(
      '$label: ${value.toStringAsFixed(3)} ms, hybridP95 reference $budget ms: '
      '${verdict(value, budget)}',
    );
  }

  final backlog = reference('pilotStatements');
  final perPassage = _numbers(measured, 'passageMs').average;
  print(
    'queue backlog: $backlog passages at ${perPassage.toStringAsFixed(3)} ms '
    'per passage = ${(backlog * perPassage / 1000).toStringAsFixed(1)} s',
  );
  print(
    'queue depth: ${budget ~/ p95} queries fit in $budget ms '
    'at warm p95 ${p95.toStringAsFixed(3)} ms',
  );
}
