@Tags(['toolchain', 'repo-files'])
@Timeout(Duration(minutes: 20))
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'package:tentura_server/domain/policy/search_rank_policy.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';

import 'statement_contract_fixture.dart';

// The report format read below (case-insensitive, one fact per line):
//   NL: queries=1 passages=1 means=1 maxAbsDiff=0.0
//   ranking query-nl: passage-nl, passage-en, passage-ru
//   bad vector: query-nl rejected   (or "accepted", which fails the run)
//   cold memory: 1234 bytes, encoderRss reference 600 MB: within reference
//   warm memory: 1234 bytes, encoderRss reference 600 MB: miss
//   cold latency: 12.3 ms, hybridP95 reference 800 ms: within reference
//   warm p95 latency: 12.3 ms, hybridP95 reference 800 ms: miss
//   queue backlog: 2000 passages at 12.345 ms per passage = 24.7 s
//   queue depth: 64 queries fit in 800 ms at warm p95 12.345 ms
//   scorecard: passed
// As in native_encoder.sh, TEST_ENCODER_EVIDENCE_DIR receives a copy of the
// encoder's output as observed.json, in the format of reference.json.
const _script = 'scripts/statement_search/reference_scorecard.sh';
const _reference = '$contractDir/model/reference.json';
const _policy = '$contractDir/policy.json';
const _ranking = 'packages/server/lib/domain/policy/search_rank_policy.dart';
const _mount = 'TENTURA_ENCODER_DIR';
final _bundle = repo.uri
    .resolve(Platform.environment[_mount] ?? 'packages/server/models/encoder')
    .toFilePath();

const _orders = {
  'query-nl': ['passage-nl', 'passage-en', 'passage-ru'],
  'query-en': ['passage-en', 'passage-ru', 'passage-nl'],
  'query-ru': ['passage-ru', 'passage-nl', 'passage-en'],
};
final _passed = RegExp(
  r'^scorecard: passed$',
  multiLine: true,
  caseSensitive: false,
);

ProcessResult _run(
  List<String> command, {
  String? bundle,
  Map<String, String> env = const {},
}) {
  final environment = Map.of(Platform.environment)
    ..remove(_mount)
    ..remove('TEST_ENCODER_THREAD_LIMIT')
    ..remove('TEST_ENCODER_INPUT_DIR')
    ..remove('TEST_ENCODER_EVIDENCE_DIR')
    ..remove('TENTURA_OBSERVED_JSON');
  return Process.runSync(
    'timeout',
    ['--kill-after=10s', '15m', ...command],
    workingDirectory: repo.path,
    includeParentEnvironment: false,
    environment: {
      ...environment,
      'CARGO_NET_OFFLINE': 'true',
      'LC_ALL': 'C',
      _mount: ?bundle,
      ...env,
    },
  );
}

/// Runs the scorecard with no network and with [replacements] (repository
/// path to contents) mounted read-only over the checked-in files.
ProcessResult _scorecard({
  Map<String, String> replacements = const {},
  Directory? evidence,
}) {
  assert(
    _bundleExists,
  'Scorecard tests that mount the encoder bundle are skipped when absent',
  );
  final scratch = Directory.systemTemp.createTempSync('scorecard-test-');
  try {
    final mounts = <String>[];
    for (final (index, entry) in replacements.entries.indexed) {
      final file = File('${scratch.path}/$index')
        ..writeAsStringSync(entry.value);
      mounts.addAll(['--ro-bind', file.path, artifact(entry.key).path]);
    }
    return _run(
      [
        'bwrap',
        '--die-with-parent',
        '--unshare-net',
        '--bind',
        '/',
        '/',
        '--dev',
        '/dev',
        '--proc',
        '/proc',
        '--ro-bind',
        _bundle,
        _bundle,
        ...mounts,
        '--',
        'bash',
        _script,
      ],
      bundle: _bundle,
      env: {'TEST_ENCODER_EVIDENCE_DIR': ?evidence?.path},
    );
  } finally {
    scratch.deleteSync(recursive: true);
  }
}

