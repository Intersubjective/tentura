@Tags(['pg', 'toolchain', 'repo-files'])
@Timeout(Duration(minutes: 20))
library;

import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import '../support/disposable_pg_target.dart';
import 'relevance_fixture.dart';
import 'statement_contract_fixture.dart';

// The options, files and console lines of the script are described in
// relevance_fixture.dart.

const _classes = {
  'dutch',
  'english',
  'russian',
  'mixed-language',
  'nl-en',
  'nl-ru',
  'en-nl',
  'en-ru',
  'ru-nl',
  'ru-en',
  'dutch-compound',
  'rare-identifier',
  'no-evidence',
  'spam',
  'duplicate',
  'long-request',
  'multi-skill-request',
};

final Json _fixtures =
    jsonDecode(artifact(relevanceFixtures).readAsStringSync()) as Json;
final Json _reference =
    jsonDecode(artifact(relevanceReference).readAsStringSync()) as Json;

// One real run serves every reader of the successful report. It starts with the
// first test that reads it, so loading this file or skipping its groups never
// touches the script or the encoder.
RelevanceRun? _syntheticRun;
RelevanceRun get _synthetic => _syntheticRun ??= runRelevance();

RelevanceRun _passed(RelevanceRun run) {
  expect(run.exit, 0, reason: run.console);
  return run;
}

/// As in the scorecard suite: a path named in the environment is a promise that
/// the bundle is there, so only an unnamed absent one skips.
final Object _skipWithoutBundle =
    Platform.environment['TENTURA_ENCODER_DIR'] == null &&
        !Directory(encoderBundle).existsSync()
    ? 'No encoder model bundle at $encoderBundle'
    : false;

Json _query(String id) =>
    rows(_fixtures, 'queries').singleWhere((query) => query['id'] == id);

Json _result(String query) => resultsOf(_passed(_synthetic).report)[query]!;

/// The three lists of every query, without the measurements.
Map<String, Object?> _lists(Json report) => {
  for (final MapEntry(:key, :value) in resultsOf(report).entries)
    key: {for (final method in methods) method: value[method]},
};

/// Every line of [run] that starts with [label].
String _line(RelevanceRun run, String label) {
  final found = const LineSplitter()
      .convert(run.console)
      .where((line) => line.startsWith('$label:'))
      .toList();
  expect(found, isNotEmpty, reason: 'No "$label:" line in:\n${run.console}');
  return found.join('\n');
}

void _expectFailure(RelevanceRun run, String name) {
  expect(run.exit, 1, reason: run.console);
  expect(_line(run, 'failed'), contains(name));
}

/// Counts for [results], from their lists and the usefulness in [useful].
Json _counts(Iterable<Json> results, Map<String, Set<String>> useful) => {
  for (final method in methods)
    method: {
      'usefulFirst': results
          .where(
            (row) => hitIds(
              row,
              method,
            ).take(1).any(useful[row['query']]!.contains),
          )
          .length,
      'usefulTopThree': results
          .where(
            (row) => hitIds(row, method).any(useful[row['query']]!.contains),
          )
          .length,
    },
};

// ---------------------------------------------------------------------------
// A judged set. It is invented test data, never pilot evidence.

const _corpusTexts = {
  'a': 'Zephyr is the name of the cat next door.',
  'b': 'Zephyr club mechanic, mends two-wheelers on Sundays.',
  'c': 'Runs the Zephyr workshop: spokes, chains and gears.',
  'd': 'Keeps Zephyr mountain bikes running all winter.',
  'e': 'Mends punctures and worn brake pads around town.',
  'f': 'Cooks lentil soup, thirty people at once.',
  'g': 'Plays the cello in a quartet.',
  'h': 'Repairs punctured bike tires and aligns crooked bicycle wheels.',
  'i': 'Catering for plant-based supper parties and charity lunches.',
  'j': 'Violinist in the local symphony orchestra.',
};

// Four people share the word Zephyr, one more than a list shows. Equal keyword
// matches are in ID order, so search by meaning decides whom fusion drops.
const _corpusQuestions = [
  'Zephyr flat tyre',
  'Zephyr vegetarian dinner',
  'Zephyr string music',
  'Zephyr hot meal',
  'Zephyr classical concert',
  'Zephyr leaking tube',
  'Zephyr bicycle maintenance',
  'Zephyr kitchen volunteer',
  'Zephyr musician wanted',
  'Zephyr wheel truing',
  _unanswerable1,
  _unanswerable2,
];
const _unanswerable1 = 'Zephyr tax return';
const _unanswerable2 = 'Zephyr parachute';

late Connection _db;

