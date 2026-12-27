import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/data/repository/person_visibility_repository.dart';
import 'package:tentura_server/domain/policy/request_query_policy.dart';
import 'package:tentura_server/domain/policy/search_rank_policy.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';

import 'statement_contract_fixture.dart';

// What the relevance suite expects of the evaluation script. All paths are
// relative to the repository.
//
//   bash scripts/statement_search/relevance.sh
//       [--corpus FILE [--judgments FILE] [--result FILE]] [--out DIR]
//
// Exit codes: 0 passed, 1 mismatch or bad data, 3 unavailable prerequisite.
// It runs offline, so it cannot ask PostgreSQL: an evaluation set carries the
// recorded rows of the production matcher as `evidence`. The script never
// writes to the evaluation set or to the reference.
//
// Evaluation set (relevance/fixtures.json, or the file given as --corpus):
//   source      "synthetic" for the fixtures, "test" for the sets of this
//               suite, "pilot" for a consented corpus. Only "pilot" can ever
//               be pilot evidence.
//   people      {id, name}
//   statements  {id, revisionId, authorId, subjectId, language, text}
//   requests    {id, authorId, language, title, description}
//   posts       {id, authorId, language, title, text}
//   queries     {id, language, group: people|requests|posts, classes, evidence,
//               and either text or request: {title, description}}. Fixtures
//               also have useful (synthetic labels, by result ID), expected
//               (three lists) and sometimes expectedKeywordMisses.
//   evidence    {matches: [{id, matchedTerms, totalTerms, exactPhrase,
//               highlights}], forms: {spelling: [{term, exact}]}}, where forms
//               is the matchesByForm of rankSearchResults. The text of a
//               Request or Post is its title and body joined with a space,
//               or the body alone when the title is empty.
//   A corpus also has consent: {record, expiresOn: YYYY-MM-DD} and
//   calibration: [texts of the questions used to choose the settings].
//
// Result IDs are subject, Request and Post IDs. For a corpus every ID in every
// output is an opaque one, the same in all files and in every run on the same
// content. The order of the rows of a set changes neither IDs nor the digest.
//
// Files in DIR:
//   report.json {source, settings: {k, encoderVersion, backgroundVersion,
//     corpusDigest}, baseline: "keyword",
//     groups: {people|requests|posts: {scoring: centered|uncentered, queries,
//       totals: COUNTS, classes: {NAME: {queries, ...COUNTS}},
//       results: [{query, text, keyword: [HIT], semantic: [HIT],
//       fused: [HIT]}]}},
//     errors: {coverageGaps, rankingErrors, displacedMatches},
//     expectedKeywordMisses: [{query, id}],
//     parity: {NL|EN|RU: {queries, passages, means, maxAbsDiff}},
//     verdict: null or {useful, answerable, unanswerable, thresholdPercent,
//       passed}, pilot: {status, gate}}
//     COUNTS is {keyword|semantic|fused: {usefulFirst, usefulTopThree}}, a HIT
//     is {id, useful, quote}. Lists hold the first three. For a corpus there
//     is no text and no quote, and useful is null before it is judged. parity
//     and expectedKeywordMisses describe the fixtures only.
//   scores.json {settings, rows: [{query, candidate, keyword, semantic, fused,
//     ...}]}: the score export, with opaque IDs even for the fixtures and the
//     rank from one in each full list, or null.
//   sheet.json {queries: [{id, text, candidates: [{id, texts}]}]}: what the
//     judges get. texts are the statements about a person, or the one text of
//     a Request or Post.
//     Every result of any method is a candidate. Their order must not follow a
//     rank, nor the source IDs, which break ties in the ranking.
//   observed.json: the encoder output for the fixtures, in the format of
//     relevance/reference.json. Never written for a corpus.
// --judgments: {judgments: [{query, candidate, useful}]}, one row for every
// candidate of the sheet. --result: an earlier report.json to check against
// the current settings and corpus.
//
// report.json is also written when a recorded order differs. A refusal writes
// no file. The encoder's vectors depend on the texts it encodes together, by
// more than cpuTolerance, so every text is encoded alone, as in production.
//
// Console lines that the suite reads:
//   failed: ...                        names the query or example that failed
//   refused: REASON ...                one of worktree, permissions, consent,
//                                      expiry, expired, calibration, background
//   needs rerun: NAME, ...             the settings that differ
//   pilot: ...                         status and gate of the pilot evidence
const relevanceScript = 'scripts/statement_search/relevance.sh';
const relevanceFixtures = '$contractDir/relevance/fixtures.json';
const relevanceReference = '$contractDir/relevance/reference.json';
const methods = ['keyword', 'semantic', 'fused'];
const groups = ['people', 'requests', 'posts'];

/// What is searched for [query].
String queryText(Json query) => switch (query['request']) {
  final Json request => requestSearchQuery(
    title: request['title']! as String,
    description: request['description']! as String,
  ),
  _ => query['text']! as String,
};

typedef Passage = ({String id, String result, String title, String body});