// Lazy, like every top-level final: only a test that reads the report pays for
// the encoder. One real run serves every reader of a successful report.
final _evidence = Directory.systemTemp.createTempSync('scorecard-evidence-');
final _bundleExists = Directory(_bundle).existsSync();
final Object? _skipWithoutBundle = _bundleExists
    ? null
    : 'Encoder model bundle absent at $_bundle (CI audit has no models/encoder)';
final ProcessResult? _successful = _bundleExists
    ? _scorecard(evidence: _evidence)
    : null;

String _output(ProcessResult result, {int exit = 0}) {
  final report = '${result.stdout}\n${result.stderr}';
  expect(result.exitCode, exit, reason: report);
  expect(report, exit == 0 ? contains(_passed) : isNot(contains(_passed)));
  return report;
}

Iterable<String> _lines(String report, String pattern) => const LineSplitter()
    .convert(report)
    .where(RegExp(pattern, caseSensitive: false).hasMatch);

String _line(String report, String pattern) {
  final found = _lines(report, pattern).toList();
  expect(found, hasLength(1), reason: 'One line for /$pattern/ in:\n$report');
  return found.single;
}

/// The groups of the only line that matches [pattern].
List<String> _fields(String report, String pattern) {
  final match = RegExp(
    pattern,
    caseSensitive: false,
  ).firstMatch(_line(report, pattern))!;
  return [for (var i = 1; i <= match.groupCount; i++) match[i]!];
}

void _parity(String report, num tolerance) {
  for (final language in ['NL', 'EN', 'RU']) {
    final [drift] = _fields(
      report,
      '^$language: queries=1 passages=1 means=1 maxAbsDiff=(\\S+)\$',
    );
    expect(double.parse(drift), inInclusiveRange(0, tolerance));
  }
}

List<String> _reportedOrder(String report, String query) => RegExp(
  r'\bpassage-(?:nl|en|ru)\b',
).allMatches(_line(report, '^ranking $query:')).map((m) => m[0]!).toList();

/// A measured figure stands before its reference and verdict on one line.
num _figure(
  String report,
  String label,
  String unit,
  String reference, {
  required num limit,
}) {
  final [measured, verdict] = _fields(
    report,
    '^$label: ([\\d.]+) '
    '$unit\\b.*\\b$reference\\b.*\\b(within[- ]reference|miss)\\b',
  );
  final value = num.parse(measured);
  expect(value, greaterThan(0), reason: label);
  expect(
    verdict.toLowerCase() == 'miss',
    value > limit,
    reason: '$label: $measured $unit against $reference, reported $verdict',
  );
  return value;
}

Map<String, num> _memory(String report, int megabytes) => {
  for (final state in ['cold', 'warm'])
    state: _figure(
      report,
      '$state memory',
      'bytes',
      '$megabytes MB',
      limit: megabytes * 1000000,
    ),
};

Map<String, num> _latency(String report, int milliseconds) => {
  for (final label in ['cold latency', 'warm p95 latency'])
    label: _figure(
      report,
      label,
      'ms',
      '$milliseconds ms',
      limit: milliseconds,
    ),
};

/// The last printed decimal place, to allow for rounding or truncation.
double _unit(String number) {
  var unit = 1.0;
  final decimals = number.contains('.') ? number.split('.').last.length : 0;
  for (var i = 0; i < decimals; i++) {
    unit /= 10;
  }
  return unit;
}

void _queue(String report, {required int backlog, required int budget}) {
  final [passages, rate, seconds] = _fields(
    report,
    r'^queue backlog: (\d+) passages at ([\d.]+) ms per passage = ([\d.]+) s$',
  );
  expect(int.parse(passages), backlog);
  final perPassage = double.parse(rate);
  expect(perPassage, greaterThan(0));
  expect(
    double.parse(seconds),
    closeTo(
      backlog * perPassage / 1000,
      backlog * _unit(rate) / 1000 + _unit(seconds),
    ),
  );

  final [queries, limit, p95] = _fields(
    report,
    r'^queue depth: (\d+) queries fit in (\d+) ms at warm p95 ([\d.]+) ms$',
  );
  expect(int.parse(limit), budget);
  final perQuery = double.parse(p95);
  expect(perQuery, greaterThan(_unit(p95)));
  expect(
    int.parse(queries),
    inInclusiveRange(
      (budget / (perQuery + _unit(p95))).floor(),
      (budget / (perQuery - _unit(p95))).floor(),
    ),
  );
  final [warm] = _fields(report, r'^warm p95 latency: ([\d.]+) ms');
  expect(perQuery, closeTo(double.parse(warm), _unit(warm) + _unit(p95)));
}

