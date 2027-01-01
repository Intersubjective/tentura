import 'dart:math';
// The server VM supports mirrors; the Flutter workspace analyzer hides them.
// ignore: uri_does_not_exist
import 'dart:mirrors' as vm;

import 'package:test/test.dart';

import 'package:tentura_server/domain/port/person_visibility_repository_port.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';

import '../support/search_ranking_bindings.dart';

Set<String> _publicFields(Object row) {
  if (row is Record) {
    // VM mirrors can read but not enumerate record getters. Extract the
    // top-level named fields from the VM type, not from the result values.
    // Drop nested types (e.g. a quote record, or a generic with commas).
    var type = row.runtimeType.toString();
    final nested = RegExp(r'\([^()]*\)|<[^<>]*>');
    type = type.substring(1, type.length - 1);
    while (nested.hasMatch(type)) {
      type = type.replaceAll(nested, '');
    }
    return {
      for (final field in RegExp(r'\s(\w+)(?=[,}])').allMatches(type))
        field[1]!,
    };
  }
  return {
    for (final m in vm.reflect(row).type.instanceMembers.values)
      if (m.isGetter &&
          !m.isPrivate &&
          !const {#hashCode, #runtimeType}.contains(m.simpleName))
        vm.MirrorSystem.getName(m.simpleName),
  };
}

void _expectNoRankingMetrics(Set<String> names) {
  expect(names, isNotEmpty);
  final metric = RegExp(
    r'score|percent|pct$|witness(es)?(count|total|number)|'
    '(count|number|total)(of)?witnesses',
  );
  for (final name in names) {
    expect(
      name.toLowerCase().replaceAll('_', ''),
      isNot(matches(metric)),
      reason: 'A reader must not receive the ranking metric $name',
    );
  }
}

const _noPeople = (
  direct: <String>[],
  keyword: <StatementSearchHit>[],
  semantic: <StatementVectorFixture>[],
);
const _noContent = (
  direct: <String>[],
  keyword: <ContentHitFixture>[],
  semantic: <ContentVectorFixture>[],
);

/// Default direction for synthetic query embeddings.
const _queryVector = [1.0, 0.0];

Future<RankedGroups> _rank({
  String query = _query,
  List<double>? queryVector = _queryVector,
  PeopleFixture people = _noPeople,
  ContentFixture requests = _noContent,
  ContentFixture posts = _noContent,
  int limit = 100,
  int? k,
}) => rankFixture((
  query: query,
  // Synthetic dictionary matches omitted from the disclosure-safe L01
  // highlight shape. All other fixture forms match their query term exactly.
  matchesByForm: {
    if (query == _query || query == 'backup PostgreSQL')
      'backups': {(term: 'backup', exact: false)},
    if (query == 'ремонт велосипеда')
      'велосипеду': {(term: 'велосипеда', exact: false)},
  },
  queryVector: queryVector,
  people: people,
  requests: requests,
  posts: posts,
  limit: limit,
  k: k,
));

Future<List<RankedHitView>> _rankPeople({
  String query = _query,
  List<double>? queryVector = _queryVector,
  List<String> direct = const [],
  List<StatementSearchHit> keyword = const [],
  List<StatementVectorFixture> semantic = const [],
  int limit = 100,
  int? k,
}) async => (await _rank(
  query: query,
  queryVector: queryVector,
  people: (direct: direct, keyword: keyword, semantic: semantic),
  limit: limit,
  k: k,
)).people;

List<String> _ids(Iterable<RankedHitView> people) => [
  for (final p in people) p.id,
];

/// Who is shown, in order, each with the ID of the quoted statement.
List<(String, String?)> _quotes(Iterable<RankedHitView> people) => [
  for (final p in people) (p.id, p.quote?.statement.statementId),
];

/// Everything a reader sees, in a form that compares by value.
List<Object?> _shown(RankedGroups results) => [
  for (final p in results.people)
    [
      p.id,
      p.reason,
      p.quote?.statement.statementId,
      p.quote?.statement.authorId,
      p.quote?.statement.text,
      p.quote?.highlights,
    ],
  for (final item in results.requests) ['request', item.id, item.reason],
  for (final item in results.posts) ['post', item.id, item.reason],
];

const _query = 'backup PostgreSQL server';

VisibleStatementRevision _statement(
  String id, {
  required String about,
  String by = 'author',
  String text = 'Knows PostgreSQL',
}) => VisibleStatementRevision(
  StatementRevisionView(
    statementId: id,
    revisionId: '$id-revision',
    authorId: by,
    subjectId: about,
    revisionNumber: 1,
    text: text,
    requestId: null,
    withdrawnAt: null,
    review: null,
  ),
  null,
);

/// Spans of each word at every occurrence, as the statement search returns them.
List<StatementHighlight> _spans(
  String text,
  List<String> exact, [
  List<String> inflected = const [],
]) {
  final spans = <StatementHighlight>[];
  for (final (words, kind) in [(exact, 'exact'), (inflected, 'inflected')]) {
    for (final word in words) {
      final matches = RegExp(
        '(?<![\\p{L}\\p{N}])${RegExp.escape(word)}(?![\\p{L}\\p{N}])',
        unicode: true,
        caseSensitive: false,
      ).allMatches(text);
      expect(matches, isNotEmpty, reason: 'Missing fixture term: $word');
      for (final match in matches) {
        spans.add((start: match.start, end: match.end, kind: kind));
      }
    }
  }
  return spans..sort((a, b) => a.start.compareTo(b.start));
}

/// [exact] and [inflected] are the matched words as spelled in the statement,
/// one for each distinct query term.
StatementSearchHit _hit(
  VisibleStatementRevision statement,
  List<String> exact, {
  List<String> inflected = const [],
  int terms = 3,
  bool wholeQuery = false,
}) => (
  statement: statement,
  matchedTerms: exact.length + inflected.length,
  totalTerms: terms,
  exactPhrase: wholeQuery,
  highlights: _spans(statement.text, exact, inflected),
);

/// Two of the three terms of [_query]. A higher [distance] is a weaker hit.
StatementSearchHit _twoTerms(
  String id, {
  required String about,
  String by = 'author',
  int distance = 0,
}) => _hit(
  _statement(
    id,
    about: about,
    by: by,
    text: 'PostgreSQL ${'then ' * distance}backup',
  ),
  ['PostgreSQL', 'backup'],
);

/// A unit vector whose dot product with [_queryVector] is [similarity].
List<double> _unit(double similarity) => [
  similarity,
  sqrt(1 - similarity * similarity),
];

StatementVectorFixture _vector(
  VisibleStatementRevision statement,
  double similarity, {
  double mean = 0,
}) => (statement: statement, vector: _unit(similarity), mean: mean);

ContentHitFixture _contentHit(
  String id,
  String text,
  List<String> exact, {
  int terms = 3,
  bool wholeQuery = false,
}) => (
  id: id,
  text: text,
  matchedTerms: exact.length,
  totalTerms: terms,
  exactPhrase: wholeQuery,
  highlights: _spans(text, exact),
);

ContentVectorFixture _contentVector(String id, double similarity) => (
  id: id,
  vector: _unit(similarity),
);

/// People at the given (keyword, semantic) ranks. Other people, each found by
/// one path only, take the ranks in between.
({List<StatementSearchHit> keyword, List<StatementVectorFixture> semantic})
_atRanks(
  Map<String, (int?, int?)> ranks,
) {
  Map<int, String> path(String name, int? Function((int?, int?)) rankOf) {
    final taken = {
      for (final MapEntry(key: id, value: both) in ranks.entries)
        if (rankOf(both) case final int rank) rank: id,
    };
    return {
      for (var rank = 1; rank <= taken.keys.fold(0, max); rank++)
        rank: taken[rank] ?? 'other-$name-$rank',
    };
  }

  return (
    keyword: [
      for (final MapEntry(key: rank, value: id) in path(
        'keyword',
        (both) => both.$1,
      ).entries)
        _twoTerms('$id-keyword', about: id, by: 'maria', distance: rank),
    ],
    semantic: [
      for (final MapEntry(key: rank, value: id) in path(
        'semantic',
        (both) => both.$2,
      ).entries)
        _vector(
          _statement(
            '$id-semantic',
            about: id,
            by: 'dina',
            text: 'Restored our database',
          ),
          1 - rank * 0.02,
        ),
    ],
  );
}

void main() {
  group('priority of literal matches', () {
    test('an exact name comes first, then a whole-query match, then the best '
        'match by meaning', () async {
      final people = await _rankPeople(
        query: 'PostgreSQL',
        direct: ['z-named'],
        keyword: [
          _hit(
            _statement('phrase', about: 'y-phrase'),
            ['PostgreSQL'],
            terms: 1,
            wholeQuery: true,
          ),
        ],
        semantic: [
          _vector(_statement('meaning', about: 'a-meaning'), 0.9),
          _vector(_statement('other', about: 'b-meaning'), 0.8),
          _vector(_statement('phrase', about: 'y-phrase'), 0.1),
        ],
      );
      expect(_ids(people), ['z-named', 'y-phrase', 'a-meaning', 'b-meaning']);
    });

    for (final group in ['Request', 'Post']) {
      test('a $group with the exact title comes first, then a whole-query '
          'match, then the best match by meaning', () async {
        final content = (
          direct: ['z-titled'],
          keyword: [
            _contentHit(
              'y-phrase',
              'Our PostgreSQL is slow',
              ['PostgreSQL'],
              terms: 1,
              wholeQuery: true,
            ),
          ],
          semantic: [
            _contentVector('a-meaning', 0.9),
            _contentVector('b-meaning', 0.8),
            _contentVector('y-phrase', 0.1),
          ],
        );
        final results = group == 'Request'
            ? await _rank(query: 'PostgreSQL', requests: content)
            : await _rank(query: 'PostgreSQL', posts: content);
        expect(
          _ids(group == 'Request' ? results.requests : results.posts),
          ['z-titled', 'y-phrase', 'a-meaning', 'b-meaning'],
        );
      });
    }

    test('a whole-query match without an embedding beats a partial match '
        'that wins by meaning in every group', () async {
      final whole = _hit(
        _statement('whole', about: 'z', text: _query),
        ['backup', 'PostgreSQL', 'server'],
        wholeQuery: true,
      );
      final partial = _twoTerms('partial', about: 'a');
      final content = (
        direct: <String>[],
        keyword: [
          for (final hit in [partial, whole])
            (
              id: hit.statement.subjectId,
              text: hit.statement.text,
              matchedTerms: hit.matchedTerms,
              totalTerms: hit.totalTerms,
              exactPhrase: hit.exactPhrase,
              highlights: hit.highlights,
            ),
        ],
        semantic: [_contentVector('a', 0.9)],
      );
      final groups = await _rank(
        people: (
          direct: const [],
          keyword: [partial, whole],
          semantic: [_vector(partial.statement, 0.9)],
        ),
        requests: content,
        posts: content,
      );
      expect(_quotes(groups.people), [('z', 'whole'), ('a', 'partial')]);
      expect(_ids(groups.requests), ['z', 'a']);
      expect(_ids(groups.posts), ['z', 'a']);
    });

    test('people matching the whole query keep the ranks they have among '
        'everyone', () async {
      // Counting only the two of them would tie their fused scores.
      final people = await _rankPeople(
        query: 'PostgreSQL',
        keyword: [
          for (final id in ['a-far', 'b-near'])
            _hit(
              _statement('$id-phrase', about: id),
              ['PostgreSQL'],
              terms: 1,
              wholeQuery: true,
            ),
        ],
        semantic: [
          for (var rank = 1; rank <= 9; rank++)
            _vector(
              _statement(
                'meaning-$rank',
                about: switch (rank) {
                  5 => 'b-near',
                  9 => 'a-far',
                  _ => 'other-$rank',
                },
              ),
              1 - rank * 0.02,
            ),
        ],
      );
      expect(_ids(people).take(2), ['b-near', 'a-far']);
    });
  });

  group('keyword order', () {
    for (final (rule, query, terms, better, worse) in [
      (
        'more distinct terms',
        _query,
        3,
        (
          'Server backup for PostgreSQL',
          ['Server', 'backup', 'PostgreSQL'],
          '',
        ),
        ('PostgreSQL server', ['PostgreSQL', 'server'], ''),
      ),
      (
        'closer terms',
        _query,
        3,
        ('PostgreSQL backup', ['PostgreSQL', 'backup'], ''),
        (
          'PostgreSQL and also a nightly backup',
          ['PostgreSQL', 'backup'],
          '',
        ),
      ),
      (
        'exact spelling over an inflected form',
        _query,
        3,
        ('PostgreSQL backup', ['PostgreSQL', 'backup'], ''),
        ('PostgreSQL backups', ['PostgreSQL'], 'backups'),
      ),
      (
        'exact spelling over an equally long inflected form',
        'ремонт велосипеда',
        2,
        ('Велосипеда ремонт', ['велосипеда', 'ремонт'], ''),
        ('Велосипеду ремонт', ['ремонт'], 'велосипеду'),
      ),
      (
        'closer inflected terms over distant exact ones',
        _query,
        3,
        ('PostgreSQL backups', ['PostgreSQL'], 'backups'),
        (
          'PostgreSQL and also a nightly backup',
          ['PostgreSQL', 'backup'],
          '',
        ),
      ),
      (
        'a meaningful word over a Dutch filler word',
        'hulp met PostgreSQL',
        3,
        ('Kent PostgreSQL', ['PostgreSQL'], ''),
        ('Samen met Maria', ['met'], ''),
      ),
      (
        'a meaningful word over an English filler word',
        'help with PostgreSQL',
        3,
        ('Knows PostgreSQL', ['PostgreSQL'], ''),
        ('Works with Maria', ['with'], ''),
      ),
      (
        'a meaningful word over a Russian filler word',
        'помощь с PostgreSQL',
        3,
        ('Знает PostgreSQL', ['PostgreSQL'], ''),
        ('Работает с Марией', ['с'], ''),
      ),
    ]) {
      test('prefers $rule', () async {
        StatementSearchHit hit(
          String about,
          (String, List<String>, String) match,
        ) => _hit(
          _statement('statement-$about', about: about, text: match.$1),
          match.$2,
          inflected: [if (match.$3.isNotEmpty) match.$3],
          terms: terms,
        );
        // The weaker match has the smaller ID and comes first in the input.
        final people = await _rankPeople(
          query: query,
          keyword: [hit('a-worse', worse), hit('b-better', better)],
        );
        expect(_ids(people), ['b-better', 'a-worse']);
      });
    }

    test('a nearby inflection cannot replace a distant query term in the '
        'covering window', () async {
      const query = 'backup PostgreSQL';
      const farText =
          'PostgreSQL is what our whole team has been running '
          'for years; backup backups';
      final near = _hit(
        _statement('near', about: 'b', text: 'PostgreSQL and a nightly backup'),
        ['PostgreSQL', 'backup'],
        terms: 2,
      );
      // statement_search_match counts two query terms but highlights three
      // occurrences, including the inflection of the already matched backup.
      final far = (
        statement: _statement('far', about: 'a', text: farText),
        matchedTerms: 2,
        totalTerms: 2,
        exactPhrase: false,
        highlights: _spans(farText, ['PostgreSQL', 'backup'], ['backups']),
      );
      final people = await _rankPeople(query: query, keyword: [far, near]);
      expect(_quotes(people), [('b', 'near'), ('a', 'far')]);
      expect(people.last.quote?.highlights, far.highlights);

      // Ignoring inflections is not a fix: this one really is next to the
      // other query term, even though its exact spelling is farther away.
      const closeText = 'PostgreSQL backups and a much later backup';
      final close = (
        statement: _statement('close', about: 'c', text: closeText),
        matchedTerms: 2,
        totalTerms: 2,
        exactPhrase: false,
        highlights: _spans(closeText, ['PostgreSQL', 'backup'], ['backups']),
      );
      final ranked = await _rankPeople(query: query, keyword: [near, close]);
      expect(_quotes(ranked), [('c', 'close'), ('b', 'near')]);
    });

    test('repeating a word gains nothing', () async {
      for (final (repeated, plain) in [('a', 'b'), ('b', 'a')]) {
        final people = await _rankPeople(
          keyword: [
            _hit(
              _statement(
                'repeated',
                about: repeated,
                text: 'PostgreSQL backup backup',
              ),
              ['PostgreSQL', 'backup'],
            ),
            _twoTerms('plain', about: plain),
          ],
        );
        expect(_ids(people), ['a', 'b'], reason: 'repeated by $repeated');
      }
    });
  });

  group('similarity by type', () {
    test(
      'keeps cross-language bread and solar hits, not background noise',
      () async {
        for (final (topic, cosine, mean) in [
          ('bread', .725, .6525),
          ('solar', .732, .5696),
          ('flat tire', .706, .612),
          ('lekke band', .671, .604),
        ]) {
          final people = await _rankPeople(
            query: topic,
            semantic: [
              _vector(_statement(topic, about: 'a'), cosine, mean: mean),
              _vector(_statement('noise', about: 'c'), .644, mean: .561),
              _vector(_statement('generic', about: 'd'), .74, mean: .70),
            ],
          );
          expect(_ids(people), ['a'], reason: topic);
        }
      },
    );

    test('a second skill can be a short phrase in a long Request', () async {
      final music = _statement('music', about: 'a', text: 'I play the piano.');
      final people = await _rankPeople(
        query: 'Can anyone play the piano and teach our kids bicycle repairs?',
        semantic: [_vector(_statement('bike', about: 'b'), .8, mean: .6)],
        keyword: [
          _hit(music, ['play', 'the', 'piano'], terms: 11),
        ],
      );
      expect(_ids(people), unorderedEquals(['a', 'b']));
    });

    test(
      'a location match only survives without the much better tax hit',
      () async {
        final location = _vector(
          _statement('Delft', about: 'b'),
          .760,
          mean: .609,
        );
        final tax = _vector(_statement('tax', about: 'a'), .885, mean: .593);
        const query = 'Dutch tax forms Delft';
        expect(_ids(await _rankPeople(query: query, semantic: [location])), [
          'b',
        ]);
        expect(
          _ids(await _rankPeople(query: query, semantic: [location, tax])),
          ['a'],
        );
      },
    );

    const similar = (0.85, 0.75);
    const specific = (0.75, 0.30);

    test('people are ranked by similarity above the statement mean', () async {
      final people = await _rankPeople(
        semantic: [
          _vector(_statement('A', about: 'a'), similar.$1, mean: similar.$2),
          _vector(_statement('B', about: 'b'), specific.$1, mean: specific.$2),
        ],
      );
      expect(_ids(people), ['b', 'a']);
    });

    test('Requests and Posts are ranked by plain similarity', () async {
      final content = (
        direct: <String>[],
        keyword: <ContentHitFixture>[],
        semantic: [
          _contentVector('a-specific', specific.$1),
          _contentVector('b-similar', similar.$1),
        ],
      );
      final results = await _rank(requests: content, posts: content);
      expect(_ids(results.requests), ['b-similar', 'a-specific']);
      expect(_ids(results.posts), ['b-similar', 'a-specific']);
    });

    test(
      'rotating the query changes the dot product order in each group',
      () async {
        final content = (
          direct: <String>[],
          keyword: <ContentHitFixture>[],
          semantic: [_contentVector('a', 0.9), _contentVector('b', 0.75)],
        );
        for (final (query, expected) in [
          ([1.0, 0.0], ['a', 'b']),
          ([0.73, 0.68], ['b', 'a']),
        ]) {
          final groups = await _rank(
            queryVector: query,
            people: (
              direct: const [],
              keyword: const [],
              semantic: [
                _vector(_statement('A', about: 'a'), 0.9, mean: 0.2),
                _vector(_statement('B', about: 'b'), 0.75, mean: 0.2),
              ],
            ),
            requests: content,
            posts: content,
          );
          for (final hits in [groups.people, groups.requests, groups.posts]) {
            expect(_ids(hits), expected);
          }
        }
      },
    );

    test('generic praise does not outrank a specific statement', () async {
      final people = await _rankPeople(
        semantic: [
          _vector(
            _statement('praise', about: 'a', text: 'Always great to work with'),
            0.70,
            mean: 0.68,
          ),
          _vector(
            _statement('specific', about: 'b', text: 'Restored our database'),
            0.75,
            mean: 0.20,
          ),
        ],
      );
      expect(_quotes(people), [('b', 'specific')]);
    });

    test('a high cosine below its background is dropped', () async {
      final people = await _rankPeople(
        semantic: [
          _vector(_statement('below', about: 'a'), 0.8, mean: 0.84),
          _vector(_statement('above', about: 'b'), 0.75, mean: 0.6),
        ],
      );
      expect(_ids(people), ['b']);
    });
  });

  test('people, Requests and Posts are ranked separately, even with equal '
      'IDs', () async {
    Future<RankedGroups> withPost(double similarity) => _rank(
      people: (
        direct: const [],
        keyword: [_twoTerms('S', about: 'same')],
        semantic: [_vector(_statement('T', about: 'person'), 0.8)],
      ),
      requests: (
        direct: const [],
        keyword: const [],
        semantic: [
          _contentVector('same', 0.76),
          _contentVector('request', 0.82),
        ],
      ),
      posts: (
        direct: const [],
        keyword: const [],
        semantic: [
          _contentVector('same', similarity),
          _contentVector('p', 0.8),
        ],
      ),
    );
    final low = await withPost(0.75);
    final high = await withPost(0.9);
    expect(_ids(low.posts), ['p', 'same']);
    expect(_ids(high.posts), ['same', 'p']);
    List<Object?> otherGroups(RankedGroups groups) => _shown((
      people: groups.people,
      requests: groups.requests,
      posts: const [],
    ));
    expect(otherGroups(low), otherGroups(high));
    for (final results in [low, high]) {
      expect(_quotes(results.people), [('person', 'T'), ('same', 'S')]);
      expect(_ids(results.requests), ['request', 'same']);
    }
  });

  group('one best statement per person', () {
    test('a weak second statement does not dilute the best one', () async {
      final people = await _rankPeople(
        semantic: [
          _vector(_statement('single', about: 'a'), 0.80),
          _vector(_statement('weak', about: 'b'), 0.75),
          _vector(_statement('best', about: 'b'), 0.90),
        ],
      );
      expect(_quotes(people), [('b', 'best'), ('a', 'single')]);
    });

    test('semantic scores are not summed: three similar statements do not '
        'beat one closer statement', () async {
      final people = await _rankPeople(
        semantic: [
          for (final author in ['x', 'y', 'z'])
            _vector(_statement('by-$author', about: 'a', by: author), 0.80),
          _vector(_statement('closer', about: 'b'), 0.85),
        ],
      );
      expect(_ids(people), ['b', 'a']);
    });

    test('three identical keyword statements tie with one', () async {
      for (final (praised, single) in [('a', 'b'), ('b', 'a')]) {
        final people = await _rankPeople(
          keyword: [
            for (final author in ['x', 'y', 'z'])
              _twoTerms('by-$author', about: praised, by: author),
            _twoTerms('single', about: single),
          ],
        );
        expect(_ids(people), ['a', 'b'], reason: 'three about $praised');
      }
    });
  });

  group('merging both paths', () {
    test('k decides between one high rank and two middling ones', () async {
      final ranks = _atRanks({'x': (1, 8), 'y': (4, 4)});
      Future<List<String>> order({int? k}) async => _ids(
        await _rankPeople(
          keyword: ranks.keyword,
          semantic: ranks.semantic,
          k: k,
        ),
      );
      final standard = await order();
      expect(standard.where({'x', 'y'}.contains), ['x', 'y']);
      expect((await order(k: 60)).where({'x', 'y'}.contains), ['y', 'x']);
      expect(standard, containsAll(['other-keyword-2', 'other-semantic-1']));
      expect(standard, hasLength(standard.toSet().length));
    });

    test('k is 10 unless configured', () async {
      // Strict reversals between 9 and 10, then 10 and 11. Neither
      // neighbouring integer can pass by breaking a tie on the ID.
      for (final (high, middling, first) in [
        ((1, 7), (2, 5), 'middling'),
        ((2, 9), (3, 7), 'high'),
        ((1, 6), (3, 3), 'middling'),
        ((1, 9), (4, 4), 'high'),
      ]) {
        final ranks = _atRanks({'high': high, 'middling': middling});
        final people = await _rankPeople(
          keyword: ranks.keyword,
          semantic: ranks.semantic,
        );
        expect(
          _ids(people).firstWhere({'high', 'middling'}.contains),
          first,
          reason: '$high against $middling',
        );
      }
    });

    test('a person found by different authors on each path appears '
        'once', () async {
      final maria = _twoTerms('by-maria', about: 'alex', by: 'maria');
      final people = await _rankPeople(
        keyword: [maria],
        semantic: [
          _vector(_statement('by-dina', about: 'alex', by: 'dina'), 0.9),
          _vector(maria.statement, 0.75),
        ],
      );
      expect(_quotes(people), [('alex', 'by-maria')]);
    });

    test('the limit is applied after merging', () async {
      final ranks = _atRanks({
        'a-keyword': (1, null),
        'b-semantic': (null, 1),
        'c-both': (2, 2),
      });
      for (final (limit, expected) in [
        (1, ['c-both']),
        (2, ['c-both', 'a-keyword']),
      ]) {
        final people = await _rankPeople(
          keyword: ranks.keyword,
          semantic: ranks.semantic,
          k: 10,
          limit: limit,
        );
        expect(_ids(people), expected);
      }
    });

    test('people found by name, by keyword and by meaning only all '
        'appear', () async {
      final people = await _rankPeople(
        direct: ['named'],
        keyword: [_twoTerms('worded', about: 'a-worded')],
        semantic: [_vector(_statement('meant', about: 'b-meant'), 0.8)],
      );
      expect(_ids(people), ['named', 'a-worded', 'b-meant']);
      expect(_quotes(people), [
        ('named', null),
        ('a-worded', 'worded'),
        ('b-meant', 'meant'),
      ]);
      expect(
        people.map((p) => p.reason).toSet(),
        hasLength(3),
        reason: 'Identity, keyword and meaning are distinct explanations',
      );
    });
  });

  group('stable order', () {
    test('equal fused scores are ordered by ID', () async {
      for (final (worded, meant) in [('a', 'b'), ('b', 'a')]) {
        final people = await _rankPeople(
          keyword: [_twoTerms('worded', about: worded)],
          semantic: [_vector(_statement('meant', about: meant), 0.8)],
        );
        expect(_ids(people), ['a', 'b'], reason: 'keyword match is $worded');
      }
    });

    test('the order of the input changes neither results nor quotes', () async {
      final direct = ['named-1', 'named-2'];
      final keyword = [
        for (final about in ['a', 'b', 'c'])
          for (final author in ['x', 'y'])
            _twoTerms('$about-by-$author', about: about, by: author),
        _twoTerms('far', about: 'd', distance: 3),
      ];
      final semantic = [
        // c's two revisions are also keyword hits. Reuse those exact
        // revisions; d's semantic candidates really are other statements.
        for (final hit in keyword)
          if (hit.statement.subjectId == 'c')
            _vector(hit.statement, 0.8, mean: 0.1),
        for (final about in ['d', 'e', 'f'])
          for (final author in ['x', 'y'])
            _vector(
              _statement(
                '$about-by-$author',
                about: about,
                by: author,
                text: 'Restored our database',
              ),
              0.8,
              mean: 0.1,
            ),
      ];
      final hits = [
        for (final id in ['r1', 'r2', 'r3'])
          _contentHit(id, 'PostgreSQL backup', ['PostgreSQL', 'backup']),
      ];
      final vectors = [
        for (final id in ['r2', 'r3', 'r4']) _contentVector(id, 0.8),
      ];
      Future<List<Object?>> shown(List<T> Function<T>(List<T>) arrange) async {
        final content = (
          direct: <String>[],
          keyword: arrange(hits),
          semantic: arrange(vectors),
        );
        return _shown(
          await _rank(
            people: (
              direct: arrange(direct),
              keyword: arrange(keyword),
              semantic: arrange(semantic),
            ),
            requests: content,
            posts: content,
          ),
        );
      }

      final expected = await shown(<T>(items) => items);
      // Eight people, four Requests and four Posts.
      expect(expected, hasLength(16));
      for (var seed = 0; seed < 8; seed++) {
        final random = Random(seed);
        expect(
          await shown(<T>(items) => [...items]..shuffle(random)),
          expected,
          reason: 'shuffle $seed',
        );
      }
    });
  });

  group('explanation', () {
    test('keyword and semantic hits share public fields without scores, '
        'percentages or witness counts', () async {
      final content = (
        direct: <String>[],
        keyword: [
          _contentHit('a', 'PostgreSQL backup', ['PostgreSQL', 'backup']),
        ],
        semantic: [_contentVector('b', 0.8)],
      );
      final results = await _rank(
        people: (
          direct: const [],
          keyword: [_twoTerms('literal', about: 'a')],
          semantic: [
            _vector(
              _statement('related', about: 'b', text: 'Restored our database'),
              0.8,
            ),
          ],
        ),
        requests: content,
        posts: content,
      );
      for (final (group, hits) in [
        ('people', results.people),
        ('Requests', results.requests),
        ('Posts', results.posts),
      ]) {
        expect(_ids(hits), ['a', 'b'], reason: group);
        expect(
          hits.first.reason,
          isNot(equals(hits.last.reason)),
          reason: group,
        );
        final keywordFields = _publicFields(hits.first.raw);
        final semanticFields = _publicFields(hits.last.raw);
        expect(semanticFields, keywordFields, reason: group);
        _expectNoRankingMetrics(keywordFields);
        _expectNoRankingMetrics(semanticFields);
      }
      expect(_quotes(results.people), [('a', 'literal'), ('b', 'related')]);
      final keywordQuote = _publicFields(results.people.first.quote!.raw);
      final semanticQuote = _publicFields(results.people.last.quote!.raw);
      expect(semanticQuote, keywordQuote);
      _expectNoRankingMetrics(keywordQuote);
      _expectNoRankingMetrics(semanticQuote);
    });

    test('a whole-query match is quoted even when another statement is the '
        'better match by meaning', () async {
      final people = await _rankPeople(
        query: 'PostgreSQL',
        keyword: [
          for (final (id, about, author) in [
            ('first', 'a', 'x'),
            ('literal', 'b', 'maria'),
          ])
            _hit(
              _statement(id, about: about, by: author),
              ['PostgreSQL'],
              terms: 1,
              wholeQuery: true,
            ),
        ],
        semantic: [
          _vector(
            _statement(
              'meant',
              about: 'b',
              by: 'dina',
              text: 'Knows relational databases',
            ),
            0.9,
          ),
        ],
      );
      final match = people.singleWhere((p) => p.id == 'b');
      // The other person's only match was a literal whole-query hit.
      expect(match.reason, people.singleWhere((p) => p.id == 'a').reason);
      expect(match.quote?.statement.statementId, 'literal');
      expect(match.quote?.statement.authorId, 'maria');
      expect(match.quote?.statement.text, 'Knows PostgreSQL');
      expect(match.quote?.highlights, [(start: 6, end: 16, kind: 'exact')]);
    });

    for (final (keywordRank, semanticRank, source) in [
      (2, 1, 'semantic'),
      (1, 2, 'keyword'),
      (2, 2, 'keyword'),
    ]) {
      test('keyword rank $keywordRank and semantic rank $semanticRank quote '
          'the $source statement', () async {
        final ranks = _atRanks({'person': (keywordRank, semanticRank)});
        final people = await _rankPeople(
          keyword: ranks.keyword,
          semantic: ranks.semantic,
        );
        final match = people.singleWhere((p) => p.id == 'person');
        // Learn the path's reason from its isolated result rather than
        // assigning public names to the production reason values.
        final isolated = source == 'semantic'
            ? await _rankPeople(semantic: ranks.semantic)
            : await _rankPeople(keyword: ranks.keyword);
        expect(
          match.reason,
          isolated.singleWhere((p) => p.id == 'person').reason,
        );
        final winner = source == 'semantic'
            ? ranks.semantic
                  .singleWhere((s) => s.statement.subjectId == 'person')
                  .statement
            : ranks.keyword
                  .singleWhere((s) => s.statement.subjectId == 'person')
                  .statement;
        expect(match.quote?.statement.statementId, 'person-$source');
        expect(match.quote?.statement.authorId, winner.authorId);
        expect(match.quote?.statement.text, winner.text);
        expect(
          match.quote?.highlights,
          source == 'semantic'
              ? isEmpty
              : _spans(winner.text, ['PostgreSQL', 'backup']),
        );
      });
    }

    // Additional coverage of the design's 'highlight literal terms' rule:
    // the semantic winner here is itself a keyword hit, not a paraphrase.
    test('literal words stay highlighted in a statement that won by '
        'meaning', () async {
      final both = _twoTerms('both', about: 'b', distance: 2);
      final people = await _rankPeople(
        keyword: [
          _twoTerms('closer', about: 'a'),
          both,
        ],
        semantic: [_vector(both.statement, 0.9)],
      );
      final match = people.singleWhere((p) => p.id == 'b');
      final meaningOnly = await _rankPeople(
        semantic: [_vector(both.statement, 0.9)],
      );
      expect(match.reason, meaningOnly.single.reason);
      expect(match.quote?.statement.statementId, 'both');
      expect(match.quote?.highlights, both.highlights);
    });

    test('a keyword quote keeps the original text and its UTF-16 '
        'highlights', () async {
      const text = '  😀 PostgreSQL, cafe\u0301 BACKUPS…  ';
      final people = await _rankPeople(
        keyword: [
          _hit(
            _statement('original', about: 'b', by: 'maria', text: text),
            ['PostgreSQL'],
            inflected: ['BACKUPS'],
          ),
        ],
      );
      final quote = people.single.quote;
      expect(quote?.statement.authorId, 'maria');
      expect(quote?.statement.text.codeUnits, text.codeUnits);
      expect(quote?.highlights, [
        (start: 5, end: 15, kind: 'exact'),
        (start: 23, end: 30, kind: 'inflected'),
      ]);
    });

    test('a person found only by name has no quote', () async {
      final person = (await _rankPeople(direct: ['named'])).single;
      expect(person.id, 'named');
      expect(person.reason, isNotNull);
      expect(person.quote, isNull);
    });

    test('a person found by name is quoted when a statement matches '
        'too', () async {
      final people = await _rankPeople(
        query: 'PostgreSQL',
        direct: ['named'],
        keyword: [
          _hit(
            _statement('literal', about: 'named'),
            ['PostgreSQL'],
            terms: 1,
            wholeQuery: true,
          ),
        ],
      );
      expect(_quotes(people), [('named', 'literal')]);
    });
  });

  group('without a hidden author', () {
    for (final (mode, worded, meant) in [
      ('keyword', true, false),
      ('semantic', false, true),
      ('combined', true, true),
    ]) {
      test(
        'a $mode search ranks, quotes and counts only what is left',
        () async {
          final byA = _twoTerms('A-about-B', about: 'B', by: 'A');
          final byE = _twoTerms('F-about-E', about: 'E', by: 'F', distance: 1);
          final byD = _twoTerms('D-about-B', about: 'B', by: 'D', distance: 2);
          final similarities = {byA: 0.9, byE: 0.8, byD: 0.75};

          Future<RankedGroups> search(List<StatementSearchHit> eligible) =>
              _rank(
                people: (
                  direct: const [],
                  keyword: worded ? eligible : const [],
                  semantic: [
                    if (meant)
                      for (final hit in eligible)
                        _vector(hit.statement, similarities[hit]!),
                  ],
                ),
              );
          // The caller supplies only authorized evidence. Compare a fresh
          // population with a second search after losing access to A.
          final neverHadA = _shown(await search([byD, byE]));
          final all = [byA, byD, byE];
          Future<RankedGroups> excluding(Set<String> authors) => search([
            for (final hit in all)
              if (!authors.contains(hit.statement.authorId)) hit,
          ]);
          final full = await excluding({});
          expect(full.people, hasLength(2));
          expect(_quotes(full.people), [
            ('B', 'A-about-B'),
            ('E', 'F-about-E'),
          ]);
          expect(full.people.first.quote?.statement.authorId, 'A');
          final remaining = await excluding({'A'});
          expect(remaining.people, hasLength(2));
          expect(_quotes(remaining.people), [
            ('E', 'F-about-E'),
            ('B', 'D-about-B'),
          ]);
          expect(remaining.people.last.quote?.statement.authorId, 'D');
          expect(_shown(remaining), neverHadA);
          final neither = await excluding({'A', 'D'});
          expect(neither.people, hasLength(1));
          expect(_ids(neither.people), isNot(contains('B')));
          expect(_quotes(neither.people), [('E', 'F-about-E')]);
          expect(neither.people.single.quote?.statement.authorId, 'F');
          expect(_shown(neither), _shown(await search([byE])));
        },
      );
    }
  });

  group('query encoder', () {
    Future<List<double>> fakeVector(String query) async {
      final result = await encodeFixture(EncoderFixture.deterministic, query);
      expect(
        result.vector,
        isNotNull,
        reason: 'The fake must encode the query',
      );
      return result.vector!;
    }

    test('the fake returns the same unit-length vector for the same '
        'text', () async {
      for (final text in [_query, 'ремонт велосипеда', '😀', 'C', 'C++']) {
        final vector = await fakeVector(text);
        expect(await fakeVector(text), vector, reason: text);
        expect(
          sqrt(vector.fold<double>(0, (sum, x) => sum + x * x)),
          closeTo(1, 1e-6),
          reason: text,
        );
      }
    });

    test('unavailability is a typed outcome that leaves every direct and '
        'keyword match in order', () async {
      final hits = [
        _twoTerms('far', about: 'a', distance: 2),
        _twoTerms('close', about: 'b'),
        _twoTerms('middle', about: 'c', distance: 1),
      ];
      final outcome = await encodeFixture(EncoderFixture.unavailable, _query);
      final vector = outcome.vector;
      expect(vector, isNull, reason: 'Expected a typed unavailable outcome');
      final people = await _rankPeople(
        queryVector: vector,
        direct: ['z-named'],
        keyword: hits,
        // Stored passages cannot be compared without a query vector.
        semantic: [_vector(hits.first.statement, 0.9)],
      );
      expect(_quotes(people), [
        ('z-named', null),
        ('b', 'close'),
        ('c', 'middle'),
        ('a', 'far'),
      ]);
    });

    test('losing the last eligible passage yields an empty search, not an '
        'unavailable encoder', () async {
      const query = 'restore an archive';
      final encoded = await encodeFixture(EncoderFixture.deterministic, query);
      final unavailable = await encodeFixture(
        EncoderFixture.unavailable,
        query,
      );
      expect(encoded.status, isNot(equals(unavailable.status)));
      expect(unavailable.vector, isNull);
      expect(encoded.vector, isNotNull);
      final passages = [
        (
          statement: _statement(
            'archive',
            about: 'alex',
            text: 'Recovered our data',
          ),
          vector: encoded.vector!,
          mean: 0.0,
        ),
      ];
      Future<List<RankedHitView>> search(Set<String> eligible) => _rankPeople(
        query: query,
        queryVector: encoded.vector,
        semantic: [
          for (final hit in passages)
            if (eligible.contains(hit.statement.subjectId)) hit,
        ],
      );
      expect(_quotes(await search({'alex'})), [('alex', 'archive')]);
      expect(await search({'someone-else'}), isEmpty);
    });

    test('a statement without an embedding is still found by its '
        'words', () async {
      final queryVector = await fakeVector(_query);
      final newHit = _twoTerms('new', about: 'b', by: 'maria');
      final people = await _rankPeople(
        queryVector: queryVector,
        keyword: [newHit],
        semantic: [
          (
            statement: _statement('embedded', about: 'a'),
            vector: queryVector,
            mean: 0.1,
          ),
        ],
      );
      expect(_quotes(people), [('a', 'embedded'), ('b', 'new')]);
      final keywordOnly = await _rankPeople(keyword: [newHit]);
      expect(people.last.reason, keywordOnly.single.reason);
      expect(people.last.reason, isNot(equals(people.first.reason)));
    });
  });
}
