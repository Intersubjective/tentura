@Tags(['pg'])
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import '../support/disposable_pg_target.dart';

const _technical = 'C, C++, C# and .NET';
const _compound = 'Fietsreparatie in Utrecht';
const _mixedQuery = 'настройка PostgreSQL';
const _mixedText = 'Помог с настройкой PostgreSQL';
const _dutchQuery = 'hulp met PostgreSQL';
const _fullText = 'Alex gaf hulp met PostgreSQL';
const _partialText = 'Maria kent PostgreSQL';

// A highlight includes the actual slice a Dart client would render, not a
// snippet reconstructed from a folded word or from a dictionary lexeme.
typedef _Highlight = (int, int, String, String);

void main() {
  late Connection db;
  setUpAll(() async {
    final session = await setUpDisposablePgWriter(
      target: DisposablePgTarget.fromNamedEnvironment(
        envVarName: 'TENTURA_STATEMENT_TOKENS_TEST_DB',
        defaultNamePrefix: 'tentura_test_statement_tokens',
      ),
    );
    addTearDown(() => tearDownDisposablePgWriter(session: session));
    db = session.writer;
  });

  Future<void> check(
    String query,
    String text,
    List<_Highlight> expected, {
    int? matched,
    int? total = 1,
  }) async {
    final result = (await _matches(db, query, [text])).single;
    final reason = 'query "$query" in "$text"';
    expect(result['matched_terms'], matched ?? expected.length, reason: reason);
    if (total != null) expect(result['total_terms'], total, reason: reason);
    final highlights = result['highlights']! as List<Object?>;
    expect(
      highlights.map((item) {
        final hit = item! as Map<String, Object?>;
        final start = hit['start']! as int;
        final end = hit['end']! as int;
        return (start, end, text.substring(start, end), hit['kind']);
      }),
      expected,
      reason: reason,
    );
  }

  group('Ordered exact tokens', () {
    test('keeps technical punctuation and drops separating commas', () async {
      expect(await _spans(db, _technical), [
        ('c', 0, 1, 'C'),
        ('c++', 3, 6, 'C++'),
        ('c#', 8, 10, 'C#'),
        ('and', 11, 14, 'and'),
        ('.net', 15, 19, '.NET'),
      ]);
    });

    test('drops sentence stops but keeps the leading dot of .NET', () async {
      expect(await _spans(db, 'I use Go. Also .NET.'), [
        ('i', 0, 1, 'I'),
        ('use', 2, 5, 'use'),
        ('go', 6, 8, 'Go'),
        ('also', 10, 14, 'Also'),
        ('.net', 15, 19, '.NET'),
      ]);
    });

    test('composes combining marks without stripping accents', () async {
      expect(await _spans(db, 'cafe cafe\u0301 CAFÉ'), [
        ('cafe', 0, 4, 'cafe'),
        ('café', 5, 10, 'cafe\u0301'),
        ('café', 11, 15, 'CAFÉ'),
      ]);
    });
  });

  group('Whole technical terms', () {
    for (final (query, start, end, original) in [
      ('C', 0, 1, 'C'),
      ('c++', 3, 6, 'C++'),
      ('c#', 8, 10, 'C#'),
      ('.net', 15, 19, '.NET'),
    ]) {
      test('$original only highlights its own spelling', () async {
        await check(query, _technical, [(start, end, original, 'exact')]);
      });
    }

    test('dictionary variants preserve technical distinctions', () async {
      // Feed whole identifiers to the dictionaries, not the default parser
      // which discards their punctuation before the dictionaries run.
      final reference = await db.execute('''
SELECT (ts_lexize('dutch_stem', word))[1],
       (ts_lexize('english_stem', word))[1],
       (ts_lexize('russian_stem', word))[1]
FROM unnest(ARRAY['c', 'c++', 'c#', '.net']) WITH ORDINALITY AS t(word, n)
ORDER BY n
''');
      const terms = ['c', 'c++', 'c#', '.net'];
      expect(reference.map((row) => row.toList()), [
        for (final term in terms) [term, term, term],
      ]);
      final tokens = await _tokens(db, _technical);
      expect(tokens.map((t) => t['term']), ['c', 'c++', 'c#', 'and', '.net']);
      final identifiers = [tokens[0], tokens[1], tokens[2], tokens[4]];
      for (final (i, term) in terms.indexed) {
        final token = identifiers[i];
        expect(token['dutch'], reference[i][0], reason: 'Dutch $term');
        expect(token['english'], reference[i][1], reason: 'English $term');
        // Russian is for Cyrillic. If a Latin identifier is carried through
        // that channel as well, it must not alias a bare letter or word.
        expect(
          token['russian'],
          anyOf(isNull, equals(reference[i][2])),
          reason: 'Russian $term',
        );
      }
      await check('c c++ c# .net', _technical, [
        (0, 1, 'C', 'exact'),
        (3, 6, 'C++', 'exact'),
        (8, 10, 'C#', 'exact'),
        (15, 19, '.NET', 'exact'),
      ], total: 4);
    });

    test('net does not match .NET through a dictionary', () async {
      await check('net', _technical, []);
    });

    test('C does not match C++ or C# through a dictionary', () async {
      await check('C', 'C++ and C#', []);
    });

    test('Go matches a short word but not part of Google or Django', () async {
      await check('go', 'I write Go', [(8, 10, 'Go', 'exact')]);
      await check('go', 'Google and Django', []);
    });
  });

  group('Original UTF-16 highlights', () {
    test('a surrogate pair occupies two positions before Go', () async {
      await check('go', '😀 Go', [(3, 5, 'Go', 'exact')]);
    });

    test('decomposed accents keep their full span and later offsets', () async {
      const text = 'cafe\u0301 Go';
      await check('café', text, [(0, 5, 'cafe\u0301', 'exact')]);
      await check('go', text, [(6, 8, 'Go', 'exact')]);
    });

    test('a decomposed query matches composed original spelling', () async {
      await check('cafe\u0301', 'café', [(0, 4, 'café', 'exact')]);
    });

    for (final (query, text) in [('cafe', 'café'), ('café', 'cafe')]) {
      test('$query matches $text only as a Dutch inflection', () async {
        // The Dutch dictionary shares a stem; exact spelling still differs.
        final stems = await db.execute(
          Sql.named('''
SELECT (ts_lexize('dutch_stem', @query::text))[1],
       (ts_lexize('dutch_stem', @body::text))[1]
'''),
          parameters: {'query': query, 'body': text},
        );
        expect(stems.single.toList(), ['caf', 'caf']);
        await check(query, text, [(0, 4, text, 'inflected')]);
        await check(query, query, [(0, 4, query, 'exact')]);
      });
    }

    test('accented and plain spellings count as two exact terms', () async {
      await check('cafe café', 'cafe café', [
        (0, 4, 'cafe', 'exact'),
        (5, 9, 'café', 'exact'),
      ], total: 2);
    });

    test('accents are not stripped when neither dictionary agrees', () async {
      await check('cafe', 'cafè', []);
      await check('cafè', 'cafe', []);
    });
  });

  group('PostgreSQL word forms', () {
    test('token variants agree with the stock language dictionaries', () async {
      const words = 'fiets fietsen fietsreparatie running велосипедов';
      final reference = await db.execute('''
SELECT (tsvector_to_array(to_tsvector(config::regconfig, word)))[1]
FROM (VALUES (1, 'dutch', 'fiets'), (2, 'dutch', 'fietsen'),
             (3, 'dutch', 'fietsreparatie'), (4, 'english', 'running'),
             (5, 'russian', 'велосипедов')) AS sample(n, config, word)
ORDER BY n
''');
      final stems = reference.map((row) => row.single).toList();
      expect(stems, ['fiet', 'fiets', 'fietsreparatie', 'run', 'велосипед']);
      final tokens = await _tokens(db, words);
      expect(tokens.map((t) => t['term']), words.split(' '));
      expect([
        tokens[0]['dutch'],
        tokens[1]['dutch'],
        tokens[2]['dutch'],
        tokens[3]['english'],
        tokens[4]['russian'],
      ], stems);
    });

    test('a spelling cannot match a stem directly', () async {
      await check('fiets', 'fietsen', []);
    });

    test('Dutch stems cannot match English stems', () async {
      final stems = await db.execute('''
SELECT (ts_lexize('dutch_stem', 'testing'))[1],
       (ts_lexize('dutch_stem', 'testen'))[1],
       (ts_lexize('english_stem', 'testing'))[1],
       (ts_lexize('english_stem', 'testen'))[1]
''');
      // Only English 'testing' and Dutch 'testen' share a lexeme.
      expect(stems.single.toList(), ['testing', 'test', 'test', 'testen']);
      await check('testing', 'testen', []);
    });

    for (final (language, query, text, start, end, original) in [
      ('Dutch', 'boek', 'Zij leent boeken', 10, 16, 'boeken'),
      ('English', 'running', 'Maria can run', 10, 13, 'run'),
      ('Russian', 'велосипед', 'Ремонт велосипедов', 7, 18, 'велосипедов'),
    ]) {
      test('$language inflection highlights the original word', () async {
        await check(query, text, [(start, end, original, 'inflected')]);
      });
    }

    test('a Dutch compound matches only as a whole word', () async {
      await check('fietsreparatie', _compound, [
        (0, 14, 'Fietsreparatie', 'exact'),
      ]);
      await check('fiets', _compound, []);
      await check('reparatie', _compound, []);
      await check('fiets repareren', _compound, [], total: 2);
    });

    test('mixed Cyrillic and Latin terms match in one query', () async {
      await check(_mixedQuery, _mixedText, [
        (8, 18, 'настройкой', 'inflected'),
        (19, 29, 'PostgreSQL', 'exact'),
      ], total: 2);
    });

    test('Greek uses case-folded literal matching', () async {
      await check('αθήνα', 'Αθήνα', [(0, 5, 'Αθήνα', 'exact')]);
    });
  });

  group('Distinct term coverage', () {
    test(
      'repeats and parallel dictionaries give one credit but two spans',
      () async {
        const text = 'PostgreSQL PostgreSQL';
        await check('PostgreSQL postgresql', text, [
          (0, 10, 'PostgreSQL', 'exact'),
          (11, 21, 'PostgreSQL', 'exact'),
        ], matched: 1);
        final tokens = await _tokens(db, text);
        expect(tokens.map((t) => (t['dutch'], t['english'])), [
          ('postgresql', 'postgresql'),
          ('postgresql', 'postgresql'),
        ]);
      },
    );

    test('an exact Dutch stop word counts towards full coverage', () async {
      await check(_dutchQuery, _fullText, [
        (9, 13, 'hulp', 'exact'),
        (14, 17, 'met', 'exact'),
        (18, 28, 'PostgreSQL', 'exact'),
      ], total: 3);
    });

    test('a partial match keeps the full distinct query denominator', () async {
      await check(_dutchQuery, _partialText, [
        (11, 21, 'PostgreSQL', 'exact'),
      ], total: 3);
    });
  });

  group('Literal query input', () {
    for (final query in [
      '%',
      '_',
      'Post%',
      'Postgre_QL',
      'Post:*',
      '!Go',
      '&',
      '<->',
      '!',
      '|',
      "' | \\",
    ]) {
      test('"$query" is not a pattern or search operator', () async {
        await check(query, 'PostgreSQL', [], total: null);
      });
    }
    test('empty and whitespace-only queries cover no terms', () async {
      await check('', 'PostgreSQL', [], total: 0);
      await check(' \t\n', 'PostgreSQL', [], total: 0);
    });
  });

  group('Independent document analysis', () {
    for (final (query, text, other) in [
      (_mixedQuery, _mixedText, 'настройка настройкой PostgreSQL'),
      ('boek', 'Zij leent boeken', 'boek boeken'),
      ('fietsreparatie', _compound, 'fietsreparatie fiets repareren'),
      (_dutchQuery, _fullText, 'hulp met PostgreSQL'),
      (_dutchQuery, _partialText, _fullText),
    ]) {
      test(
        'session defaults and neighbouring texts do not change "$text"',
        () async {
          addTearDown(() => db.execute('RESET default_text_search_config'));
          final baseline = (await _matches(db, query, [text])).single;
          expect(baseline['matched_terms'], greaterThan(0));
          expect(baseline['highlights'], isNotEmpty);
          expect(baseline['terms'], isNotEmpty);
          expect(baseline['query_terms'], isNotEmpty);
          for (final config in ['dutch', 'english', 'russian', 'simple']) {
            await db.execute(
              "SET default_text_search_config = 'pg_catalog.$config'",
            );
            final alone = await _matches(db, query, [text]);
            final batch = await _matches(db, query, [
              other,
              text,
              '$other $other',
            ]);
            expect(alone.single, baseline, reason: '$config alone');
            expect(batch[1], baseline, reason: '$config in batch');
          }
        },
      );
    }
  });
}