void _withoutContent(String report) {
  final document = contract('model/reference');
  for (final row in [
    ...rows(document, 'queries'),
    ...rows(document, 'passages'),
  ]) {
    expect(report, isNot(contains(row['text']! as String)));
  }
  expect(
    report,
    isNot(matches(r'-?\d\.\d+(?:e-?\d+)?(?:\s*,\s*-?\d\.\d+(?:e-?\d+)?){2}')),
    reason: 'The report must not print vector components',
  );
}

String _policyWith(Map<String, int> values) {
  final policy = contract('policy');
  for (final MapEntry(:key, :value) in values.entries) {
    (policy[key]! as Json)['value'] = value;
  }
  return jsonEncode(policy);
}

List<double> _vector(Json row) => [
  for (final value in row['vector']! as List<Object?>)
    (value! as num).toDouble(),
];

List<String> _rank(Json query, List<Json> passages) => [
  for (final hit in rankSearchResults(
    query: query['text']! as String,
    queryVector: _vector(query),
    people: (
      direct: const [],
      keyword: const [],
      semantic: [
        for (final passage in passages)
          (
            statement: VisibleStatementRevision(
              StatementRevisionView(
                statementId: passage['id']! as String,
                revisionId: '${passage['id']}-revision',
                authorId: 'author',
                subjectId: 'person-${passage['id']}',
                revisionNumber: 1,
                text: passage['text']! as String,
                requestId: null,
                withdrawnAt: null,
                review: null,
              ),
              null,
            ),
            vector: _vector(passage),
            mean: (passage['mean']! as num).toDouble(),
          ),
      ],
    ),
    requests: (direct: const [], keyword: const [], semantic: const []),
    posts: (direct: const [], keyword: const [], semantic: const []),
    limit: 3,
  ).people)
    hit.quote!.statement.statementId,
];