/// The texts that a query of [group] searches.
List<Passage> passagesOf(Json set, String group) => [
  for (final row in rows(set, group == 'people' ? 'statements' : group))
    (
      id: row['id']! as String,
      result: (row['subjectId'] ?? row['id'])! as String,
      title: (row['title'] ?? '') as String,
      body: (row['description'] ?? row['text'])! as String,
    ),
];

String passageText(Passage passage) => [
  if (passage.title.isNotEmpty) passage.title,
  passage.body,
].join(' ');

/// What the production matcher and tokenizer return for [query], with the
/// phrase and spelling rules of the production readers.
Future<Json> recordEvidence(
  Connection db,
  String query,
  List<Passage> passages,
) async {
  const phrase = PersonVisibilityRepository.tokenPhrase;
  final matches = <Json>[];
  final spellings = <String>{};
  for (final passage in passages) {
    final text = passageText(passage);
    final row = (await db.execute(
      Sql.named('''
SELECT m.matched_terms, m.total_terms, m.highlights,
  m.matched_terms = m.total_terms AND EXISTS (
    SELECT 1 FROM unnest(ARRAY[@title::text, @body::text]) AS part
    WHERE strpos(($phrase(part)), ($phrase(@query::text))) > 0
  ) AS exact_phrase
FROM public.statement_search_match(@query::text, @text::text) m
'''),
      parameters: {
        'query': query,
        'text': text,
        'title': passage.title,
        'body': passage.body,
      },
    )).single.toColumnMap();
    if (row['matched_terms'] == 0) continue;
    final highlights = (row['highlights']! as List<Object?>).cast<Json>();
    matches.add({
      'id': passage.id,
      'matchedTerms': row['matched_terms'],
      'totalTerms': row['total_terms'],
      'exactPhrase': row['exact_phrase'],
      'highlights': [
        for (final span in highlights)
          {'start': span['start'], 'end': span['end'], 'kind': span['kind']},
      ],
    });
    for (final span in highlights) {
      spellings.add(text.substring(span['start']! as int, span['end']! as int));
    }
  }
  final found = await db.execute(
    Sql.named('''
SELECT DISTINCT lower(f.form), q.term, q.term = d.term
FROM unnest(@forms::text[]) AS f(form)
CROSS JOIN LATERAL public.statement_search_tokens(f.form) d
JOIN public.statement_search_tokens(@query::text) q
  ON q.term = d.term OR q.dutch = d.dutch OR q.english = d.english
  OR q.russian = d.russian
ORDER BY 1, 2, 3
'''),
    parameters: {
      'query': query,
      'forms': TypedValue(Type.textArray, spellings.toList()),
    },
  );
  final forms = <String, List<Json>>{};
  for (final [form, term, exact] in found) {
    (forms[form! as String] ??= []).add({'term': term, 'exact': exact});
  }
  return {'matches': matches, 'forms': forms};
}

/// The order that production gives to [passages] on this evidence, each result
/// with the statement it quotes.
List<({String id, String? quote})> productionOrder(
  Json query,
  List<Passage> passages, {
  required Json vectors,
  bool keyword = true,
  bool semantic = true,
}) {
  final people = query['group'] == 'people';
  final evidence = query['evidence']! as Json;
  final matches = {
    if (keyword)
      for (final match in rows(evidence, 'matches')) match['id']: match,
  };
  final encoded = {
    for (final row in rows(vectors, 'passages')) row['id']: row,
  };
  VisibleStatementRevision statement(Passage passage) =>
      VisibleStatementRevision(
        StatementRevisionView(
          statementId: passage.id,
          revisionId: '${passage.id} revision',
          authorId: 'author',
          subjectId: passage.result,
          revisionNumber: 1,
          text: passage.body,
          requestId: null,
          withdrawnAt: null,
          review: null,
        ),
        null,
      );
  List<({int start, int end, String kind})> spans(Json match) => [
    for (final span in rows(match, 'highlights'))
      (
        start: span['start']! as int,
        end: span['end']! as int,
        kind: span['kind']! as String,
      ),
  ];
  final content = (
    direct: const <String>[],
    keyword: [
      for (final passage in passages)
        if (matches[passage.id] case final match? when !people)
          (
            id: passage.id,
            text: passageText(passage),
            matchedTerms: match['matchedTerms']! as int,
            totalTerms: match['totalTerms']! as int,
            exactPhrase: match['exactPhrase']! as bool,
            highlights: spans(match),
          ),
    ],
    semantic: [
      if (semantic && !people)
        for (final passage in passages)
          (id: passage.id, vector: vectorOf(encoded[passage.id]!)),
    ],
  );
  const none = (
    direct: <String>[],
    keyword: <ContentKeywordHit>[],
    semantic: <({String id, List<double> vector})>[],
  );
  final ranked = rankSearchResults(
    query: queryText(query),
    queryVector: semantic
        ? vectorOf(
            rows(vectors, 'queries').singleWhere((q) => q['id'] == query['id']),
          )
        : null,
    matchesByForm: {
      for (final MapEntry(key: form, value: terms)
          in (evidence['forms']! as Json).entries)
        form: {
          for (final term in (terms! as List<Object?>).cast<Json>())
            (term: term['term']! as String, exact: term['exact']! as bool),
        },
    },
    people: (
      direct: const [],
      keyword: [
        for (final passage in passages)
          if (matches[passage.id] case final match? when people)
            (
              statement: statement(passage),
              matchedTerms: match['matchedTerms']! as int,
              totalTerms: match['totalTerms']! as int,
              exactPhrase: match['exactPhrase']! as bool,
              highlights: spans(match),
            ),
      ],
      semantic: [
        if (semantic && people)
          for (final passage in passages)
            (
              statement: statement(passage),
              vector: vectorOf(encoded[passage.id]!),
              mean: (encoded[passage.id]!['mean']! as num).toDouble(),
            ),
      ],
    ),
    requests: query['group'] == 'requests' ? content : none,
    posts: query['group'] == 'posts' ? content : none,
    limit: passages.length,
  );
  return [
    for (final hit in switch (query['group']) {
      'people' => ranked.people,
      'requests' => ranked.requests,
      _ => ranked.posts,
    })
      (id: hit.id, quote: hit.quote?.statement.text),
  ];
}