final Future<Json> _corpus = () async {
  final set = <String, Object?>{
    'version': 1,
    'source': 'test',
    'consent': {
      'record': 'Invented test data, nobody was asked',
      'expiresOn': _day(30),
    },
    'calibration': ['Who has a spare ladder?'],
    'people': [
      for (final id in [..._corpusTexts.keys, 'z'])
        {'id': 'acct-secret-$id', 'name': 'Wilhelmina Quist-$id'},
    ],
    'statements': [
      for (final MapEntry(key: id, value: text) in _corpusTexts.entries)
        {
          'id': 'stmt-secret-$id',
          'revisionId': 'rev-secret-$id',
          'authorId': 'acct-secret-z',
          'subjectId': 'acct-secret-$id',
          'language': 'EN',
          'text': text,
        },
    ],
    'requests': [
      {
        'id': 'request-secret-1',
        'authorId': 'acct-secret-z',
        'language': 'EN',
        'title': 'Borrow a marquee',
        'description': 'Sixty guests and a poor forecast.',
      },
    ],
    'posts': [
      {
        'id': 'post-secret-1',
        'authorId': 'acct-secret-z',
        'language': 'EN',
        'title': '',
        'text': 'The lantern parade starts beside the old mill.',
      },
    ],
    'queries': [
      for (final (index, text) in _corpusQuestions.indexed)
        <String, Object?>{
          'id': 'question-secret-$index',
          'language': 'EN',
          'group': 'people',
          'classes': ['english'],
          'text': text,
        },
    ],
  };
  for (final query in rows(set, 'queries')) {
    query['evidence'] = await recordEvidence(
      _db,
      queryText(query),
      passagesOf(set, 'people'),
    );
  }
  return copyOf(set);
}();

String _day(int fromNow) => DateTime.now()
    .toUtc()
    .add(Duration(days: fromNow))
    .toIso8601String()
    .substring(0, 10);

late final Directory _files;
var _fileCount = 0;

/// Writes [document] outside the worktree, for its owner only unless [mode].
String _file(Json document, {String mode = '600', Directory? directory}) {
  final path = '${(directory ?? _files).path}/${_fileCount++}.json';
  File(path).writeAsStringSync(jsonEncode(document));
  final changed = Process.runSync('chmod', [mode, path]);
  expect(changed.exitCode, 0, reason: '${changed.stderr}');
  return path;
}

Future<RelevanceRun> _evaluate({
  Json? judgments,
  Json? result,
  Map<String, String> replacements = const {},
}) async => runRelevance(
  arguments: [
    '--corpus',
    _file(await _corpus),
    if (judgments != null) ...['--judgments', _file(judgments)],
    if (result != null) ...['--result', _file(result)],
  ],
  replacements: replacements,
);

final Future<RelevanceRun> _unjudged = _evaluate();

typedef _Question = ({
  String id,
  Map<String, String> candidates,
  Json result,
});

/// The questions of the unjudged run by text, their candidates by statement.
Future<Map<String, _Question>> _questions() async {
  final run = _passed(await _unjudged);
  final results = resultsOf(run.report);
  return {
    for (final query in rows(run.document('sheet.json'), 'queries'))
      query['text']! as String: (
        id: query['id']! as String,
        candidates: {
          for (final candidate in rows(query, 'candidates'))
            (candidate['texts']! as List<Object?>).single! as String:
                candidate['id']! as String,
        },
        result: results[query['id']]!,
      ),
  };
}

/// A candidate that only search by meaning has in its first three.
String? _belowTheFusedList(_Question question) =>
    hitIds(question.result, 'semantic').firstWhereOrNull(
      (id) =>
          !hitIds(question.result, 'fused').contains(id) &&
          !hitIds(question.result, 'keyword').contains(id),
    );

/// A candidate that fusion dropped from the first three of the keyword list.
String? _displaced(_Question question) =>
    hitIds(question.result, 'keyword').firstWhereOrNull(
      (id) => !hitIds(question.result, 'fused').contains(id),
    );

/// One judgment for every candidate on the sheet; [useful] is by question.
Future<Json> _judge(Map<String, Set<String>> useful) async {
  final questions = await _questions();
  return {
    'judgments': [
      for (final MapEntry(key: text, value: question) in questions.entries)
        for (final id in question.candidates.values)
          {
            'query': question.id,
            'candidate': id,
            'useful': useful[text]?.contains(id) ?? false,
          },
    ],
  };
}

/// Ten answerable questions, [found] of them with a useful fused result.
Future<Json> _judgedWith({required int found}) async {
  final questions = await _questions();
  final answerable = _corpusQuestions
      .where((text) => text != _unanswerable1 && text != _unanswerable2)
      .toList();
  expect(answerable, hasLength(10));
  final missed = answerable
      .where((text) => _belowTheFusedList(questions[text]!) != null)
      .take(10 - found)
      .toList();
  expect(missed, hasLength(10 - found), reason: 'The set needs more misses');
  return _judge({
    for (final text in answerable)
      text: {
        if (missed.contains(text))
          _belowTheFusedList(questions[text]!)!
        else
          hitIds(questions[text]!.result, 'fused').first,
      },
  });
}

final Future<RelevanceRun> _sevenOfTen = _judgedWith(
  found: 7,
).then((judgments) => _evaluate(judgments: judgments));

void _expectVerdict(RelevanceRun run, {required int useful, int percent = 70}) {
  final passed = useful * 100 >= percent * 10;
  expect(run.exit, passed ? 0 : 1, reason: run.console);
  expect(run.report['verdict'], {
    'useful': useful,
    'answerable': 10,
    'unanswerable': 2,
    'thresholdPercent': percent,
    'passed': passed,
  });
}

/// Whether [text] says one of [words] without denying or postponing it.
bool _claims(String text, String words) =>
    RegExp('\\b($words)\\b', caseSensitive: false).hasMatch(text) &&
    !RegExp(
      r'\b(no|not|never|none|cannot|without|until|unless|pending|outstanding|unavailable)\b',
      caseSensitive: false,
    ).hasMatch(text);

void _expectPilotOutstanding(RelevanceRun run) {
  expect(run.report['pilot'], {'status': 'unavailable', 'gate': 'outstanding'});
  final line = _line(run, 'pilot').toLowerCase();
  expect(line, allOf(contains('unavailable'), contains('outstanding')));
  // "not passed" is honest; each part of the line speaks for itself.
  expect(
    line.split(RegExp('[,.;\n]')).where((part) => _claims(part, 'passed')),
    isEmpty,
  );
}