void main() {
  tearDownAll(() => _evidence.deleteSync(recursive: true));

  group('A scorecard run on the pinned encoder without a network', () {
    test('matches the reference vectors and means in every language', () {
      _parity(
        _output(_successful!),
        contract('model/reference')['cpuTolerance']! as num,
      );
      // Check the encoder output itself, not just the script's account of it.
      final comparison = _run([
        'bash',
        'scripts/statement_search/model_manifest.sh',
        '--compare',
        '${_evidence.path}/observed.json',
      ]);
      expect(
        comparison.exitCode,
        0,
        reason: '${comparison.stdout}\n${comparison.stderr}',
      );
    });

    test('reports the expected passage order for each query', () {
      final report = _output(_successful!);
      for (final MapEntry(key: query, value: order) in _orders.entries) {
        expect(_reportedOrder(report, query), order, reason: query);
      }
    });

    test(
      'encodes vectors that rank the same again and with passages reversed',
      () {
        final report = _output(_successful!);
        final observed =
            jsonDecode(
                  File('${_evidence.path}/observed.json').readAsStringSync(),
                )
                as Json;
        final passages = rows(observed, 'passages');
        final queries = rows(observed, 'queries');
        expect(
          queries.map((query) => query['id']),
          unorderedEquals(_orders.keys),
        );
        for (final query in queries) {
          final reported = _reportedOrder(report, query['id']! as String);
          expect(reported, hasLength(3));
          expect(_rank(query, passages), reported);
          expect(_rank(query, passages.reversed.toList()), reported);
        }
      },
    );

    test('rejects its deliberately bad copy of a query vector', () {
      final line = _line(_output(_successful!), '^bad vector:.*query-nl');
      expect(line, matches(RegExp(r'\brejected\b', caseSensitive: false)));
      expect(line, isNot(matches(RegExp(r'\bnot\b', caseSensitive: false))));
    });

    test('shows cold and warm resident memory beside the reference', () {
      final figures = _memory(_output(_successful!), 600);
      // Smaller than any process holding this model: the wrong process or
      // kilobytes printed as bytes.
      expect(figures.values, everyElement(greaterThan(10000000)));
    });

    test(
      'shows cold and warm p95 latency beside the reference',
      () => _latency(_output(_successful!), 800),
      tags: ['timing'],
    );

    test(
      'projects the backlog time and queue depth from its measured rates',
      () => _queue(_output(_successful!), backlog: 2000, budget: 800),
      tags: ['timing'],
    );

    test('identifies synthetic examples without content or quality claims', () {
      final report = _output(_successful!);
      expect(report.toLowerCase(), contains('synthetic'));
      for (final MapEntry(key: query, value: passages) in _orders.entries) {
        expect(report, contains(query));
        expect(report, contains(passages.first));
      }
      _withoutContent(report);
      // A disclaimer is fine, a claim is not.
      expect(
        _lines(
          report,
          r'\b(quality|relevance|relevant)\b',
        ).where((line) => _lines(line, r'\b(no|not|never)\b').isEmpty),
        isEmpty,
      );
    });
  }, skip: _skipWithoutBundle);

  group('Only numeric checks decide the scorecard result', () {
    test('an encoder that disagrees with the reference fails by name', () {
      final document = contract('model/reference');
      final vector =
          rows(document, 'queries').first['vector']! as List<Object?>;
      vector[0] = -(vector[0]! as num);
      final report = _output(
        _scorecard(replacements: {_reference: jsonEncode(document)}),
        exit: 1,
      );
      expect(report, contains('query-nl'));
      _withoutContent(report);
    });

    test('a guard too loose to reject the bad vector fails the run', () {
      // The flipped component moves by about 0.13. This tolerance admits it
      // while the encoder still agrees and ranks correctly.
      final document = contract('model/reference')..['cpuTolerance'] = 0.9;
      final report = _output(
        _scorecard(replacements: {_reference: jsonEncode(document)}),
        exit: 1,
      );
      // The encoder itself agreed, so only the accepted bad copy can fail it.
      _parity(report, contract('model/reference')['cpuTolerance']! as num);
      expect(
        _line(report, '^bad vector:.*query-nl'),
        matches(RegExp(r'\b(accepted|not rejected)\b', caseSensitive: false)),
      );
    });

    test('a changed production ranking changes the reported order', () {
      final source = artifact(_ranking).readAsStringSync();
      final reversed = source.replaceFirst(
        '_rankPath(semantic, (a, b) => b.compareTo(a))',
        '_rankPath(semantic, (a, b) => a.compareTo(b))',
      );
      expect(reversed, isNot(source), reason: 'Update the reversed comparison');
      final result = _scorecard(replacements: {_ranking: reversed});
      final report = '${result.stdout}\n${result.stderr}';
      // An unexpected order is reported; whether it also fails is left open.
      expect(result.exitCode, isIn([0, 1]), reason: report);
      expect(
        _reportedOrder(report, 'query-nl'),
        _orders['query-nl']!.reversed,
      );
    });

    test('memory above the reference is reported as a miss and passes', () {
      final report = _output(
        _scorecard(
          replacements: {
            _policy: _policyWith({'encoderRss': 1}),
          },
        ),
      );
      // The verdict must agree with the figure: both exceed one megabyte.
      expect(_memory(report, 1).values, everyElement(greaterThan(1000000)));
    });

    test(
      'latency above the reference and a long backlog are reported and pass',
      () {
        final report = _output(
          _scorecard(
            replacements: {
              _policy: _policyWith({
                'hybridP95': 1,
                'pilotStatements': 1000000,
              }),
            },
          ),
        );
        expect(_latency(report, 1).values, everyElement(greaterThan(1)));
        _queue(report, backlog: 1000000, budget: 1);
      },
      tags: ['timing'],
    );
  }, skip: _skipWithoutBundle);

  group('Without a mounted model', () {
    for (final state in ['unset', 'missing']) {
      test('the scorecard is unavailable when the path is $state', () {
        final path = state == 'unset' ? null : '${_evidence.path}/absent';
        final report = _output(
          _run(['bash', _script], bundle: path),
          exit: 3,
        );
        expect(report.toLowerCase(), contains('unavailable'));
        expect(report, contains(_mount));
        expect(report, isNot(contains('maxAbsDiff')));
        expect(report, isNot(matches(r'\b(query|passage)-(nl|en|ru)\b')));
      });
    }
  });
}
