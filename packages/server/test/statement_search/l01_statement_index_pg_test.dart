// Only _read is late-bound, so a missing discovery read does not prevent
// the independent PostgreSQL storage and upgrade probes from running.
// ignore_for_file: avoid_dynamic_calls
@Tags(['pg', 'multi-connection', 'repo-files'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:drift/drift.dart'
    show QueryExecutor, QueryInterceptor, driftRuntimeOptions;
import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:postgres/postgres.dart' show Connection;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/data/database/migration/_migrations.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/data/repository/attention_dispatch_repository.dart';
import 'package:tentura_server/data/repository/beacon_hierarchy_outbox_repository.dart';
import 'package:tentura_server/data/repository/mutating_unit_of_work.dart';
import 'package:tentura_server/data/repository/person_visibility_repository.dart';
import 'package:tentura_server/data/repository/statement_repository.dart';
import 'package:tentura_server/domain/port/complaint_repository_port.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';
import 'package:tentura_server/domain/port/statement_moderation_port.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';
import 'package:tentura_server/domain/use_case/beacon_lifecycle_effects_case.dart';
import 'package:tentura_server/domain/use_case/statement_authoring_case.dart';
import 'package:tentura_server/domain/use_case/statement_review_case.dart';
import 'package:tentura_server/domain/use_case/transactional_attention_case.dart';
import 'package:tentura_server/env.dart';

import '../support/deny_direct_grants.dart';
import '../support/disposable_pg_target.dart';
import '../support/log_capture.dart';
import '../support/session_database_di_harness.dart';
import '../support/statement_visibility_fixture.dart';
import '../support/user_erasure_test_stack.dart';
import 'd01_storage_pg_test.dart'
    show
        legacyLabelTable,
        publicTableNames,
        seedLegacyLabel,
        statementTableSchema;

const _exact = 'exact';
const _inflected = 'inflected';

const _technical = 'C, C++, C# and .NET';
const _twoLanguages = 'C++ and C#';
const _go = 'I write Go';
const _notGo = 'Google and Django';
const _postgres = 'PostgreSQL';

const _compound = 'Fietsreparatie in Utrecht';
const _mixedQuery = 'настройка PostgreSQL';
const _mixedText = 'Помог с настройкой PostgreSQL';
const _dutchQuery = 'hulp met PostgreSQL';
const _dutchText = 'Alex gaf hulp met PostgreSQL';
const _partialText = 'Maria kent PostgreSQL';

const _textSearchConfigs = ['dutch', 'english', 'russian', 'simple'];

/// Start and end in UTF-16 units, the original text between them, and kind.
typedef _Span = (int, int, String, String);

typedef _Hit = Map<String, Object?>;

final class _RolledBack implements Exception {
  const _RolledBack();
}

typedef _DiscoveryRead =
    Future<Iterable<Object?>> Function({
      required String viewerId,
      required String context,
      required String query,
    });

/// Contract to implement: PersonVisibilityRepository.searchStatements takes
/// the named arguments in [_DiscoveryRead] and returns one hit per revision.
/// Each hit exposes `statement` (the discovery port's VisibleStatementRevision),
/// `matchedTerms` and `totalTerms` (integers), `exactPhrase` (bool), and
/// `highlights` (a list of spans with integer `start` and `end` and string
/// `kind`, 'exact' or 'inflected', as in public.statement_search_match).
/// Only this adapter is late-bound: discoverStatements currently requires
/// preselected revision IDs and cannot search by query.
Future<List<_Hit>> _read(TenturaDb db, String viewer, String query) async {
  final dynamic discovery = PersonVisibilityRepository(db);
  final _DiscoveryRead search;
  try {
    search = discovery.searchStatements as _DiscoveryRead;
    // Only diagnose a missing tear-off. Errors from the actual read must
    // propagate unchanged, so the invocation stays outside this guard.
    // ignore: avoid_catching_errors
  } on NoSuchMethodError {
    fail(
      'Statement discovery cannot yet retrieve approved revisions by query.',
    );
  }
  final rows = await search(
    viewerId: viewer,
    context: kConstellationContext,
    query: query,
  );
  return rows.map((dynamic row) {
    final statement = row.statement as VisibleStatementRevision;
    final highlights = row.highlights as List<Object?>;
    return <String, Object?>{
      'statementId': statement.statementId,
      'revisionId': statement.revisionId,
      'authorId': statement.authorId,
      'subjectId': statement.subjectId,
      'text': statement.text,
      'matchedTerms': row.matchedTerms as int,
      'totalTerms': row.totalTerms as int,
      'exactPhrase': row.exactPhrase as bool,
      'highlights': highlights.map((dynamic span) {
        final start = span.start as int;
        final end = span.end as int;
        final kind = span.kind as String;
        return (start, end, statement.text.substring(start, end), kind);
      }).toList(),
    };
  }).toList();
}

Future<int> _backend(TenturaDb db) async =>
    (await db.customSelect('SELECT pg_backend_pid() AS pid').getSingle())
        .read<int>('pid');

Future<void> _expectConfig(TenturaDb db, String config) async {
  final setting = await db
      .customSelect('SHOW default_text_search_config')
      .getSingle();
  expect(
    setting.read<String>('default_text_search_config'),
    'pg_catalog.$config',
  );
}

Future<List<_Hit>> _search(
  TenturaDb database,
  String query, {
  String viewer = c,
  String? textSearchConfig,
  int? writerPid,
}) => database.withConnectionScope(() async {
  if (writerPid != null) {
    expect(
      await _backend(database),
      isNot(writerPid),
      reason:
          'reader must see a committed change from a different PostgreSQL backend',
    );
  }
  if (textSearchConfig == null) return _read(database, viewer, query);
  await database.customStatement(
    "SET default_text_search_config = 'pg_catalog.$textSearchConfig'",
  );
  try {
    await _expectConfig(database, textSearchConfig);
    return await _read(database, viewer, query);
  } finally {
    await database.customStatement('RESET default_text_search_config');
  }
}, actorUserId: viewer);

/// Only reciprocal explicit trust here. The score path has its own MR suite.
Future<void> _withoutMeritRank(Connection pg) async {
  await pg.execute('DROP EXTENSION IF EXISTS pgmer2 CASCADE');
  await pg.execute(
    'DROP FUNCTION IF EXISTS public.mr_mutual_scores(text, text)',
  );
}

// Find the first migration adding derived statement storage after subject
// removal shipped. Diff the *catalogues* across just that migration: neither
// an unrelated pre-existing GIN nor the spelling of a new table matters.
({String before, String through}) _storageUpgrade() {
  final registry = migrationsForTesting;
  final removal = registry.indexWhere(
    (m) => m.statements.any(
      (sql) => sql.contains('statement_decision') && sql.contains('removed_at'),
    ),
  );
  expect(removal, isNonNegative);
  final create = RegExp(r'\bcreate\s+table\b', caseSensitive: false);
  final sources = RegExp(
    r'\b(statement_revision|attributed_statement|statement_decision|statement_search_tokens)\b',
    caseSensitive: false,
  );
  final index = registry.indexWhere(
    (m) =>
        m.statements.any(create.hasMatch) && m.statements.any(sources.hasMatch),
    removal + 1,
  );
  // Before the feature lands, upgrade from head. The catalogue assertions
  // below then report missing storage, not a nonexistent migration version.
  final head = registry.last.version;
  return index < 0
      ? (before: head, through: head)
      : (before: registry[index - 1].version, through: registry[index].version);
}

Future<StatementVisibilityFixture> _beforeUpgrade(String suffix) async {
  final session = await setUpDisposablePgWriter(
    target: DisposablePgTarget.fromNamedEnvironment(
      envVarName: 'TENTURA_STATEMENT_INDEX_${suffix.toUpperCase()}_TEST_DB',
      defaultNamePrefix: 'tentura_test_statement_index_$suffix',
    ),
    lastInclusiveVersion: _storageUpgrade().before,
  );
  final old = StatementVisibilityFixture(session);
  addTearDown(
    () => tearDownDisposablePgWriter(session: session, drift: old.db),
  );
  await old.insertUsers(actors);
  for (final (left, right) in requiredPairs) {
    await old.trust(left, right);
  }
  return old;
}

Future<Set<String>> _gin(Connection pg) async => {
  for (final row in await pg.execute('''
SELECT i.relname::text FROM pg_index x
JOIN pg_class i ON i.oid = x.indexrelid
JOIN pg_am m ON m.oid = i.relam
WHERE m.amname = 'gin' AND i.relnamespace = 'public'::regnamespace
'''))
    row.single! as String,
};

void main() {
  late StatementVisibilityFixture f;
  late StatementVisibilityFixture legacy;
  late StatementVisibilityFixture old;
  late List<String> added;
  late Set<String> addedGin;
  late StatementAuthoringCase author;
  late StatementReviewCase review;
  late int writerPid;
  Future<T> write<T>(Future<T> Function() change) {
    final db = getIt<TenturaDb>();
    // The cases' nested units of work retain this lease. Return only after
    // the case commits, then check the reader's actual server connection.
    return db.withConnectionScope(() async {
      writerPid = await _backend(db);
      return change();
    });
  }

  var keys = 0;
  String key() => 'key-${++keys}';

  setUpAll(() async {
    final previous = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    addTearDown(
      () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = previous,
    );
    final session = await setUpDisposablePgWriter(
      target: DisposablePgTarget.fromNamedEnvironment(
        envVarName: 'TENTURA_STATEMENT_INDEX_TEST_DB',
        defaultNamePrefix: 'tentura_test_statement_index',
        useDevBindings: true,
      ),
    );
    f = StatementVisibilityFixture(session);
    addTearDown(
      () => tearDownDisposablePgWriter(session: session, drift: f.db),
    );
    await _withoutMeritRank(f.pg);
    addTearDown(() async {
      getIt.skipDoubleRegistration = false;
      await getIt.reset();
    });
    await configureSessionDatabaseTestGraph(session.target.databaseEnv);
    addTearDown(getIt<TenturaDb>().close);
    author = getIt<StatementAuthoringCase>();
    review = getIt<StatementReviewCase>();

    old = await _beforeUpgrade('upgrade');
    legacy = await _beforeUpgrade('legacy');
    final pg = legacy.pg;
    await pg.execute('''
INSERT INTO public.beacon (id, user_id, title, description, published_at)
VALUES ('Bstatement001', '$a', 'Old request', '', now())
''');
    await seedLegacyLabel(
      pg,
      subject: b,
      observer: a,
      request: 'Bstatement001',
    );
    final before = await publicTableNames(pg);
    final gin = await _gin(pg);
    await migrateDbSchemaThrough(pg, _storageUpgrade().through);
    added = (await publicTableNames(pg)).difference(before).toList()..sort();
    addedGin = (await _gin(pg)).difference(gin);
    // Prove the label survived index installation before retirement at head.
    expect(
      (await pg.execute(
        "SELECT * FROM public.$legacyLabelTable WHERE subject_user_id = '$b'",
      )).single,
      contains('plumbing'),
    );
    await migrateDbSchema(pg);
    await _withoutMeritRank(pg);
  });

  setUp(() async {
    await f.reset();
    writerPid =
        (await f.pg.execute('SELECT pg_backend_pid()')).single.single! as int;
    for (final (left, right) in requiredPairs) {
      await f.trust(left, right);
    }
  });

  Future<List<_Hit>> search(String query, {String viewer = c}) =>
      _search(f.db, query, viewer: viewer, writerPid: writerPid);

  /// Submitted long enough ago that the author may already edit it. Several
  /// statements in one test are not an exercise of the submission allowance.
  Future<StatementReceipt> submit(
    String text, {
    String from = a,
    String about = b,
  }) async {
    final receipt = await withClock(
      Clock.fixed(
        DateTime.timestamp().subtract(const Duration(seconds: 2)),
      ),
      () => write(
        () => author.submit(
          authorId: from,
          subjectId: about,
          text: text,
          submissionKey: key(),
        ),
      ),
    );
    await f.pg.execute('DELETE FROM public.statement_reservation');
    return receipt;
  }

  Future<void> decide(
    StatementReceipt receipt, [
    StatementOutcome outcome = StatementOutcome.approved,
  ]) => write(
    () => review.decide(
      subjectId: receipt.subjectId,
      revisionId: receipt.revisionId,
      outcome: outcome,
    ),
  );

  Future<StatementReceipt> approved(
    String text, {
    String from = a,
    String about = b,
  }) async {
    final receipt = await submit(text, from: from, about: about);
    await decide(receipt);
    return receipt;
  }

  Future<StatementReceipt> selfDescription(
    String text, [
    StatementReceipt? previous,
  ]) => write(
    () => author.publish(
      authorId: b,
      subjectId: b,
      text: text,
      submissionKey: key(),
      statementId: previous?.statementId,
      baseRevisionId: previous?.revisionId,
    ),
  );

  // Exercise invalidation of legacy published revisions at the storage layer.
  // New author commands no longer allow replacing an approval.
  Future<StatementReceipt> edit(StatementReceipt base, String text) => write(
    () async {
      final store = getIt<StatementRepositoryPort>();
      final ids = await store.revise(
        authorId: a,
        statementId: base.statementId,
        text: text,
        submissionKey: key(),
      );
      return store.readReceipt(ids.revisionId);
    },
  );

  Future<void> withdraw(StatementReceipt receipt) => write(
    () => author.withdraw(authorId: a, statementId: receipt.statementId),
  );

  Future<void> remove(StatementReceipt receipt) =>
      write(() => review.remove(subjectId: b, revisionId: receipt.revisionId));

  /// Exactly these statements, each once, with exactly these highlights.
  Future<void> expectHits(
    String query,
    Map<StatementReceipt, List<_Span>> expected, {
    String viewer = c,
  }) async {
    final hits = await search(query, viewer: viewer);
    final reason = 'query "$query"';
    expect(
      {for (final hit in hits) hit['statementId']: hit['highlights']},
      {for (final e in expected.entries) e.key.statementId: e.value},
      reason: reason,
    );
    expect(hits, hasLength(expected.length), reason: reason);
  }

  Future<void> expectRevisions(
    String query,
    List<StatementReceipt> expected, {
    String viewer = c,
  }) async => expect(
    (await search(query, viewer: viewer)).map((hit) => hit['revisionId']),
    unorderedEquals([for (final receipt in expected) receipt.revisionId]),
    reason: 'query "$query" as ${label(viewer)}',
  );

  Future<_Hit> onlyHit(String query) async => (await search(query)).single;

  group('private lexical storage', () {
    void expectStorage() => expect(
      added,
      isNotEmpty,
      reason: 'No derived storage for searchable statement revisions was added',
    );

    test(
      'fresh and upgraded records have identical schema and match Drift',
      () async {
        expectStorage();
        final drift = {for (final t in f.db.allTables) t.actualTableName: t};
        final fresh = await publicTableNames(f.pg);
        expect(fresh, containsAll(added));
        for (final table in added) {
          final schema = await statementTableSchema(f.pg, table);
          expect(
            await statementTableSchema(legacy.pg, table),
            schema,
            reason: table,
          );
          expect(drift, contains(table));
          expect(
            drift[table]!.$columns.map((col) => col.name),
            unorderedEquals([
              for (final row in schema)
                if (row.first == 'column') row[1],
            ]),
            reason: table,
          );
        }
      },
    );

    test('neither direct grants nor Hasura expose any new table', () async {
      expectStorage();
      await expectNoDirectGrants(f.pg, added);
      await expectNoDirectGrants(legacy.pg, added);
    });

    test(
      'upgrading accounts with only a legacy label creates no statements or lexical rows',
      () async {
        final pg = legacy.pg;
        expect(await publicTableNames(pg), isNot(contains(legacyLabelTable)));
        expectStorage();
        for (final table in [
          'attributed_statement',
          'statement_revision',
          ...added,
        ]) {
          expect(
            await pg.execute('SELECT 1 FROM public."$table" LIMIT 1'),
            isEmpty,
            reason: table,
          );
        }
      },
    );

    test('a visible legacy label is not a searchable statement', () async {
      expect(await _search(legacy.db, 'plumbing'), isEmpty);
      // A real approval of the same term must be discoverable, and must be
      // the only result. Restore the empty fixture even on failure.
      addTearDown(
        () => legacy.pg.execute('TRUNCATE public.attributed_statement CASCADE'),
      );
      final actual = await legacy.store.create(
        authorId: a,
        subjectId: b,
        text: 'I helped with plumbing',
        submissionKey: key(),
      );
      await legacy.store.decide(
        statementId: actual.statementId,
        revisionId: actual.revisionId,
        decision: 'approved',
      );
      final hits = await _search(legacy.db, 'plumbing');
      expect(hits.single['revisionId'], actual.revisionId);
    });

    test(
      'committing approval stores lexical data without a worker or search',
      () async {
        final other = await approved('Redis');
        final target = await approved(_postgres);
        // Inspect committed rows from the independent writer connection. A
        // lexical record must bind the revision ID and the normalized token
        // together. The original mixed-case body alone cannot satisfy this.
        // Read the row as JSON so token arrays, vectors and per-token records
        // can all be checked without prescribing table or column names.
        final indexed = <String>{};
        final token = RegExp(r'\bpostgresql\b');
        for (final table in added) {
          final rows = await f.pg.execute(
            'SELECT to_jsonb(doc)::text FROM public."$table" doc',
          );
          for (final row in rows) {
            final document =
                jsonDecode(row.single! as String) as Map<String, Object?>;
            if (!document.values.any(
              (value) => token.hasMatch(jsonEncode(value)),
            )) {
              continue;
            }
            for (final id in [other.revisionId, target.revisionId]) {
              if (document.containsValue(id)) indexed.add(id);
            }
          }
        }
        expect(
          indexed,
          {target.revisionId},
          reason:
              'Only the approved PostgreSQL revision should carry the normalized postgresql token',
        );
      },
    );
  });

  group('exact technical terms', () {
    late Map<String, StatementReceipt> statements;
    setUp(() async {
      statements = {
        for (final text in [
          _technical,
          _twoLanguages,
          _go,
          _notGo,
          _postgres,
        ])
          text: await approved(text),
      };
    });

    for (final (query, expected) in <(String, Map<String, List<_Span>>)>[
      (
        'C',
        {
          _technical: [(0, 1, 'C', _exact)],
        },
      ),
      (
        'C++',
        {
          _technical: [(3, 6, 'C++', _exact)],
          _twoLanguages: [(0, 3, 'C++', _exact)],
        },
      ),
      (
        'C#',
        {
          _technical: [(8, 10, 'C#', _exact)],
          _twoLanguages: [(8, 10, 'C#', _exact)],
        },
      ),
      (
        '.NET',
        {
          _technical: [(15, 19, '.NET', _exact)],
        },
      ),
      (
        'Go',
        {
          _go: [(8, 10, 'Go', _exact)],
        },
      ),
    ]) {
      test('$query finds and highlights only its own spelling', () async {
        await expectHits(query, {
          for (final e in expected.entries) statements[e.key]!: e.value,
        });
      });
    }

    for (final query in [
      'net',
      '%',
      '_',
      'Post%',
      'Postgre_QL',
      'Post:*',
      '&',
      r"' | \",
      '',
      ' \t\n ',
    ]) {
      test(
        '${jsonEncode(query)} is literal text that matches nothing',
        () async {
          expect(await search(query), isEmpty);
          // The statements it could have matched are searchable all along.
          await expectRevisions(_postgres, [statements[_postgres]!]);
          await expectRevisions('.net', [statements[_technical]!]);
        },
      );
    }
  });

  group('word forms', () {
    for (final (language, query, text, start, end, word) in [
      ('Russian', 'велосипед', 'Ремонт велосипедов', 7, 18, 'велосипедов'),
      ('Dutch', 'boek', 'Zij leent boeken', 10, 16, 'boeken'),
      ('English', 'running', 'Maria can run', 10, 13, 'run'),
    ]) {
      test('$language $query highlights $word as an inflection', () async {
        final receipt = await approved(text);
        await expectHits(query, {
          receipt: [(start, end, word, _inflected)],
        });
        await expectHits(word, {
          receipt: [(start, end, word, _exact)],
        });
      });
    }

    for (final (reason, query, text) in [
      ('An English stem equal to a Dutch stem', 'testing', 'testen'),
      ('A word equal to the stem of another', 'fiets', 'fietsen'),
    ]) {
      test('$reason is not a match', () async {
        final receipt = await approved(text);
        expect(await search(query), isEmpty);
        await expectHits(text, {
          receipt: [(0, text.length, text, _exact)],
        });
      });
    }

    test('a Dutch compound is found whole and never by its parts', () async {
      final receipt = await approved(_compound);
      await expectHits('fietsreparatie', {
        receipt: [(0, 14, 'Fietsreparatie', _exact)],
      });
      for (final part in ['fiets', 'reparatie', 'fiets repareren']) {
        expect(await search(part), isEmpty, reason: part);
      }
    });
  });

  group('query term coverage', () {
    test('one query matches Russian and Latin words together', () async {
      await approved(_mixedText);
      final hit = await onlyHit(_mixedQuery);
      expect((hit['matchedTerms'], hit['totalTerms']), (2, 2));
      expect(hit['highlights'], [
        (8, 18, 'настройкой', _inflected),
        (19, 29, 'PostgreSQL', _exact),
      ]);
    });

    test('missing words lower the coverage without excluding a statement; '
        'a stop word counts and can be found alone', () async {
      final full = await approved(_dutchText);
      final partial = await approved(_partialText);
      final hits = await search(_dutchQuery);
      expect(
        {
          for (final hit in hits)
            hit['statementId']: (hit['matchedTerms'], hit['totalTerms']),
        },
        {full.statementId: (3, 3), partial.statementId: (1, 3)},
      );
      expect(hits, hasLength(2));
      await expectHits('met', {
        full: [(14, 17, 'met', _exact)],
      });
    });

    test('a repeated word matching both Latin dictionaries is credited once '
        'and highlighted at every occurrence', () async {
      await approved('PostgreSQL PostgreSQL');
      final hit = await onlyHit('PostgreSQL postgresql');
      expect((hit['matchedTerms'], hit['totalTerms']), (1, 1));
      expect(hit['highlights'], [
        (0, 10, 'PostgreSQL', _exact),
        (11, 21, 'PostgreSQL', _exact),
      ]);
    });
  });

  group('exact phrase', () {
    for (final (wording, query, text, matched, total, phrase) in [
      ('adjacent words in order', _dutchQuery, _dutchText, 3, 3, true),
      (
        'different case and separating punctuation',
        'HULP met postgresql',
        'Gaf hulp, met: PostgreSQL!',
        3,
        3,
        true,
      ),
      ('reordered words', _dutchQuery, 'PostgreSQL met hulp', 3, 3, false),
      ('a replaced word', _dutchQuery, 'hulp bij PostgreSQL', 2, 3, false),
      (
        'an inserted word',
        _dutchQuery,
        'hulp altijd met PostgreSQL',
        3,
        3,
        false,
      ),
      ('an inflected word', _mixedQuery, _mixedText, 2, 2, false),
    ]) {
      test('$wording ${phrase ? 'is' : 'is not'} a phrase match', () async {
        await approved(text);
        final hit = await onlyHit(query);
        expect((hit['matchedTerms'], hit['totalTerms']), (matched, total));
        expect(hit['exactPhrase'], phrase);
      });
    }
  });

  group('original attribution', () {
    const decomposed = 'cafe\u0301';
    for (final (query, text, span) in [
      ('Go', '😀 Go', (3, 5, 'Go', _exact)),
      ('café', '$decomposed Go', (0, 5, decomposed, _exact)),
      (
        'PostgreSQL',
        '  $decomposed, GO! — PostgreSQL…  ',
        (15, 25, 'PostgreSQL', _exact),
      ),
    ]) {
      test('${jsonEncode(text)} is returned as submitted, with offsets '
          'into that text', () async {
        final receipt = await approved(text);
        final hit = await onlyHit(query);
        expect(hit['statementId'], receipt.statementId);
        expect(hit['revisionId'], receipt.revisionId);
        expect(hit['authorId'], a);
        expect(hit['subjectId'], b);
        expect((hit['text']! as String).codeUnits, text.codeUnits);
        expect(hit['highlights'], [span]);
      });
    }

    test('two authors on the same person stay separate hits', () async {
      await f.trust(d, b);
      await f.trust(c, d);
      final byA = await approved('Set up PostgreSQL for me.');
      final byD = await approved('Tuned our PostgreSQL!', from: d);
      expect(
        (await search(_postgres)).map(
          (hit) => (
            hit['statementId'],
            hit['revisionId'],
            hit['authorId'],
            hit['subjectId'],
            hit['text'],
          ),
        ),
        unorderedEquals([
          (
            byA.statementId,
            byA.revisionId,
            a,
            b,
            'Set up PostgreSQL for me.',
          ),
          (byD.statementId, byD.revisionId, d, b, 'Tuned our PostgreSQL!'),
        ]),
      );
    });
  });

  group('becoming searchable', () {
    test('a statement is found by the first search after approval', () async {
      final receipt = await submit(_postgres);
      expect(await search(_postgres), isEmpty);
      await decide(receipt);
      await expectRevisions(_postgres, [receipt]);
    });

    test('a declined statement is never found', () async {
      final declined = await submit('$_postgres declined');
      await decide(declined, StatementOutcome.declined);
      final other = await approved(_postgres);
      await expectRevisions(_postgres, [other]);
      expect(await search('declined'), isEmpty);
    });

    test('a self-description is found as soon as it is published', () async {
      final receipt = await selfDescription(_postgres);
      await expectRevisions(_postgres, [receipt]);
    });

    test('a very long unbroken word does not prevent approval', () async {
      // Incompressible, so it cannot fit an index entry by compression.
      // Four-byte letters: far over an entry in bytes, yet within the limit on
      // a statement's length in code points.
      final random = Random(1);
      final word = String.fromCharCodes([
        for (var i = 0; i < 2000; i++) 0x10428 + random.nextInt(40),
      ]);
      final receipt = await approved('$_postgres $word');
      await expectHits(_postgres, {
        receipt: [(0, 10, _postgres, _exact)],
      });
    });

    test(
      'upgrading makes only the current approved statements searchable',
      () async {
        final store = old.store;
        Future<StatementIds> seed(String state) async {
          final ids = await store.create(
            authorId: a,
            subjectId: b,
            text: '$state PostgreSQL',
            submissionKey: key(),
          );
          if (state != 'Pending') {
            await store.decide(
              statementId: ids.statementId,
              revisionId: ids.revisionId,
              decision: state == 'Declined' ? 'declined' : 'approved',
            );
          }
          return ids;
        }

        final approved = await seed('Knows');
        await seed('Pending');
        await seed('Declined');
        await store.removeApproval((await seed('Removed')).revisionId);
        await store.withdraw(
          statementId: (await seed('Withdrawn')).statementId,
          actorId: a,
        );
        await store.revise(
          authorId: a,
          statementId: (await seed('Edited')).statementId,
          text: 'Edited again PostgreSQL',
          submissionKey: key(),
        );
        await migrateDbSchema(old.pg);
        await _withoutMeritRank(old.pg);
        final hit = (await _search(old.db, _postgres)).single;
        expect(hit['statementId'], approved.statementId);
        expect(hit['revisionId'], approved.revisionId);
        expect(hit['text'], 'Knows PostgreSQL');
        expect(hit['highlights'], [(6, 16, 'PostgreSQL', _exact)]);
      },
      timeout: const Timeout(Duration(minutes: 5)),
    );
  });

  group('disappearing from search', () {
    Future<void> erase(String id) async {
      final db = getIt<TenturaDb>();
      final logger = Logger('StatementIndexErasure');
      final stack = buildUserErasureTestStack(
        db: db,
        userRepository: buildDefaultUserRepository(db),
        lifecycleEffects: BeaconLifecycleEffectsCase(
          BeaconHierarchyOutboxRepository(db),
          env: f.session.target.databaseEnv,
          logger: logger,
        ),
        attention: TransactionalAttentionCase(
          MutatingUnitOfWork(db),
          AttentionDispatchRepository(db, logger),
        ),
        logger: logger,
      );
      expect(await write(() => stack.erasureCase.deleteById(id: id)), isTrue);
    }

    for (final (change, act) in [
      ('author withdrawal', withdraw),
      ('removal by the subject', remove),
      ("deletion of the author's account", (StatementReceipt _) => erase(a)),
      ("deletion of the subject's account", (StatementReceipt _) => erase(b)),
    ]) {
      test('$change takes effect on the next search', () async {
        final receipt = await approved(_postgres);
        await expectRevisions(_postgres, [receipt]);
        await act(receipt);
        expect(await search(_postgres), isEmpty);
      });
    }

    test('an edit hides the old wording at once and shows the new wording '
        'only after approval', () async {
      final receipt = await approved(_postgres);
      await expectRevisions(_postgres, [receipt]);
      final edited = await edit(receipt, 'Redis');
      expect(await search(_postgres), isEmpty);
      expect(await search('Redis'), isEmpty);
      await decide(edited);
      expect(await search(_postgres), isEmpty);
      await expectRevisions('Redis', [edited]);
    });

    test('an edited self-description is replaced at once', () async {
      final receipt = await selfDescription(_postgres);
      await expectRevisions(_postgres, [receipt]);
      final edited = await selfDescription('Redis', receipt);
      expect(await search(_postgres), isEmpty);
      await expectRevisions('Redis', [edited]);
    });

    Future<void> rollBack(String actor, Future<void> Function() change) =>
        expectLater(
          getIt<MutatingUnitOfWorkPort>().run<void>(
            actorUserId: actor,
            action: () async {
              await change();
              throw const _RolledBack();
            },
          ),
          throwsA(isA<_RolledBack>()),
        );

    test('a rolled-back approval leaves nothing to find', () async {
      final receipt = await submit(_postgres);
      await rollBack(b, () => decide(receipt));
      expect(await search(_postgres), isEmpty);
      await decide(receipt);
      await expectRevisions(_postgres, [receipt]);
    });

    for (final (change, actor, act) in [
      ('edit', a, (StatementReceipt r) => edit(r, 'Redis')),
      ('withdrawal', a, withdraw),
      ('removal', b, remove),
    ]) {
      test('a rolled-back $change leaves the original hit unchanged', () async {
        final receipt = await approved(_postgres);
        final before = await search(_postgres);
        expect(before.single['revisionId'], receipt.revisionId);
        await rollBack(actor, () => act(receipt));
        expect(await search(_postgres), before);
        expect(await search('Redis'), isEmpty);
      });
    }
  });

  group('authorization before matching', () {
    late StatementReceipt fromA;
    late List<_Hit> withoutA;
    late List<_Hit> everything;
    setUp(() async {
      await f.trust(d, b);
      await f.trust(c, d);
      await approved('PostgreSQL according to D', from: d);
      withoutA = await search(_dutchQuery);
      expect(withoutA, hasLength(1));
      fromA = await approved(_dutchText);
      everything = await search(_dutchQuery);
      expect(everything, hasLength(2));
    });

    for (final (left, right) in requiredPairs) {
      final pair = '${label(left)}–${label(right)}';
      // requiredPairs is B–A, C–A and C–B only. Of those, only C–B
      // is also needed for D's statement about B.
      List<_Hit> remaining() =>
          (left, right) == (c, b) ? const <_Hit>[] : withoutA;

      test('losing $pair visibility gives the results of a search without the '
          'hidden statement until it returns', () async {
        await f.disconnect(left, right);
        expect(await search(_dutchQuery), remaining());
        await f.trust(left, right);
        expect(await search(_dutchQuery), everything);
      });

      test('a $pair block in either direction hides the statement', () async {
        for (final (from, to) in [(left, right), (right, left)]) {
          await f.block(from, to);
          expect(await search(_dutchQuery), remaining());
          await f.unblock(from, to);
          expect(await search(_dutchQuery), everything);
        }
      });

      test('a shared Request does not replace $pair visibility', () async {
        await f.disconnect(left, right);
        await f.bond(left, right);
        expect(await search(_dutchQuery), remaining());
      });
    }

    test(
      'A finds their own and D’s statements about B, while B finds neither author’s statement',
      () async {
        // A can see D and B, so D's words remain available to A.
        await f.trust(a, d);
        final hits = await search(_postgres, viewer: a);
        expect(hits.map((hit) => hit['authorId']), unorderedEquals([a, d]));
        expect(await search(_postgres, viewer: b), isEmpty);
        expect(
          (await search(_postgres)).map((hit) => hit['revisionId']),
          contains(fromA.revisionId),
        );
      },
    );

    test('a self-description needs only viewer–author visibility', () async {
      final own = await selfDescription('Redis');
      await f.disconnect(b, a);
      await f.disconnect(c, a);
      await expectRevisions('Redis', [own]);
      await f.disconnect(c, b);
      expect(await search('Redis'), isEmpty);
    });

    test('the publisher cannot discover their own self-description', () async {
      final own = await selfDescription('Redis');
      await expectRevisions('Redis', [own]);
      expect(await search('Redis', viewer: b), isEmpty);
    });
  });

  group('results independent of server settings and other statements', () {
    const queries = [
      'велосипед',
      'boek',
      'running',
      _mixedQuery,
      _dutchQuery,
    ];
    const texts = [
      'Ремонт велосипедов',
      'Zij leent boeken',
      'Maria can run',
      _mixedText,
      _dutchText,
      _partialText,
    ];

    Future<Map<String, List<_Hit>>> all(
      Future<List<_Hit>> Function(String query) read,
    ) async => {for (final query in queries) query: await read(query)};

    void expectMatches(Map<String, List<_Hit>> results) => expect(
      {for (final e in results.entries) e.key: e.value.length},
      {
        'велосипед': 1,
        'boek': 1,
        'running': 1,
        // Every statement about PostgreSQL covers part of these.
        _mixedQuery: 3,
        _dutchQuery: 3,
      },
    );

    test('the default text search configuration affects neither indexing '
        'nor searching', () async {
      final pending = [for (final text in texts) await submit(text)];
      final db = getIt<TenturaDb>();
      // Replay the same pending rows (IDs, timestamps and wording) across
      // real commits. TRUNCATE also clears dependent decisions and documents;
      // there must be no prior index entries to make the next run pass.
      const sources = [
        'attributed_statement',
        'statement_revision',
        'statement_change',
      ];
      for (final table in sources) {
        await f.pg.execute(
          'CREATE TEMP TABLE pending_$table AS TABLE public.$table',
        );
        addTearDown(() => f.pg.execute('DROP TABLE pending_$table'));
      }
      Map<String, List<_Hit>>? baseline;
      for (final config in _textSearchConfigs) {
        await f.pg.runTx((tx) async {
          await tx.execute('TRUNCATE public.attributed_statement CASCADE');
          for (final table in sources) {
            await tx.execute(
              'INSERT INTO public.$table SELECT * FROM pending_$table',
            );
          }
        });
        expect(
          await f.pg.execute('SELECT 1 FROM public.statement_decision'),
          isEmpty,
        );
        await db.withConnectionScope(() async {
          await db.customStatement(
            "SET default_text_search_config = 'pg_catalog.$config'",
          );
          try {
            await getIt<MutatingUnitOfWorkPort>().run<void>(
              actorUserId: b,
              action: () async {
                await _expectConfig(db, config);
                for (final receipt in pending) {
                  await decide(receipt);
                }
                await _expectConfig(db, config);
              },
            );
          } finally {
            await db.customStatement('RESET default_text_search_config');
          }
        });
        expect(
          (await f.pg.execute(
            "SELECT revision_id FROM public.statement_decision WHERE decision = 'approved'",
          )).map((row) => row.single),
          unorderedEquals(pending.map((r) => r.revisionId)),
        );
        for (final reader in _textSearchConfigs) {
          final hits = await all(
            (query) => _search(
              f.db,
              query,
              textSearchConfig: reader,
              writerPid: writerPid,
            ),
          );
          expectMatches(hits);
          baseline ??= hits;
          expect(
            hits,
            baseline,
            reason: 'committed under $config; searched under $reader',
          );
        }
      }
    });

    test('hidden statements change nothing and another visible match leaves '
        'existing hits unchanged', () async {
      for (final text in texts) {
        await approved(text);
      }
      // B sees D, but C does not.
      await f.trust(d, b);
      final baseline = await all(search);
      expectMatches(baseline);
      await f.db.withTransaction(() async {
        for (var i = 0; i < 60; i++) {
          final writer = i % 3 == 2 ? d : a;
          final ids = await f.store.create(
            authorId: writer,
            subjectId: b,
            text: '${texts[i % texts.length]} ${queries.join(' ')} $i',
            submissionKey: key(),
          );
          if (i % 3 == 0) continue;
          await f.store.decide(
            statementId: ids.statementId,
            revisionId: ids.revisionId,
            decision: StatementOutcome.approved.name,
          );
          if (i % 3 == 1) {
            await f.store.withdraw(
              statementId: ids.statementId,
              actorId: writer,
            );
          }
        }
      });
      expect(await all(search), baseline);

      final additional = await approved('${queries.join(' ')} once more');
      for (final MapEntry(key: query, value: before) in baseline.entries) {
        final after = {
          for (final hit in await search(query)) hit['statementId']: hit,
        };
        expect(after.remove(additional.statementId), isNotNull, reason: query);
        expect(after, {
          for (final hit in before) hit['statementId']: hit,
        }, reason: query);
      }
    });
  });

  test(
    'representative searches return every seeded match and use each GIN index',
    () async {
      const accounts = 50;
      const statements = 2000;
      final people = [
        for (var i = 0; i < accounts; i++) 'Uplan${'$i'.padLeft(8, '0')}',
      ];
      final viewer = people.first;
      final others = people.skip(1).toList();
      await f.pg.execute('TRUNCATE public."user" CASCADE');
      await f.insertUsers(people);
      await f.pg.execute('''
INSERT INTO public.vote_user (subject, object, amount)
SELECT l.id, r.id, 1 FROM public."user" l JOIN public."user" r ON l.id <> r.id
WHERE l.id LIKE 'Uplan%' AND r.id LIKE 'Uplan%'
''');

      String filler(int i) => switch (i % 3) {
        0 => 'Alex gaf advies over het schilderen van kamer$i',
        1 => 'Maria helped me move furniture to room$i',
        _ => 'Помог собрать мебель для дома$i',
      };
      bool rare(int i) => i % 700 == 5;
      bool bicycles(int i) => i % 400 == 7;
      bool common(int i) => i % 4 == 0;
      bool setup(int i) => i % 250 == 9;
      bool terraform(int i) => i % 500 == 9 || i % 500 == 10;
      final searches = {
        'Kubernetes': rare,
        'велосипед': bicycles,
        _postgres: common,
        'настройка Terraform': (int i) => setup(i) || terraform(i),
      };
      final expected = {
        for (final query in searches.keys) query: <String>[],
      };
      const batch = 100;
      for (var start = 0; start < statements; start += batch) {
        await f.db.withTransaction(() async {
          for (var i = start; i < start + batch; i++) {
            final writer = i % others.length;
            final step = 1 + (i ~/ others.length) % (others.length - 1);
            final ids = await f.store.create(
              authorId: others[writer],
              subjectId: others[(writer + step) % others.length],
              text: [
                filler(i),
                if (rare(i)) 'Kubernetes',
                if (bicycles(i)) 'ремонт велосипедов',
                if (common(i)) _postgres,
                if (setup(i)) 'с настройкой',
                if (terraform(i)) 'Terraform',
              ].join('. '),
              submissionKey: key(),
            );
            await f.store.decide(
              statementId: ids.statementId,
              revisionId: ids.revisionId,
              decision: StatementOutcome.approved.name,
            );
            for (final MapEntry(key: query, value: matches)
                in searches.entries) {
              if (matches(i)) expected[query]!.add(ids.statementId);
            }
          }
        });
      }
      expect(
        (await f.pg.execute('''
SELECT (SELECT count(*) FROM public."user"), count(*)
FROM public.statement_decision WHERE decision = 'approved'
''')).single.toList(),
        [accounts, statements],
      );
      await f.pg.execute('ANALYZE');

      late _PlanRecorder recorder;
      final usedBy = <String, Set<String>>{};
      final planned = TenturaDb(
        f.session.target.databaseEnv,
        scopeInterceptor: () => recorder,
      );
      addTearDown(planned.close);
      for (final query in searches.keys) {
        recorder = _PlanRecorder();
        final hits = await _search(planned, query, viewer: viewer);
        print('Plans for "$query":\n${recorder.plans.join('\n\n')}');
        expect(
          recorder.plans,
          isNotEmpty,
          reason:
              'Record the repository SELECT for $query on the scoped Drift executor',
        );
        for (final index in recorder.indexes.intersection(addedGin)) {
          (usedBy[index] ??= {}).add(query);
        }
        expect(expected[query], isNotEmpty);
        expect(
          hits.map((hit) => hit['statementId']),
          unorderedEquals(expected[query]!),
          reason: query,
        );
      }
      print('New GIN indexes used by query: $usedBy');
      for (final index in addedGin) {
        expect(
          usedBy[index],
          isNotEmpty,
          reason: 'No representative query executed a scan on $index',
        );
      }
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test('approving, editing and searching keep statement and query text out of '
      'server logs', () async {
    const secret = 'Zqstatementwording';
    const replacement = 'Zqreplacementwording';
    const query = '$secret zqquerywording';
    final endpoint = f.session.target.databaseEnv.pgEndpoint;
    final db = TenturaDb(
      Env(
        environment: Environment.test,
        // Log every statement with its bound values.
        isDebugModeOn: true,
        printEnv: false,
        pgHost: endpoint.host,
        pgPort: endpoint.port,
        pgDatabase: endpoint.database,
        pgUsername: endpoint.username,
        pgPassword: endpoint.password,
      ),
    );
    addTearDown(db.close);
    final statements = StatementRepository(db);
    final unitOfWork = MutatingUnitOfWork(db);
    final authoring = StatementAuthoringCase(statements, unitOfWork);
    final reviewing = StatementReviewCase(
      statements,
      PersonVisibilityRepository(db),
      unitOfWork,
      getIt<StatementModerationPort>(),
      getIt<ComplaintRepositoryPort>(),
    );
    final receipt = await submit(secret);
    final pending = await submit(secret);

    final lines = <String>[];
    final level = Logger.root.level;
    Logger.root.level = Level.ALL;
    final subscription = Logger.root.onRecord.listen(
      (record) => lines.add(logRecordText(record)),
    );
    final debugPrint = driftRuntimeOptions.debugPrint;
    driftRuntimeOptions.debugPrint = lines.add;
    late List<_Hit> hits;
    try {
      await runZoned(
        () async {
          await db.customSelect('SELECT 1 AS statement_log_probe').getSingle();
          expect(lines.join('\n'), contains('statement_log_probe'));
          await reviewing.decide(
            subjectId: b,
            revisionId: receipt.revisionId,
            outcome: StatementOutcome.approved,
          );
          hits = await _search(db, query);
          await authoring.edit(
            authorId: a,
            statementId: pending.statementId,
            baseRevisionId: pending.revisionId,
            text: replacement,
            submissionKey: 'replacement',
          );
        },
        zoneSpecification: ZoneSpecification(
          print: (_, _, _, line) => lines.add(line),
        ),
      );
    } finally {
      driftRuntimeOptions.debugPrint = debugPrint;
      await subscription.cancel();
      Logger.root.level = level;
    }
    expect(hits.single['text'], secret);
    final log = lines.join('\n').toLowerCase();
    for (final text in [secret, replacement, 'zqquerywording']) {
      expect(log, isNot(contains(text.toLowerCase())));
    }
  });
}

/// The search adapter above must use a scoped Drift read (runSelect), as
/// discoverStatements does. runCustom returns no rows. A raw PG adapter would
/// need its own EXPLAIN hook; never substitute a test-side candidate query.
/// Explain the actual SELECT with its original arguments on that same lease.
final class _PlanRecorder extends QueryInterceptor {
  final plans = <String>[];
  final indexes = <String>{};

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    final text = await executor.runSelect(
      'EXPLAIN (ANALYZE, BUFFERS) $statement',
      List.of(args),
    );
    plans.add(text.map((row) => row.values.single).join('\n'));
    final json = await executor.runSelect(
      'EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) $statement',
      List.of(args),
    );
    final plan = json.single.values.single;
    _collect(plan is String ? jsonDecode(plan) : plan);
    return super.runSelect(executor, statement, args);
  }

  void _collect(Object? node) {
    if (node is List) {
      node.forEach(_collect);
    } else if (node is Map) {
      if (node case {
        'Index Name': final String name,
        'Actual Loops': final num loops,
      } when loops > 0) {
        indexes.add(name);
      }
      node.values.forEach(_collect);
    }
  }
}