List<double> vectorOf(Json row) => [
  for (final value in row['vector']! as List<Object?>)
    (value! as num).toDouble(),
];

double dot(List<double> a, List<double> b) {
  var sum = 0.0;
  for (final (i, value) in a.indexed) {
    sum += value * b[i];
  }
  return sum;
}

/// A copy to change without touching the original.
Json copyOf(Json document) => jsonDecode(jsonEncode(document)) as Json;

typedef RelevanceRun = ({
  int exit,
  String stdout,
  String console,
  Map<String, String> files,
});

final encoderBundle = repo.uri
    .resolve(
      Platform.environment['TENTURA_ENCODER_DIR'] ??
          'packages/server/models/encoder',
    )
    .toFilePath();

/// Runs the script with no network. [replacements] (repository path to
/// contents) are mounted read-only over the checked-in files. Without [model]
/// the mount is unset, or set to [bundle].
RelevanceRun runRelevance({
  List<String> arguments = const [],
  Map<String, String> replacements = const {},
  Map<String, String> environment = const {},
  bool model = true,
  String? bundle,
}) {
  final scratch = Directory.systemTemp.createTempSync('relevance-run-');
  try {
    final out = Directory('${scratch.path}/out')..createSync();
    final mounts = <String>[];
    for (final (index, MapEntry(:key, :value))
        in replacements.entries.indexed) {
      final file = File('${scratch.path}/$index')..writeAsStringSync(value);
      mounts.addAll(['--ro-bind', file.path, artifact(key).path]);
    }
    final inherited = Map.of(Platform.environment)
      ..remove('TENTURA_ENCODER_DIR')
      ..remove('TEST_ENCODER_THREAD_LIMIT')
      ..remove('TEST_ENCODER_INPUT_DIR')
      ..remove('TEST_ENCODER_EVIDENCE_DIR')
      ..remove('TENTURA_OBSERVED_JSON');
    final result = Process.runSync(
      'timeout',
      [
        '--kill-after=10s',
        '10m',
        'bwrap',
        '--die-with-parent',
        '--unshare-net',
        ...['--bind', '/', '/', '--dev', '/dev', '--proc', '/proc'],
        if (model) ...['--ro-bind', encoderBundle, encoderBundle],
        ...mounts,
        '--',
        'bash',
        relevanceScript,
        '--out',
        out.path,
        ...arguments,
      ],
      workingDirectory: repo.path,
      includeParentEnvironment: false,
      environment: {
        ...inherited,
        'CARGO_NET_OFFLINE': 'true',
        'LC_ALL': 'C.UTF-8',
        'TENTURA_ENCODER_DIR': ?(model ? encoderBundle : bundle),
        ...environment,
      },
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    return (
      exit: result.exitCode,
      stdout: result.stdout as String,
      console: '${result.stdout}\n${result.stderr}',
      files: {
        for (final file in out.listSync(recursive: true).whereType<File>())
          file.path.substring(out.path.length + 1): file.readAsStringSync(),
      },
    );
  } finally {
    scratch.deleteSync(recursive: true);
  }
}

extension RelevanceOutput on RelevanceRun {
  Json document(String name) {
    expect(files, contains(name), reason: console);
    return jsonDecode(files[name]!) as Json;
  }

  Json get report => document('report.json');
}

/// Every result row of [report], by query ID.
Map<String, Json> resultsOf(Json report) => {
  for (final group in groups)
    for (final row in rows(
      (report['groups']! as Json)[group]! as Json,
      'results',
    ))
      row['query']! as String: row,
};

List<Json> hits(Json result, String method) => rows(result, method);

List<String> hitIds(Json result, String method) => [
  for (final hit in hits(result, method)) hit['id']! as String,
];