/// Everything in a corpus that may not leave it.
Iterable<String> _secrets(Json corpus) sync* {
  yield* ['Zephyr', 'Wilhelmina', '-secret-'];
  for (final text in _corpusTexts.values) {
    yield text;
  }
  for (final question in rows(corpus, 'queries')) {
    yield question['text']! as String;
  }
  yield* ['marquee', 'Sixty guests', 'lantern parade'];
}

void _expectNoVectors(String output) => expect(
  output,
  isNot(matches(r'(?:-?\d+\.\d+(?:e-?\d+)?\s*,\s*){8}')),
  reason: 'Vector components in the output',
);

String _policyWith(Map<String, int> values) {
  final policy = contract('policy');
  for (final MapEntry(:key, :value) in values.entries) {
    (policy[key]! as Json)['value'] = value;
  }
  return jsonEncode(policy);
}

/// Refused: no list, score or sheet, only the reason.
void _expectRefusal(RelevanceRun run, String reason) {
  expect(run.exit, 1, reason: run.console);
  expect(_line(run, 'refused'), matches('\\b($reason)\\b'));
  expect(run.files, isEmpty);
  expect(
    run.console.toLowerCase(),
    isNot(matches('zephyr|wilhelmina|-secret-')),
  );
}

void main() {
  setUpAll(() async {
    _files = Directory.systemTemp.createTempSync('relevance-test-');
    addTearDown(() => _files.deleteSync(recursive: true));
    final session = await setUpDisposablePgWriter(
      target: DisposablePgTarget.fromNamedEnvironment(
        envVarName: 'TENTURA_RELEVANCE_TEST_DB',
        defaultNamePrefix: 'tentura_test_relevance',
      ),
    );
    addTearDown(() => tearDownDisposablePgWriter(session: session));
    _db = session.writer;
  });

  group('The offline comparison of keyword, semantic and fused search', () {
    test('uses the evidence that the PostgreSQL matcher returns', () async {
      final report = _passed(_synthetic).report;
      for (final query in rows(_fixtures, 'queries')) {
        final id = query['id']! as String;
        expect(resultsOf(report)[id]!['text'], queryText(query), reason: id);
        expect(
          query['evidence'],
          await recordEvidence(
            _db,
            queryText(query),
            passagesOf(_fixtures, query['group']! as String),
          ),
          reason: id,
        );
      }
    });

    test('reports the first three of each list as production ranks them', () {
      final report = _passed(_synthetic).report;
      final results = resultsOf(report);
      expect(
        results.keys,
        unorderedEquals([
          for (final query in rows(_fixtures, 'queries')) query['id'],
        ]),
      );
      expect(report['baseline'], 'keyword');
      expect((report['settings']! as Json)['k'], 10);
      for (final query in rows(_fixtures, 'queries')) {
        final id = query['id']! as String;
        for (final method in methods) {
          final order = productionOrder(
            query,
            passagesOf(_fixtures, query['group']! as String),
            vectors: _reference,
            keyword: method != 'semantic',
            semantic: method != 'keyword',
          ).take(3);
          expect(
            [
              for (final hit in hits(results[id]!, method))
                (id: hit['id'], quote: hit['quote']),
            ],
            order,
            reason: '$id, $method',
          );
          expect(
            (query['expected']! as Json)[method],
            order.map((hit) => hit.id),
            reason: '$id, $method: recorded order',
          );
        }
      }
    });

    test('ranks with the recorded evidence of the evaluated set', () {
      final changed = copyOf(_fixtures);
      final query = rows(
        changed,
        'queries',
      ).singleWhere((query) => query['id'] == 'query-dutch');
      query['evidence'] = {
        'matches': <Object?>[],
        'forms': <String, Object?>{},
      };
      (query['expected']! as Json)['keyword'] = <Object?>[];
      final run = runRelevance(
        replacements: {relevanceFixtures: jsonEncode(changed)},
      );
      expect(hits(resultsOf(run.report)['query-dutch']!, 'keyword'), isEmpty);
    });

    test('follows a change of the production ranking', () {
      const policy =
          'packages/server/lib/domain/policy/search_rank_policy.dart';
      final source = artifact(policy).readAsStringSync();
      final blocked = source.replaceFirst(
        '_statementCosineFloor = 0.66',
        '_statementCosineFloor = 1.01',
      );
      expect(blocked, isNot(source), reason: 'Update the semantic cutoff');
      final run = runRelevance(replacements: {policy: blocked});
      // The recorded order no longer holds.
      _expectFailure(run, 'query-dutch');
      expect(
        hitIds(resultsOf(run.report)['query-dutch']!, 'semantic'),
        isEmpty,
      );
    });
  }, skip: _skipWithoutBundle);

  group('The evaluation is deterministic', () {
    test('a second identical run gives the same lists and exports', () {
      final first = _passed(_synthetic);
      final second = _passed(runRelevance());
      expect(_lists(first.report), isNotEmpty);
      expect(_lists(second.report), _lists(first.report));
      expect(rows(first.document('scores.json'), 'rows'), isNotEmpty);
      expect(second.files['scores.json'], first.files['scores.json']);
    });

    for (final (name, locale) in [
      ('an English', 'en_US.UTF-8'),
      ('a Russian', 'ru_RU.UTF-8'),
    ]) {
      test('a repeated run under $name locale gives the same exports', () {
        final repeated = _passed(
          runRelevance(environment: {'LC_ALL': locale, 'LANG': locale}),
        );
        expect(_lists(repeated.report), _lists(_passed(_synthetic).report));
        expect(repeated.files['scores.json'], _synthetic.files['scores.json']);
        expect(rows(repeated.document('scores.json'), 'rows'), isNotEmpty);
      });
    }

    test('the order of the passages changes neither lists nor exports', () {
      final reversed = copyOf(_fixtures);
      for (final key in ['statements', 'requests', 'posts']) {
        reversed[key] = rows(reversed, key).reversed.toList();
      }
      final run = _passed(
        runRelevance(replacements: {relevanceFixtures: jsonEncode(reversed)}),
      );
      expect(_lists(run.report), _lists(_passed(_synthetic).report));
      expect(run.document('scores.json'), _synthetic.document('scores.json'));
    });

    test('an order that differs from the recorded one fails by query', () {
      for (final method in methods) {
        final changed = copyOf(_fixtures);
        final expected =
            rows(changed, 'queries').singleWhere(
                  (query) => query['id'] == 'query-spam',
                )['expected']!
                as Json;
        expected[method] = (expected[method]! as List<Object?>).reversed
            .toList();
        _expectFailure(
          runRelevance(replacements: {relevanceFixtures: jsonEncode(changed)}),
          'query-spam',
        );
      }
    });
  }, skip: _skipWithoutBundle);

  group('The encoder agrees with the recorded CPU reference', () {
    test('for the vectors and means of every language', () {
      final tolerance = contract('model/reference')['cpuTolerance']! as num;
      expect(tolerance, 1e-6);
      final report = _passed(_synthetic).report;
      final observed = _synthetic.document('observed.json');
      for (final language in ['NL', 'EN', 'RU']) {
        var drift = 0.0;
        final counts = <String, int>{};
        for (final kind in ['queries', 'passages']) {
          final actual = {
            for (final row in rows(observed, kind)) row['id']: row,
          };
          final expected = rows(
            _reference,
            kind,
          ).where((row) => row['language'] == language).toList();
          counts[kind] = expected.length;
          expect(expected, isNotEmpty, reason: '$language $kind');
          for (final row in expected) {
            final other = actual[row['id']]!;
            final vector = vectorOf(other);
            expect(vector, hasLength(768));
            for (final (i, value) in vectorOf(row).indexed) {
              drift = [drift, (value - vector[i]).abs()].max;
            }
            if (kind == 'passages') {
              final means = [row, other].map((row) => row['mean']! as num);
              drift = [drift, (means.first - means.last).abs().toDouble()].max;
            }
          }
        }
        expect(drift, lessThanOrEqualTo(tolerance), reason: language);
        final parity = (report['parity']! as Json)[language]! as Json;
        expect(parity['queries'], counts['queries']);
        expect(parity['passages'], counts['passages']);
        expect(parity['means'], counts['passages']);
        expect(parity['maxAbsDiff'], closeTo(drift, 1e-9), reason: language);
      }
    });

    test('and a wrong reference vector or mean fails by example', () {
      final vector = copyOf(_reference);
      final query = rows(
        vector,
        'queries',
      ).singleWhere((row) => row['id'] == 'query-russian');
      final values = query['vector']! as List<Object?>;
      values[0] = -(values[0]! as num);
      final mean = copyOf(_reference);
      final passage = rows(
        mean,
        'passages',
      ).singleWhere((row) => row['id'] == 'statement-tax');
      passage['mean'] = (passage['mean']! as num) + 0.00001;
      for (final (changed, id) in [
        (vector, 'query-russian'),
        (mean, 'statement-tax'),
      ]) {
        _expectFailure(
          runRelevance(replacements: {relevanceReference: jsonEncode(changed)}),
          id,
        );
      }
    });
  }, skip: _skipWithoutBundle);

  group('The synthetic report', () {
    test('counts useful results for every class of question and method', () {
      final report = _passed(_synthetic).report;
      final useful = {
        for (final query in rows(_fixtures, 'queries'))
          query['id']! as String: {
            ...(query['useful']! as List<Object?>).cast<String>(),
          },
      };
      final all = report['groups']! as Json;
      expect(all.keys, unorderedEquals(groups));
      for (final name in groups) {
        final group = all[name]! as Json;
        final results = rows(group, 'results');
        expect(results, isNotEmpty, reason: name);
        expect(group['queries'], results.length, reason: name);
        expect(group['totals'], _counts(results, useful), reason: name);
        for (final row in results) {
          for (final method in methods) {
            for (final hit in hits(row, method)) {
              expect(
                hit['useful'],
                useful[row['query']]!.contains(hit['id']),
                reason: '${row['query']}, $method, ${hit['id']}',
              );
            }
          }
        }
        final classes = group['classes']! as Json;
        final expected = {
          for (final row in results)
            ...(_query(row['query']! as String)['classes']! as List<Object?>)
                .cast<String>(),
        };
        expect(classes.keys, unorderedEquals(expected), reason: name);
        for (final label in expected) {
          final own = results
              .where(
                (row) =>
                    (_query(row['query']! as String)['classes']!
                            as List<Object?>)
                        .contains(label),
              )
              .toList();
          expect(classes[label], {
            'queries': own.length,
            ..._counts(own, useful),
          }, reason: '$name, $label');
        }
      }
      final people = (all['people']! as Json)['classes']! as Json;
      for (final label in _classes) {
        expect(people, contains(label));
        expect((people[label]! as Json)['queries'], greaterThan(0));
      }
    });

    test('separates questions without evidence from badly ranked ones', () {
      var gaps = 0;
      var errors = 0;
      var displaced = 0;
      final report = _passed(_synthetic).report;
      for (final query in rows(_fixtures, 'queries')) {
        final result = resultsOf(report)[query['id']]!;
        final useful = (query['useful']! as List<Object?>).cast<String>();
        final fused = hitIds(result, 'fused');
        if (useful.isEmpty) {
          gaps++;
        } else if (!useful.any(fused.contains)) {
          errors++;
        }
        displaced += hitIds(
          result,
          'keyword',
        ).where((id) => useful.contains(id) && !fused.contains(id)).length;
      }
      expect(gaps, 1, reason: 'The question without evidence');
      expect(report['errors'], {
        'coverageGaps': gaps,
        'rankingErrors': errors,
        'displacedMatches': displaced,
      });
    });

    test('claims no product quality, release approval or pilot evidence', () {
      _passed(_synthetic);
      expect(_synthetic.report['source'], 'synthetic');
      expect(_synthetic.report['verdict'], isNull);
      expect(_synthetic.console.toLowerCase(), contains('synthetic'));
      _expectPilotOutstanding(_synthetic);
      expect(
        const LineSplitter()
            .convert(_synthetic.console)
            .where(
              (line) => _claims(
                line,
                'quality|approved|approval|sign-?off|signed off|release',
              ),
            ),
        isEmpty,
      );
    });
  }, skip: _skipWithoutBundle);

  group('Across languages', () {
    test('a mixed question finds PostgreSQL by keyword', () {
      for (final id in ['query-mixed-dutch', 'query-mixed-russian']) {
        expect(hitIds(_result(id), 'keyword'), contains('person-database'));
      }
      expect(_result('query-mixed-dutch')['text'], 'hulp met PostgreSQL');
      expect(_result('query-mixed-russian')['text'], 'настройка PostgreSQL');
    });

    test('a Dutch compound is an expected keyword miss found by meaning', () {
      final result = _result('query-compound');
      expect(result['text'], 'fietsreparatie');
      expect(hitIds(result, 'keyword'), isNot(contains('person-bicycle')));
      final hit = hits(
        result,
        'semantic',
      ).singleWhere((hit) => hit['id'] == 'person-bicycle');
      expect(hit['quote'], contains('fiets repareren'));
      expect(rows(_synthetic.report, 'expectedKeywordMisses'), [
        {'query': 'query-compound', 'id': 'person-bicycle'},
      ]);
    });

    test('meaning finds a statement and quotes it in its own language', () {
      for (final (id, person, statement) in [
        ('query-nl-en', 'person-piano', 'statement-piano'),
        ('query-nl-ru', 'person-orchid', 'statement-orchid'),
        ('query-en-nl', 'person-bicycle', 'statement-bicycle'),
        ('query-en-ru', 'person-contract', 'statement-contract'),
        ('query-ru-nl', 'person-tax', 'statement-tax'),
        ('query-ru-en', 'person-piano', 'statement-piano'),
      ]) {
        final source = rows(
          _fixtures,
          'statements',
        ).singleWhere((row) => row['id'] == statement);
        expect(
          '${_query(id)['language']}-${source['language']}'.toLowerCase(),
          id.substring('query-'.length),
        );
        final hit = hits(
          _result(id),
          'semantic',
        ).singleWhere((hit) => hit['id'] == person, orElse: () => fail(id));
        expect(hit['quote'], source['text'], reason: id);
      }
    });
  }, skip: _skipWithoutBundle);

  group('Rare terms, spam and duplicates', () {
    test('C++ is neither C nor C#, and its person comes first', () {
      final result = _result('query-cpp');
      expect(result['text'], 'C++');
      expect(hitIds(result, 'keyword'), ['person-cpp']);
      expect(hitIds(result, 'fused').first, 'person-cpp');
    });

    test('.NET does not match a net', () {
      final result = _result('query-dotnet');
      expect(result['text'], '.NET');
      expect(hitIds(result, 'keyword'), ['person-dotnet']);
    });

    test('twenty repetitions of a word match no better than one', () {
      final spam = rows(
        _fixtures,
        'statements',
      ).singleWhere((row) => row['subjectId'] == 'person-origami-2');
      expect('origami'.allMatches(spam['text']! as String), hasLength(20));
      // Equal matches are in ID order, so the spam stays between the others:
      // a bonus would move it up and a penalty down.
      expect(hitIds(_result('query-spam'), 'keyword'), [
        'person-origami-1',
        'person-origami-2',
        'person-origami-3',
      ]);
    });

    test('three identical statements count as one', () {
      final query = _query('query-duplicate');
      final passages = passagesOf(_fixtures, 'people');
      final repeated = passages.where((row) => row.result == 'person-bread');
      expect(repeated, hasLength(3));
      expect(repeated.map(passageText).toSet(), hasLength(1));
      final once = [
        for (final passage in passages)
          if (passage.id != 'statement-bread-2' &&
              passage.id != 'statement-bread-3')
            passage,
      ];
      for (final method in methods) {
        final ids = hitIds(_result('query-duplicate'), method);
        expect(ids.where((id) => id == 'person-bread'), hasLength(1));
        expect(
          ids,
          productionOrder(
            query,
            once,
            vectors: _reference,
            keyword: method != 'semantic',
            semantic: method != 'keyword',
          ).take(3).map((hit) => hit.id),
          reason: method,
        );
      }
    });
  }, skip: _skipWithoutBundle);

  group('Questions derived from a Request', () {
    test('a long description is cut after a whole word as in production', () {
      final request = _query('query-long-request')['request']! as Json;
      final full = '${request['title']} ${request['description']}';
      final text = _result('query-long-request')['text']! as String;
      expect(text, queryText(_query('query-long-request')));
      expect(text.length, lessThan(full.length));
      expect(full, startsWith('$text '));
      final encoded = rows(
        _synthetic.document('observed.json'),
        'queries',
      ).singleWhere((row) => row['id'] == 'query-long-request');
      expect(encoded['text'], text);
    });

    test('two skills are two people, each judged and found by keyword', () {
      final result = _result('query-multi-skill-request');
      expect(result['text'], queryText(_query('query-multi-skill-request')));
      expect(
        {
          for (final hit in hits(result, 'keyword')) hit['id']: hit['useful'],
        },
        {
          'person-database': true,
          'person-piano': true,
          'person-origami-1': false,
        },
      );
    });
  }, skip: _skipWithoutBundle);

  group('Requests and Posts', () {
    test('are ranked by plain similarity, apart from people', () {
      final all = _passed(_synthetic).report['groups']! as Json;
      expect(
        {for (final name in groups) name: (all[name]! as Json)['scoring']},
        {'people': 'centered', 'requests': 'uncentered', 'posts': 'uncentered'},
      );
      final vectors = {
        for (final kind in ['queries', 'passages'])
          for (final row in rows(_reference, kind)) row['id']: row,
      };
      for (final name in ['requests', 'posts']) {
        final queries = rows(
          _fixtures,
          'queries',
        ).where((query) => query['group'] == name);
        expect((all[name]! as Json)['queries'], queries.length);
        var centeringMatters = false;
        for (final query in queries) {
          final id = query['id']! as String;
          final question = vectorOf(vectors[id]!);
          List<String> order({required bool centered}) {
            final scores = {
              for (final row in rows(_fixtures, name))
                row['id']! as String:
                    dot(question, vectorOf(vectors[row['id']]!)) -
                    (centered ? vectors[row['id']]!['mean']! as num : 0),
            };
            return (scores.keys.toList()
                  ..sort((a, b) => scores[b]!.compareTo(scores[a]!)))
                .where((id) => scores[id]! >= 0.72)
                .take(3)
                .toList();
          }

          final plain = order(centered: false);
          expect(hitIds(_result(id), 'semantic'), plain, reason: id);
          centeringMatters |= !const ListEquality<String>().equals(
            plain,
            order(centered: true),
          );
        }
        expect(centeringMatters, isTrue, reason: '$name cannot tell');
      }
    });

    test('a Post without a title is found by its root text', () {
      final post = rows(
        _fixtures,
        'posts',
      ).singleWhere((row) => row['id'] == 'post-swap');
      expect(post['title'], isEmpty);
      expect(hitIds(_result('query-post-swap'), 'keyword'), ['post-swap']);
      expect(hitIds(_result('query-post-swap'), 'semantic').first, 'post-swap');
    });
  }, skip: _skipWithoutBundle);

  group('A judged set', () {
    test(
      'passes with useful results for 7 of 10 answerable questions',
      () async {
        final run = await _sevenOfTen;
        _expectVerdict(run, useful: 7);
        // Keyword-only and semantic-only results stand beside the fused ones.
        final group = (run.report['groups']! as Json)['people']! as Json;
        final useful = {
          for (final row in rows(group, 'results'))
            row['query']! as String: {
              for (final method in methods)
                for (final hit in hits(row, method))
                  if (hit['useful']! as bool) hit['id']! as String,
            },
        };
        expect(run.report['baseline'], 'keyword');
        expect(group['totals'], _counts(rows(group, 'results'), useful));
        expect(
          ((group['totals']! as Json)['fused']! as Json)['usefulTopThree'],
          7,
        );
      },
    );

    test('fails with useful results for 6 of 10, by the policy', () async {
      final judgments = await _judgedWith(found: 6);
      _expectVerdict(await _evaluate(judgments: judgments), useful: 6);
      _expectVerdict(
        await _evaluate(
          judgments: judgments,
          replacements: {
            '$contractDir/policy.json': _policyWith({'usefulTopThree': 60}),
          },
        ),
        useful: 6,
        percent: 60,
      );
    });

    test('is not decided by memory or latency', () async {
      _expectVerdict(
        await _evaluate(
          judgments: await _judgedWith(found: 7),
          replacements: {
            '$contractDir/policy.json': _policyWith({
              'encoderRss': 1,
              'keywordP95': 1,
              'hybridP95': 1,
            }),
          },
        ),
        useful: 7,
      );
    });

    test(
      'tells a coverage gap, a ranking error and a displaced match apart',
      () async {
        final questions = await _questions();
        // Only one question stays without a useful answer in these judgments.
        final answerable = _corpusQuestions.where(
          (text) => text != _unanswerable1,
        );
        final misranked = answerable.firstWhere(
          (text) => _belowTheFusedList(questions[text]!) != null,
        );
        final displacing = answerable.firstWhere(
          (text) => text != misranked && _displaced(questions[text]!) != null,
        );
        final run = await _evaluate(
          judgments: await _judge({
            for (final MapEntry(key: text, value: question)
                in questions.entries)
              if (text != _unanswerable1)
                text: {
                  if (text == misranked)
                    _belowTheFusedList(question)!
                  else
                    hitIds(question.result, 'fused').first,
                  if (text == displacing) _displaced(question)!,
                },
          }),
        );
        expect(run.report['errors'], {
          'coverageGaps': 1,
          'rankingErrors': 1,
          'displacedMatches': 1,
        });
      },
    );

    test('of test data is never reported as pilot evidence', () async {
      final run = _passed(await _sevenOfTen);
      expect(run.report['source'], 'test');
      _expectPilotOutstanding(run);
    });
  }, skip: _skipWithoutBundle);

  group('Judging is blind', () {
    test(
      'the sheet lists every candidate once and hides the ranking',
      () async {
        final run = _passed(await _unjudged);
        expect(run.report['verdict'], isNull, reason: 'Nothing is judged yet');
        final sheet = rows(run.document('sheet.json'), 'queries');
        expect(
          sheet.map((query) => query['text']),
          unorderedEquals(_corpusQuestions),
        );
        final results = resultsOf(run.report);
        final sameOrder = {for (final method in methods) method: 0};
        // The statements are written, and their IDs sorted, in this order.
        final sources = _corpusTexts.values.toList();
        var inSourceOrder = 0;
        for (final query in sheet) {
          expect(query.keys, unorderedEquals(['id', 'text', 'candidates']));
          final candidates = rows(query, 'candidates');
          final ids = [for (final row in candidates) row['id']! as String];
          expect(ids.toSet(), hasLength(ids.length));
          final texts = [
            for (final candidate in candidates) ...[
              ...candidate['texts']! as List<Object?>,
            ],
          ];
          expect(texts.toSet(), hasLength(texts.length));
          if (texts
              .map((text) => sources.indexOf(text! as String))
              .isSorted(
                (a, b) => a.compareTo(b),
              )) {
            inSourceOrder++;
          }
          expect(_corpusTexts.values, containsAll(texts));
          for (final candidate in candidates) {
            expect(candidate.keys, unorderedEquals(['id', 'texts']));
          }
          for (final method in methods) {
            final listed = hitIds(results[query['id']]!, method);
            expect(ids, containsAll(listed), reason: method);
            if (const ListEquality<String>().equals(
              ids.where(listed.contains).toList(),
              listed,
            )) {
              sameOrder[method] = sameOrder[method]! + 1;
            }
          }
        }
        expect(inSourceOrder, lessThan(sheet.length), reason: 'By source ID');
        // An order that ignores the rank agrees with it now and then.
        for (final MapEntry(key: method, value: count) in sameOrder.entries) {
          expect(
            count,
            lessThan(sheet.length ~/ 2),
            reason: 'Sheet in $method order',
          );
        }
        expect(run.files['sheet.json'], isNot(contains('-secret-')));
        expect(run.files['sheet.json'], isNot(contains('Wilhelmina')));
      },
    );

    test('a missing or an unknown ID is refused', () async {
      final complete = await _judgedWith(found: 7);
      Json changed(void Function(List<Json> judgments) change) {
        final judgments = copyOf(complete);
        final list = rows(judgments, 'judgments').toList();
        change(list);
        return {'judgments': list};
      }

      for (final (name, judgments) in [
        ('missing candidate', changed((list) => list.removeLast())),
        (
          'unknown candidate',
          changed(
            (list) =>
                list.add({...list.first, 'candidate': 'not-on-the-sheet'}),
          ),
        ),
        (
          'unknown query',
          changed(
            (list) => list.add({...list.first, 'query': 'not-on-the-sheet'}),
          ),
        ),
      ]) {
        final run = await _evaluate(judgments: judgments);
        expect(run.exit, 1, reason: '$name\n${run.console}');
        // The same judgments pass when complete, so only the ID can fail.
        expect(_line(run, 'failed'), isNotEmpty, reason: name);
        if (run.files.containsKey('report.json')) {
          expect(run.report['verdict'], isNull, reason: name);
        }
      }
      expect((await _sevenOfTen).exit, 0);
    });

    test('exports and console hold no content, identity or vector', () async {
      final corpus = await _corpus;
      for (final run in [await _unjudged, await _sevenOfTen]) {
        _passed(run);
        final scores = rows(run.document('scores.json'), 'rows');
        final sheet = rows(run.document('sheet.json'), 'queries');
        final results = resultsOf(run.report);
        // A useful export: the ranks of every candidate, under the sheet's IDs.
        for (final query in sheet) {
          final own = scores.where((row) => row['query'] == query['id']);
          expect(
            own.map((row) => row['candidate']),
            containsAll(rows(query, 'candidates').map((row) => row['id'])),
          );
          for (final method in methods) {
            final ranked = own.where((row) => row[method] != null).toList()
              ..sort(
                (a, b) => (a[method]! as int).compareTo(b[method]! as int),
              );
            expect(
              ranked.take(3).map((row) => row['candidate']),
              hitIds(results[query['id']]!, method),
              reason: method,
            );
          }
        }
        final outputs = {
          'console': run.console,
          for (final MapEntry(:key, :value) in run.files.entries)
            if (key != 'sheet.json') key: value,
        };
        for (final MapEntry(key: name, value: output) in outputs.entries) {
          for (final secret in _secrets(corpus)) {
            expect(
              output.toLowerCase(),
              isNot(contains(secret.toLowerCase())),
              reason: name,
            );
          }
          _expectNoVectors(output);
        }
        expect(run.files, isNot(contains('observed.json')));
        _expectNoVectors(run.files['sheet.json']!);
      }
    });
  }, skip: _skipWithoutBundle);

  group('Without a mounted model', () {
    for (final state in ['unset', 'missing']) {
      test('the evaluation is unavailable when the model path is $state', () {
        final run = runRelevance(
          model: false,
          bundle: state == 'unset' ? null : '${_files.path}/absent',
        );
        expect(run.exit, 3, reason: run.console);
        expect(run.console.toLowerCase(), contains('unavailable'));
        expect(run.files, isEmpty);
        expect(run.console, isNot(matches(r'\b(query|person)-[a-z]')));
      });
    }
  });

  group('A corpus that may not be used', () {
    test('because it lies inside the worktree is refused', () async {
      final inside = Directory(
        '${repo.path}/packages/server/.dart_tool',
      ).createTempSync('relevance-test-');
      addTearDown(() => inside.deleteSync(recursive: true));
      final path = _file(await _corpus, directory: inside);
      final link = Link('${_files.path}/link.json')..createSync(path);
      for (final corpus in [path, link.path]) {
        _expectRefusal(
          runRelevance(arguments: ['--corpus', corpus]),
          'worktree',
        );
      }
    });

    test('because other users can read it is refused', () async {
      _expectRefusal(
        runRelevance(
          arguments: [
            '--corpus',
            _file(await _corpus, mode: '644'),
          ],
        ),
        'permissions',
      );
    });

    test('because it lacks valid consent is refused', () async {
      for (final (reason, change) in [
        ('consent', (Json corpus) => corpus.remove('consent')),
        (
          'consent',
          (Json corpus) => (corpus['consent']! as Json).remove('record'),
        ),
        (
          'consent|expiry',
          (Json corpus) => (corpus['consent']! as Json).remove('expiresOn'),
        ),
        (
          'expired',
          (Json corpus) => (corpus['consent']! as Json)['expiresOn'] = _day(-2),
        ),
      ]) {
        final corpus = copyOf(await _corpus);
        change(corpus);
        _expectRefusal(
          runRelevance(arguments: ['--corpus', _file(corpus)]),
          reason,
        );
      }
    });

    test(
      'because a question shaped the settings or background is refused',
      () async {
        final calibrated = copyOf(await _corpus);
        (calibrated['calibration']! as List<Object?>).add(_corpusQuestions[3]);
        // Compared as model_manifest.py compares: without case and spacing.
        final background = copyOf(await _corpus);
        final entry = rows(contract('model/background'), 'entries').first;
        rows(background, 'queries').first
          ..['text'] = ' ${(entry['text']! as String).toUpperCase()}'
          ..['evidence'] = {
            'matches': <Object?>[],
            'forms': <String, Object?>{},
          };
        for (final (corpus, reason) in [
          (calibrated, 'calibration'),
          (background, 'background'),
        ]) {
          _expectRefusal(
            runRelevance(arguments: ['--corpus', _file(corpus)]),
            reason,
          );
        }
      },
    );
  }, skip: _skipWithoutBundle);

  group('An earlier result', () {
    test('records its settings and stands while they are current', () async {
      final report = _passed(await _sevenOfTen).report;
      final settings = report['settings']! as Json;
      final manifest = contract('model/manifest');
      expect(settings, {
        'k': 10,
        'encoderVersion': manifest['encoderVersion'],
        'backgroundVersion': manifest['backgroundVersion'],
        'corpusDigest': isA<String>().having((d) => d, 'digest', isNotEmpty),
      });
      expect((await _sevenOfTen).document('scores.json')['settings'], settings);
      // The same content in another order is the same corpus. Group access is
      // allowed: the evaluators may be a group.
      final reordered = copyOf(await _corpus);
      for (final key in ['people', 'statements', 'queries']) {
        reordered[key] = rows(reordered, key).reversed.toList();
      }
      final run = runRelevance(
        arguments: [
          '--corpus',
          _file(reordered, mode: '640'),
          '--result',
          _file(report),
        ],
      );
      _passed(run);
      expect(run.console, isNot(contains('needs rerun')));
    });

    for (final (name, value) in [
      ('k', 11),
      ('encoderVersion', 'another-encoder-v1'),
      ('backgroundVersion', 'another-background-v1'),
    ]) {
      test('made with another $name needs a rerun and is no pass', () async {
        final report = copyOf(_passed(await _sevenOfTen).report);
        (report['settings']! as Json)[name] = value;
        final run = await _evaluate(result: report);
        expect(run.exit, 1, reason: run.console);
        expect(_line(run, 'needs rerun'), matches('\\b$name\\b'));
      });
    }

    test('made on another corpus needs a rerun and is no pass', () async {
      final report = _passed(await _sevenOfTen).report;
      final corpus = copyOf(await _corpus);
      // No question shares a word with the old or the new text, so the recorded
      // evidence stays true.
      rows(corpus, 'statements').last['text'] = 'Plays the viola in a trio.';
      final run = runRelevance(
        arguments: ['--corpus', _file(corpus), '--result', _file(report)],
      );
      expect(run.exit, 1, reason: run.console);
      expect(_line(run, 'needs rerun'), matches(r'\bcorpusDigest\b'));
    });
  }, skip: _skipWithoutBundle);
}
