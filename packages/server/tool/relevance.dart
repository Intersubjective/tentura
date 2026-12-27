import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart';
import 'package:tentura_server/consts/semantic_index_consts.dart';
import 'package:tentura_server/domain/policy/request_query_policy.dart';
import 'package:tentura_server/domain/policy/search_rank_policy.dart';
import 'package:tentura_server/domain/port/person_visibility_repository_port.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';

typedef _Json = Map<String, Object?>;

const _contract = '../../docs/plans/statement-search';
const _listed = 3;

/// The only class names a set may use, so that no report repeats free text.
const _classNames = {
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

const _languages = {'NL', 'EN', 'RU'};

enum _Method { keyword, semantic, fused }

enum _Group {
  people('statements'),
  requests('requests'),
  posts('posts');

  const _Group(this.source);

  final String source;
}

typedef _Passage = ({
  String id,
  String result,
  String language,
  String text,
  VisibleStatementRevision? statement,
});

typedef _Match = ({
  int matchedTerms,
  int totalTerms,
  bool exactPhrase,
  List<StatementHighlight> highlights,
});

/// The invented answers of a fixture: useful results and recorded lists.
typedef _Labels = ({
  Set<String> useful,
  Map<_Method, List<String>> expected,
  List<String> keywordMisses,
});

typedef _Query = ({
  String id,
  String language,
  _Group group,
  Set<String> classes,
  String text,
  Map<String, _Match> matches,
  Map<String, Set<QueryTermMatch>> forms,
  _Labels? labels,
});

typedef _EvaluationSet = ({
  String source,
  String digest,
  Map<_Group, List<_Passage>> passages,
  List<_Query> queries,
});

typedef _Vectors = Map<String, ({List<double> vector, double mean})>;

/// One query with its complete lists. `useful` is null until it is judged.
typedef _Outcome = ({
  _Query query,
  Map<_Method, List<RankedSearchHit>> lists,
  Set<String>? useful,
});

/// Ends the run with a line for the console. It must not hold any content or
/// ID of a corpus.
class _Stop implements Exception {
  const _Stop(this.line);

  final String line;
}

/// The two steps of scripts/statement_search/relevance.sh around the encoder.
/// An empty path is an option that was not given.
void main(List<String> args) {
  try {
    switch (args) {
      case ['prepare', final corpus, final result, final out, final inputs]:
        _prepare(corpus, result, out, inputs);
      case [
        'evaluate',
        final corpus,
        final judgments,
        final out,
        final observed,
      ]:
        _evaluate(corpus, judgments, out, observed);
      default:
        throw const _Stop('failed: run scripts/statement_search/relevance.sh');
    }
  } on _Stop catch (stop) {
    stderr.writeln(stop.line);
    exitCode = 1;
  }
}

void _prepare(String corpus, String result, String out, String inputs) {
  // The judgment sheet has the texts of the corpus.
  if (corpus.isNotEmpty && out.isNotEmpty && _isInWorktree(out)) {
    throw const _Stop('refused: worktree holds the output directory');
  }
  final set = _load(corpus);
  if (result.isNotEmpty) _checkResult(_read(result, 'result'), set);
  File(inputs).writeAsStringSync(
    jsonEncode({
      'queries': [
        for (final query in set.queries)
          {'id': query.id, 'language': query.language, 'text': query.text},
      ],
      'passages': [
        for (final passage in set.passages.values.flattened)
          {
            'id': passage.id,
            'language': passage.language,
            // As search_index_passage cuts what production encodes.
            'text': String.fromCharCodes(passage.text.runes.take(4096)),
          },
      ],
    }),
  );
}

/// An earlier result stands only with the settings and corpus it was made on.
void _checkResult(_Json result, _EvaluationSet set) {
  final recorded = _field<_Json>(result, 'settings');
  final changed = [
    for (final MapEntry(:key, :value) in _settings(set).entries)
      if (recorded[key] != value) key,
  ];
  if (changed.isNotEmpty) throw _Stop('needs rerun: ${changed.join(', ')}');
  print('earlier result: made with the current settings and corpus');
}

_Json _settings(_EvaluationSet set) => {
  'k': kRankFusionConstant,
  'encoderVersion': kEncoderVersion,
  'backgroundVersion': kBackgroundVersion,
  'corpusDigest': set.digest,
};

// ---------------------------------------------------------------------------
// Reading.

_Json _read(String path, String name) {
  try {
    if (jsonDecode(File(path).readAsStringSync()) case final _Json document) {
      return document;
    }
  } on FileSystemException {
    throw _Stop('failed: cannot read the $name');
  } on FormatException {
    // Its message quotes the document.
  }
  throw _Stop('failed: the $name is not a JSON object');
}

T _field<T>(_Json row, String key) => switch (row[key]) {
  final T value => value,
  _ => throw _Stop('failed: missing or invalid $key'),
};

List<T> _list<T>(_Json row, String key) => [
  for (final item in _field<List<Object?>>(row, key))
    if (item is T) item else throw _Stop('failed: invalid $key'),
];

String _name(_Json row, String key) {
  final value = _field<String>(row, key);
  return value.trim().isEmpty ? throw _Stop('failed: empty $key') : value;
}

String _language(_Json row) {
  final value = _name(row, 'language');
  return _languages.contains(value)
      ? value
      : throw const _Stop('failed: invalid language');
}

void _unique(Iterable<String> ids, String kind) {
  if (ids.toSet().length != ids.length) {
    throw _Stop('failed: duplicate ID in $kind');
  }
}

_EvaluationSet _load(String corpus) {
  final isCorpus = corpus.isNotEmpty;
  if (isCorpus) _checkFile(corpus);
  final document = isCorpus
      ? _read(corpus, 'corpus')
      : _read('$_contract/relevance/fixtures.json', 'fixtures');
  if (isCorpus) _checkConsent(document);

  final source = _field<String>(document, 'source');
  if (!(isCorpus ? const {'test', 'pilot'} : const {'synthetic'}).contains(
    source,
  )) {
    throw const _Stop('failed: invalid source');
  }
  final passages = {
    for (final group in _Group.values)
      group: [
        for (final row in _list<_Json>(document, group.source))
          _passage(row, group),
      ],
  };
  _unique(passages.values.flattened.map((row) => row.id), 'the passages');
  final queries = [
    for (final row in _list<_Json>(document, 'queries'))
      _query(row, passages, labelled: !isCorpus),
  ]..sort((a, b) => a.id.compareTo(b.id));
  if (queries.isEmpty) throw const _Stop('failed: no queries');
  _unique(queries.map((query) => query.id), 'queries');

  final questions = {for (final query in queries) _folded(query.text)};
  bool overlaps(Iterable<String> texts) =>
      texts.map(_folded).any(questions.contains);
  if (isCorpus && overlaps(_list<String>(document, 'calibration'))) {
    throw const _Stop('refused: calibration set shares a question');
  }
  final background = _read('$_contract/model/background.json', 'background');
  if (overlaps(
    _list<_Json>(background, 'entries').map((row) => _name(row, 'text')),
  )) {
    throw const _Stop('refused: background shares a question');
  }
  return (
    source: source,
    digest: _digest(document),
    passages: passages,
    queries: queries,
  );
}

/// [path] is absolute and without links: the script resolves it.
bool _isInWorktree(String path) {
  var directory = Directory(path);
  while (true) {
    if (FileSystemEntity.typeSync('${directory.path}/.git') !=
        FileSystemEntityType.notFound) {
      return true;
    }
    if (directory.parent.path == directory.path) return false;
    directory = directory.parent;
  }
}

void _checkFile(String path) {
  final stat = FileStat.statSync(path);
  if (stat.type != FileSystemEntityType.file) {
    throw const _Stop('failed: cannot read the corpus');
  }
  if (_isInWorktree(path)) {
    throw const _Stop('refused: worktree holds the corpus');
  }
  const othersRead = 4;
  if (stat.mode & othersRead != 0) {
    throw const _Stop('refused: permissions let other system users read it');
  }
}

void _checkConsent(_Json corpus) {
  final consent = corpus['consent'];
  final record = consent is _Json ? consent['record'] : null;
  if (consent is! _Json || record is! String || record.trim().isEmpty) {
    throw const _Stop('refused: consent is not recorded');
  }
  final day = consent['expiresOn'];
  final date = day is String ? DateTime.tryParse('${day}T00:00:00Z') : null;
  // Parsing turns 31 February into a day of March.
  if (date == null || date.toIso8601String().substring(0, 10) != day) {
    throw const _Stop('refused: expiry date is missing or invalid');
  }
  if (!DateTime.now().toUtc().isBefore(date.add(const Duration(days: 1)))) {
    throw const _Stop('refused: expired, delete the corpus');
  }
}

/// As model_manifest.py compares questions with the background.
String _folded(String text) =>
    text.toLowerCase().trim().split(RegExp(r'\s+')).join(' ');

/// Over the content in a fixed order of rows and keys. An extended consent
/// does not make another corpus.
String _digest(_Json document) {
  Object? ordered(Object? value) => switch (value) {
    final _Json map => {
      for (final key in map.keys.sorted()) key: ordered(map[key]),
    },
    final List<Object?> list
        when list.every((row) => row is _Json && row['id'] is String) =>
      list
          .cast<_Json>()
          .sortedBy((row) => row['id']! as String)
          .map(ordered)
          .toList(),
    final List<Object?> list => list.map(ordered).toList(),
    _ => value,
  };
  final content = {...document}..remove('consent');
  return sha256.convert(utf8.encode(jsonEncode(ordered(content)))).toString();
}

_Passage _passage(_Json row, _Group group) {
  final id = _name(row, 'id');
  final language = _language(row);
  final body = _name(row, group == _Group.requests ? 'description' : 'text');
  if (group != _Group.people) {
    final title = _field<String>(row, 'title');
    return (
      id: id,
      result: id,
      language: language,
      text: title.isEmpty ? body : '$title $body',
      statement: null,
    );
  }
  final subject = _name(row, 'subjectId');
  return (
    id: id,
    result: subject,
    language: language,
    text: body,
    statement: VisibleStatementRevision(
      StatementRevisionView(
        statementId: id,
        revisionId: _name(row, 'revisionId'),
        authorId: _name(row, 'authorId'),
        subjectId: subject,
        revisionNumber: 1,
        text: body,
        requestId: null,
        withdrawnAt: null,
        review: null,
      ),
      null,
    ),
  );
}

_Query _query(
  _Json row,
  Map<_Group, List<_Passage>> passages, {
  required bool labelled,
}) {
  final group =
      _Group.values.asNameMap()[_field<String>(row, 'group')] ??
      (throw const _Stop('failed: invalid group'));
  final classes = _list<String>(row, 'classes').toSet();
  if (classes.isEmpty || !_classNames.containsAll(classes)) {
    throw const _Stop('failed: invalid classes');
  }
  final evidence = _field<_Json>(row, 'evidence');
  final texts = {for (final p in passages[group]!) p.id: p.text};
  final matches = _list<_Json>(evidence, 'matches');
  _unique(matches.map((match) => _name(match, 'id')), 'matches');
  final forms = _field<_Json>(evidence, 'forms');
  return (
    id: _name(row, 'id'),
    language: _language(row),
    group: group,
    classes: classes,
    text: row.containsKey('request')
        ? _requestText(_field<_Json>(row, 'request'))
        : _name(row, 'text'),
    matches: {
      for (final match in matches)
        _name(match, 'id'): _match(match, texts[match['id']]),
    },
    forms: {
      for (final form in forms.keys)
        form: {
          for (final term in _list<_Json>(forms, form))
            (term: _name(term, 'term'), exact: _field<bool>(term, 'exact')),
        },
    },
    labels: labelled
        ? (
            useful: _list<String>(row, 'useful').toSet(),
            expected: {
              for (final method in _Method.values)
                method: _list<String>(
                  _field<_Json>(row, 'expected'),
                  method.name,
                ),
            },
            keywordMisses: row.containsKey('expectedKeywordMisses')
                ? _list<String>(row, 'expectedKeywordMisses')
                : const [],
          )
        : null,
  );
}

String _requestText(_Json request) => requestSearchQuery(
  title: _field<String>(request, 'title'),
  description: _field<String>(request, 'description'),
);

_Match _match(_Json row, String? text) {
  if (text == null) throw const _Stop('failed: a match of an unknown ID');
  var end = 0;
  final highlights = <StatementHighlight>[];
  for (final span in _list<_Json>(row, 'highlights')) {
    final start = _field<int>(span, 'start');
    if (start < end) throw const _Stop('failed: invalid highlights');
    end = _field<int>(span, 'end');
    final kind = _field<String>(span, 'kind');
    if (end <= start ||
        end > text.length ||
        !const {'exact', 'inflected'}.contains(kind)) {
      throw const _Stop('failed: invalid highlights');
    }
    highlights.add((start: start, end: end, kind: kind));
  }
  return (
    matchedTerms: _field<int>(row, 'matchedTerms'),
    totalTerms: _field<int>(row, 'totalTerms'),
    exactPhrase: _field<bool>(row, 'exactPhrase'),
    highlights: highlights,
  );
}

_Vectors _vectors(_Json document, String kind) => {
  for (final row in _list<_Json>(document, kind))
    _name(row, 'id'): (
      vector: [for (final v in _list<num>(row, 'vector')) v.toDouble()],
      // A query has no mean.
      mean: kind == 'queries' ? 0 : _field<num>(row, 'mean').toDouble(),
    ),
};

// ---------------------------------------------------------------------------
// Evaluation.

void _evaluate(String corpus, String judgments, String out, String observed) {
  final isCorpus = corpus.isNotEmpty;
  final set = _load(corpus);
  final encoded = _read(observed, 'encoder output');
  final queryVectors = _vectors(encoded, 'queries');
  final passageVectors = _vectors(encoded, 'passages');
  final ranked = [
    for (final query in set.queries)
      (
        query: query,
        lists: {
          for (final method in _Method.values)
            method: _rank(
              query,
              set.passages[query.group]!,
              queryVectors[query.id]!.vector,
              passageVectors,
              method,
            ),
        },
      ),
  ];
  final ids = _OpaqueIds(set.digest);
  final judged = judgments.isEmpty
      ? null
      : _judgments(_read(judgments, 'judgments'), {
          for (final (:query, :lists) in ranked)
            for (final result in _candidates(lists))
              (ids.query(query), ids.candidate(query, result)),
        });
  final outcomes = [
    for (final (:query, :lists) in ranked)
      (
        query: query,
        lists: lists,
        useful:
            query.labels?.useful ??
            (judged == null
                ? null
                : {
                    for (final result in _candidates(lists))
                      if (judged.contains((
                        ids.query(query),
                        ids.candidate(query, result),
                      )))
                        result,
                  }),
      ),
  ];

  final failures = <String>[];
  final parity = isCorpus
      ? const <String, Object?>{}
      : _parity(encoded, failures);
  final misses = _checkLabels(outcomes, failures);
  final verdict = judged == null ? null : _verdict(outcomes);
  final report = <String, Object?>{
    'source': set.source,
    'settings': _settings(set),
    'baseline': _Method.keyword.name,
    'groups': {
      for (final group in _Group.values)
        group.name: _groupReport(
          group,
          outcomes.where((row) => row.query.group == group).toList(),
          isCorpus ? ids : null,
        ),
    },
    'errors': _errors(outcomes),
    'expectedKeywordMisses': misses,
    'parity': parity,
    'verdict': verdict,
    'pilot': _pilot(set.source, verdict),
  };
  if (out.isNotEmpty) {
    Directory(out).createSync(recursive: true);
    void write(String name, Object? document) => File(
      '$out/$name',
    ).writeAsStringSync('${jsonEncode(document)}\n');
    write('report.json', report);
    write('scores.json', _scores(set, outcomes, ids));
    write('sheet.json', _sheet(set, outcomes, ids));
    if (!isCorpus) write('observed.json', encoded);
  }
  _print(report);
  if (failures.isNotEmpty) throw _Stop(failures.join('\n'));
  if (verdict case {'passed': false}) {
    throw const _Stop(
      'failed: too few answerable questions have a useful result',
    );
  }
}

List<RankedSearchHit> _rank(
  _Query query,
  List<_Passage> passages,
  List<double> queryVector,
  _Vectors vectors,
  _Method method,
) {
  final keyword = [
    if (method != _Method.semantic)
      for (final passage in passages)
        if (query.matches[passage.id] case final match?) (passage, match),
  ];
  final semantic = [
    if (method != _Method.keyword)
      for (final passage in passages) (passage, vectors[passage.id]!),
  ];
  final people = (
    direct: const <String>[],
    keyword: [
      for (final (passage, match) in keyword)
        if (passage.statement case final statement?)
          (
            statement: statement,
            matchedTerms: match.matchedTerms,
            totalTerms: match.totalTerms,
            exactPhrase: match.exactPhrase,
            highlights: match.highlights,
          ),
    ],
    semantic: [
      for (final (passage, (:vector, :mean)) in semantic)
        if (passage.statement case final statement?)
          (statement: statement, vector: vector, mean: mean),
    ],
  );
  const none = (
    direct: <String>[],
    keyword: <ContentKeywordHit>[],
    semantic: <({String id, List<double> vector})>[],
  );
  final content = (
    direct: const <String>[],
    keyword: [
      for (final (passage, match) in keyword)
        (
          id: passage.id,
          text: passage.text,
          matchedTerms: match.matchedTerms,
          totalTerms: match.totalTerms,
          exactPhrase: match.exactPhrase,
          highlights: match.highlights,
        ),
    ],
    semantic: [
      for (final (passage, (:vector, mean: _)) in semantic)
        (id: passage.id, vector: vector),
    ],
  );
  final ranked = rankSearchResults(
    query: query.text,
    queryVector: queryVector,
    matchesByForm: query.forms,
    people: people,
    requests: query.group == _Group.requests ? content : none,
    posts: query.group == _Group.posts ? content : none,
    limit: passages.length,
  );
  return switch (query.group) {
    _Group.people => ranked.people,
    _Group.requests => ranked.requests,
    _Group.posts => ranked.posts,
  };
}

Set<String> _candidates(Map<_Method, List<RankedSearchHit>> lists) => {
  for (final hit in lists.values.flattened) hit.id,
};

Iterable<String> _top(_Outcome outcome, _Method method) =>
    outcome.lists[method]!.take(_listed).map((hit) => hit.id);

/// Hashes, so that an ID tells neither its source nor a rank. The digest makes
/// them differ between corpora and equal between runs.
class _OpaqueIds {
  const _OpaqueIds(this._digest);

  final String _digest;

  String query(_Query query) => _hash(['query', query.id]);

  String candidate(_Query query, String result) =>
      _hash(['candidate', query.id, result]);

  String _hash(List<String> parts) => sha256
      .convert(utf8.encode(jsonEncode([_digest, ...parts])))
      .toString()
      .substring(0, 16);
}

/// The useful pairs. [sheet] has every pair that needs exactly one judgment.
Set<(String, String)> _judgments(_Json document, Set<(String, String)> sheet) {
  final judged = <(String, String), bool>{};
  for (final row in _list<_Json>(document, 'judgments')) {
    final key = (_name(row, 'query'), _name(row, 'candidate'));
    if (!sheet.contains(key)) {
      throw const _Stop(
        'failed: a judgment has an ID that is not on the sheet',
      );
    }
    if (judged.containsKey(key)) {
      throw const _Stop('failed: a candidate is judged twice');
    }
    judged[key] = _field<bool>(row, 'useful');
  }
  final missing = sheet.length - judged.length;
  if (missing > 0) throw _Stop('failed: $missing candidates have no judgment');
  return {
    for (final MapEntry(:key, :value) in judged.entries)
      if (value) key,
  };
}

/// Compares the encoder with the recorded vectors and means of the fixtures.
_Json _parity(_Json observed, List<String> failures) {
  final reference = _read('$_contract/relevance/reference.json', 'reference');
  final tolerance = _field<num>(
    _read('$_contract/model/reference.json', 'model reference'),
    'cpuTolerance',
  );
  final counts = {
    for (final language in _languages) language: {'queries': 0, 'passages': 0},
  };
  final drift = {for (final language in _languages) language: 0.0};
  for (final kind in ['queries', 'passages']) {
    final texts = {
      for (final document in [reference, observed])
        document: {
          for (final row in _list<_Json>(document, kind))
            _name(row, 'id'): (_language(row), _name(row, 'text')),
        },
    };
    final expected = _vectors(reference, kind);
    final actual = _vectors(observed, kind);
    for (final id in {...expected.keys, ...actual.keys}) {
      final row = texts[reference]![id];
      final (a, b) = (expected[id], actual[id]);
      if (row == null ||
          a == null ||
          b == null ||
          row != texts[observed]![id] ||
          a.vector.length != b.vector.length) {
        failures.add('failed: $id: the reference is for another text');
        continue;
      }
      var difference = (a.mean - b.mean).abs();
      for (final (i, value) in a.vector.indexed) {
        difference = max(difference, (value - b.vector[i]).abs());
      }
      final (language, _) = row;
      counts[language]![kind] = counts[language]![kind]! + 1;
      drift[language] = max(drift[language]!, difference);
      if (difference > tolerance) {
        failures.add('failed: $id: outside CPU tolerance by $difference');
      }
    }
  }
  return {
    for (final MapEntry(key: language, value: count) in counts.entries)
      language: {
        ...count,
        'means': count['passages'],
        'maxAbsDiff': drift[language],
      },
  };
}

/// Checks the recorded orders of the fixtures. A corpus has none.
List<_Json> _checkLabels(List<_Outcome> outcomes, List<String> failures) {
  const same = ListEquality<String>();
  final misses = <_Json>[];
  for (final outcome in outcomes) {
    final labels = outcome.query.labels;
    if (labels == null) continue;
    final id = outcome.query.id;
    for (final method in _Method.values) {
      if (!same.equals(
        _top(outcome, method).toList(),
        labels.expected[method],
      )) {
        failures.add('failed: $id: unexpected ${method.name} order');
      }
    }
    for (final result in labels.keywordMisses) {
      if (outcome.lists[_Method.keyword]!.any((hit) => hit.id == result) ||
          !_top(outcome, _Method.semantic).contains(result)) {
        failures.add('failed: $id: $result is no longer a keyword miss');
      } else {
        misses.add({'query': id, 'id': result});
      }
    }
  }
  return misses;
}

// ---------------------------------------------------------------------------
// Reporting.

_Json _groupReport(_Group group, List<_Outcome> outcomes, _OpaqueIds? ids) => {
  'scoring': group == _Group.people ? 'centered' : 'uncentered',
  'queries': outcomes.length,
  'totals': _counts(outcomes),
  'classes': {
    for (final name in _classNames)
      if (outcomes.where((row) => row.query.classes.contains(name)).toList()
          case final own when own.isNotEmpty)
        name: {'queries': own.length, ..._counts(own)},
  },
  'results': [
    for (final outcome in outcomes)
      {
        'query': ids?.query(outcome.query) ?? outcome.query.id,
        if (ids == null) 'text': outcome.query.text,
        for (final method in _Method.values)
          method.name: [
            for (final hit in outcome.lists[method]!.take(_listed))
              {
                'id': ids?.candidate(outcome.query, hit.id) ?? hit.id,
                'useful': outcome.useful?.contains(hit.id),
                if (ids == null) 'quote': hit.quote?.statement.text,
              },
          ],
      },
  ],
};

/// Null counts say that nothing is judged yet.
_Json _counts(List<_Outcome> outcomes) {
  int? count(_Method method, int listed) =>
      outcomes.any((row) => row.useful == null)
      ? null
      : outcomes
            .where(
              (row) => _top(row, method).take(listed).any(row.useful!.contains),
            )
            .length;
  return {
    for (final method in _Method.values)
      method.name: {
        'usefulFirst': count(method, 1),
        'usefulTopThree': count(method, _listed),
      },
  };
}

/// Each question without a useful fused result is either a gap, when nothing
/// visible would help, or a ranking error.
({int gaps, int rankingErrors, int displaced})? _missed(
  List<_Outcome> outcomes,
) {
  var (gaps, rankingErrors, displaced) = (0, 0, 0);
  for (final outcome in outcomes) {
    final useful = outcome.useful;
    if (useful == null) return null;
    final fused = _top(outcome, _Method.fused).toSet();
    if (useful.isEmpty) {
      gaps++;
    } else if (!useful.any(fused.contains)) {
      rankingErrors++;
    }
    displaced += _top(
      outcome,
      _Method.keyword,
    ).where((id) => useful.contains(id) && !fused.contains(id)).length;
  }
  return (gaps: gaps, rankingErrors: rankingErrors, displaced: displaced);
}

_Json? _errors(List<_Outcome> outcomes) => switch (_missed(outcomes)) {
  null => null,
  (:final gaps, :final rankingErrors, :final displaced) => {
    'coverageGaps': gaps,
    'rankingErrors': rankingErrors,
    'displacedMatches': displaced,
  },
};

_Json? _verdict(List<_Outcome> outcomes) {
  final missed = _missed(outcomes);
  if (missed == null) return null;
  final threshold = _field<int>(
    _field<_Json>(_read('$_contract/policy.json', 'policy'), 'usefulTopThree'),
    'value',
  );
  final answerable = outcomes.length - missed.gaps;
  final useful = answerable - missed.rankingErrors;
  return {
    'useful': useful,
    'answerable': answerable,
    'unanswerable': missed.gaps,
    'thresholdPercent': threshold,
    'passed': answerable > 0 && useful * 100 >= threshold * answerable,
  };
}

/// Only a judged pilot corpus closes the gate. Synthetic and test data never
/// count.
_Json _pilot(String source, _Json? verdict) => source != 'pilot'
    ? {'status': 'unavailable', 'gate': 'outstanding'}
    : verdict == null
    ? {'status': 'unjudged', 'gate': 'outstanding'}
    : {
        'status': 'judged',
        'gate': verdict['passed'] == true ? 'passed' : 'failed',
      };

/// The ranks of every candidate. With k they give the fused scores too.
_Json _scores(_EvaluationSet set, List<_Outcome> outcomes, _OpaqueIds ids) => {
  'settings': _settings(set),
  'rows': [
    for (final outcome in outcomes)
      for (final result in _candidates(outcome.lists).sorted())
        {
          'query': ids.query(outcome.query),
          'candidate': ids.candidate(outcome.query, result),
          for (final method in _Method.values)
            method.name: switch (outcome.lists[method]!.indexWhere(
              (hit) => hit.id == result,
            )) {
              -1 => null,
              final index => index + 1,
            },
          'useful': outcome.useful?.contains(result),
        },
  ].sortedBy((row) => '${row['query']} ${row['candidate']}'),
};

/// Sorted by the opaque IDs, which know nothing of the ranking.
_Json _sheet(_EvaluationSet set, List<_Outcome> outcomes, _OpaqueIds ids) => {
  'queries': [
    for (final outcome in outcomes)
      {
        'id': ids.query(outcome.query),
        'text': outcome.query.text,
        'candidates': [
          for (final result in _candidates(outcome.lists))
            {
              'id': ids.candidate(outcome.query, result),
              'texts': {
                for (final passage in set.passages[outcome.query.group]!)
                  if (passage.result == result) passage.text,
              }.sorted(),
            },
        ].sortedBy((row) => row['id']! as String),
      },
  ].sortedBy((row) => row['id']! as String),
};

void _print(_Json report) {
  final source = report['source'];
  print(
    source == 'pilot'
        ? 'evaluation of a consented corpus'
        : 'evaluation of $source data: shows that the harness works, '
              'not how good search is',
  );
  print('settings: ${jsonEncode(report['settings'])}');
  for (final MapEntry(key: language, :value) in _field<_Json>(
    report,
    'parity',
  ).entries) {
    print('$language: ${jsonEncode(value)}');
  }
  final groups = _field<_Json>(report, 'groups');
  for (final name in groups.keys) {
    final group = _field<_Json>(groups, name);
    print('$name (${group['scoring']}): ${group['queries']} queries');
    print(
      '  baseline keyword, semantic, fused: ${jsonEncode(group['totals'])}',
    );
    for (final MapEntry(key: label, :value) in _field<_Json>(
      group,
      'classes',
    ).entries) {
      print('  $label: ${jsonEncode(value)}');
    }
    for (final row in _list<_Json>(group, 'results')) {
      String list(_Method method) =>
          _list<_Json>(row, method.name).map((hit) => hit['id']).join(' ');
      print(
        '  ${row['query']}: '
        '${_Method.values.map((m) => '${m.name} [${list(m)}]').join(', ')}',
      );
    }
  }
  for (final miss in _list<_Json>(report, 'expectedKeywordMisses')) {
    print('expected keyword miss: ${miss['query']}, ${miss['id']}');
  }
  print('errors: ${jsonEncode(report['errors'])}');
  print('verdict: ${jsonEncode(report['verdict'])}');
  final pilot = _field<_Json>(report, 'pilot');
  print('pilot: ${pilot['status']}, gate ${pilot['gate']}');
}