// The two internal SQL entry points consume bound text, not search syntax.
// Exercise the migrated database directly; no test-side tokenizer or matcher.
Future<List<Map<String, Object?>>> _tokens(Connection db, String text) async {
  final rows = await db.execute(
    Sql.named('''
SELECT term, start_utf16, end_utf16, dutch, english, russian
FROM public.statement_search_tokens(@body::text)
'''),
    parameters: {'body': text},
  );
  return rows.map((row) => row.toColumnMap()).toList();
}

Future<List<(String, int, int, String)>> _spans(
  Connection db,
  String text,
) async {
  final tokens = await _tokens(db, text);
  return tokens.map((token) {
    final start = token['start_utf16']! as int;
    final end = token['end_utf16']! as int;
    return (token['term']! as String, start, end, text.substring(start, end));
  }).toList();
}

Future<List<Map<String, Object?>>> _matches(
  Connection db,
  String query,
  List<String> documents,
) async {
  final rows = await db.execute(
    Sql.named('''
SELECT d.n, m.matched_terms, m.total_terms, m.highlights,
       ARRAY(SELECT term FROM public.statement_search_tokens(@query::text)) AS query_terms,
       ARRAY(SELECT term FROM public.statement_search_tokens(d.body)) AS terms
FROM unnest(@documents::text[]) WITH ORDINALITY AS d(body, n)
CROSS JOIN LATERAL public.statement_search_match(@query::text, d.body) AS m
ORDER BY d.n
'''),
    parameters: {
      'query': query,
      'documents': TypedValue(Type.textArray, documents),
    },
  );
  expect(rows.map((r) => r.first), [
    for (var i = 1; i <= documents.length; i++) i,
  ]);
  return rows.map((row) => row.toColumnMap()..remove('n')).toList();
}
