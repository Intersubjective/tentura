@Tags(['pg', 'repo-files', 'multi-connection'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:logging/logging.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/migration/_migrations.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/data/repository/attention_dispatch_repository.dart';
import 'package:tentura_server/data/repository/beacon_hierarchy_outbox_repository.dart';
import 'package:tentura_server/data/repository/mutating_unit_of_work.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/statement_moderation_port.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';
import 'package:tentura_server/domain/use_case/beacon_lifecycle_effects_case.dart';
import 'package:tentura_server/domain/use_case/task_worker_case.dart';
import 'package:tentura_server/domain/use_case/transactional_attention_case.dart';
import 'package:tentura_server/domain/use_case/user_erasure_case.dart';
import 'package:tentura_server/env.dart';

import '../support/deny_direct_grants.dart';
import '../support/disposable_pg_target.dart';
import '../support/pg_test_public_keys.dart';
import '../support/session_database_di_harness.dart';
import '../support/user_erasure_test_stack.dart';

const _foreignKey = '23503';
const _unique = '23505';
const _check = '23514';
const _wording = 'Alex helped me set up PostgreSQL.';
const _second = 'Second wording';
const _note = 'Private return note';
const _a = 'Ustatement001';
const _b = 'Ustatement002';
const _c = 'Ustatement003';
const _d = 'Ustatement004';
const _request = 'Bstatement001';
const legacyLabelTable = 'person_capability_event';

typedef _Rows = Map<String, List<String>>;

void main() {
  final fresh = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_STATEMENT_FRESH_TEST_DB',
    defaultNamePrefix: 'tentura_test_statement_fresh',
    useDevBindings: true,
  );
  final upgrade = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_STATEMENT_UPGRADE_TEST_DB',
    defaultNamePrefix: 'tentura_test_statement_upgrade',
  );
  late Connection pg;
  late Connection upgraded;
  late TenturaDb db;
  late List<String> added;
  late _Rows legacy;
  late _Rows beforeRetirement;

  setUpAll(() async {
    final migrations = migrationsForTesting;
    final createsStorage = RegExp(
      r'\bCREATE\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?(?:public\.)?\w*statement\w*\b',
      caseSensitive: false,
    );
    final first = migrations.indexWhere(
      (m) => m.statements.any(
        (sql) => createsStorage.hasMatch(sql.replaceAll('"', '')),
      ),
    );
    // With no storage migration yet, head itself is the predecessor. An
    // explicit version forces an empty database instead of a template clone.
    const head = '0439'; // Last schema containing the legacy fixture.
    if (first == 0) {
      fail(
        'Cannot test an upgrade: statement storage has no predecessor migration.',
      );
    }
    final predecessor = first < 0 ? head : migrations[first - 1].version;
    final clean = await setUpDisposablePgWriter(
      target: fresh,
      lastInclusiveVersion: migrations.last.version,
    );
    pg = clean.writer;
    final previousWarning = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    addTearDown(
      () {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = previousWarning;
      },
    );
    addTearDown(() => tearDownDisposablePgWriter(session: clean));
    addTearDown(() async {
      getIt.skipDoubleRegistration = false;
      await getIt.reset();
    });
    await configureSessionDatabaseTestGraph(fresh.databaseEnv);
    db = getIt<TenturaDb>();
    addTearDown(db.close);
    final database = await db.withConnectionScope(
      () => db
          .customSelect('SELECT current_database()::text AS name')
          .getSingle(),
    );
    expect(database.read<String>('name'), fresh.databaseName);
    final old = await setUpDisposablePgWriter(
      target: upgrade,
      lastInclusiveVersion: predecessor,
    );
    addTearDown(() => tearDownDisposablePgWriter(session: old));
    upgraded = old.writer;
    final previous = await publicTableNames(upgraded);
    await _seedLegacy(upgraded);
    legacy = await _rows(upgraded, [
      'user',
      'person_note',
      legacyLabelTable,
    ]);
    // Compare the entire upgraded row: the initial Field revision is 1 and
    // legacy Requests have no icon or color choice, even when labeled.
    legacy['beacon'] = [
      for (final row in await upgraded.execute('''
SELECT (to_jsonb(b) || jsonb_build_object(
  'field_content_revision', 1, 'hero_icon_id', NULL, 'hero_color_id', NULL
))::text
FROM public.beacon b ORDER BY 1
'''))
        if (row.single case final String snapshot)
          snapshot
        else
          fail('Invalid Request snapshot'),
    ];
    await migrateDbSchemaThrough(upgraded, head);
    // Capture labels before 0440 retires them. Compare Drift only against
    // the current schema, including columns added after retirement.
    beforeRetirement = await _rows(upgraded, legacy.keys);
    await migrateDbSchema(upgraded);
    added = (await publicTableNames(pg)).difference(previous).toList()..sort();
  });

  void expectStorage() => expect(
    added,
    hasLength(greaterThanOrEqualTo(5)),
    reason:
        'Fresh PostgreSQL has no complete revisioned statement storage beyond the legacy schema',
  );

  test(
    'fresh and upgraded storage have identical schema and Drift columns',
    () async {
      expectStorage();
      expect(await publicTableNames(upgraded), await publicTableNames(pg));
      final drift = {for (final t in db.allTables) t.actualTableName: t};
      for (final table in added) {
        expect(
          await statementTableSchema(upgraded, table),
          await statementTableSchema(pg, table),
          reason: table,
        );
        expect(drift, contains(table));
        final names = await pg.execute('''
SELECT column_name FROM information_schema.columns
WHERE table_schema = 'public' AND table_name = '$table'
''');
        expect(
          drift[table]!.$columns.map((c) => c.name),
          unorderedEquals(names.map((r) => r.single)),
          reason: table,
        );
      }
    },
  );

  test(
    'upgrade preserves accounts, Request, note and label without backfill',
    () async {
      for (final rows in legacy.values) {
        expect(rows, isNotEmpty);
      }
      expect(beforeRetirement, legacy);
      expectStorage();
      final contents = await _rows(upgraded, added);
      expect(contents.values, everyElement(isEmpty));
    },
  );

  test(
    'all added tables deny direct reads and writes and are untracked',
    () async {
      expectStorage();
      await expectNoDirectGrants(pg, added);
    },
  );

  test(
    'access audit identifies a table accidentally granted to PUBLIC',
    () async {
      expectStorage();
      await expectNoDirectGrants(pg, added);
      await pg.execute('GRANT SELECT ON public."${added.first}" TO PUBLIC');
      try {
        await expectLater(
          expectNoDirectGrants(pg, added),
          throwsA(
            isA<TestFailure>().having(
              (e) => e.toString(),
              'table',
              contains(added.first),
            ),
          ),
        );
      } finally {
        await pg.execute(
          'REVOKE SELECT ON public."${added.first}" FROM PUBLIC',
        );
      }
    },
  );

  group('revisioned statements', () {
    late _Store store;
    late _Layout layout;
    var mapped = false;
    Future<void> clearStorage() => pg.execute(
      'TRUNCATE ${added.map((t) => 'public."$t"').join(', ')} CASCADE',
    );
    setUp(() async {
      await _seedPeopleAndRequest(pg);
      store = _Store();
      if (added.isNotEmpty) {
        await clearStorage();
        if (!mapped) {
          layout = await _Layout.discover(pg, added, store);
          mapped = true;
          await clearStorage();
        }
      }
    });

    Future<_Rows> snapshot() => _rows(pg, added);
    // Require the right integrity violation as well as a named constraint.
    // In particular a missing column, NULL or permission error is never proof.
    Future<void> rejects(
      String sql,
      String state, {
      bool immutable = false,
      bool duplicateNumber = false,
    }) async {
      final before = await snapshot();
      try {
        await pg.execute(sql);
        fail('PostgreSQL accepted a forbidden change');
      } on ServerException catch (error) {
        if (immutable) {
          // PL/pgSQL RAISE EXCEPTION defaults to P0001. A trigger can also
          // explicitly report a check violation. In either case verify the
          // raise site and reason, not just a generic integrity failure.
          expect(error.code, anyOf('P0001', state));
          expect(error.trace, contains('RAISE'));
          expect(
            error.message,
            matches(
              RegExp(
                'immutab|read.only|append.only|cannot (change|update|modify|edit)|no.update',
                caseSensitive: false,
              ),
            ),
          );
        } else {
          expect(error.code, state);
          expect(error.constraintName, isNotEmpty);
        }
        if (duplicateNumber) {
          final index = await pg.execute(
            Sql.named('''
SELECT array_agg(attname::text ORDER BY attname) FROM pg_index i
JOIN pg_class c ON c.oid = i.indexrelid
JOIN pg_attribute a ON a.attrelid = i.indrelid AND a.attnum = ANY(i.indkey)
WHERE i.indrelid = 'public."${layout.revision}"'::regclass AND i.indisunique AND c.relname = @name
'''),
            parameters: {'name': error.constraintName},
          );
          expect(
            index.single.single,
            unorderedEquals([
              layout.revisionOwner,
              layout.ordinal,
            ]),
          );
        }
      }
      expect(await snapshot(), before);
    }

    test(
      'direct revision inserts enforce the 2048-code-point body limit',
      () async {
        final statement = await store.create();
        final maximum = '🙂' * 2048;
        Future<Result> insertRevision(int number, String text) => pg.execute(
          Sql.named('''
INSERT INTO public.statement_revision
  (id, statement_id, author_id, submission_key, revision_number, body)
VALUES (@id, @statement, @author, @key, @number, @body)
RETURNING body
'''),
          parameters: {
            'id': 'Rboundary00$number',
            'statement': statement.statementId,
            'author': _a,
            'key': 'body-boundary-$number',
            'number': number,
            'body': text,
          },
        );

        expect((await insertRevision(2, maximum)).single.single, maximum);
        try {
          await insertRevision(3, '$maximum🙂');
          fail('PostgreSQL accepted a revision body of 2049 code points');
        } on ServerException catch (error) {
          expect(error.code, _check);
          expect(error.constraintName, isNotEmpty);
          final constraints = await pg.execute(
            Sql.named('''
SELECT conname FROM pg_constraint
WHERE conrelid = 'public.statement_revision'::regclass
  AND contype = 'c' AND conname = @name
'''),
            parameters: {'name': error.constraintName},
          );
          expect(constraints.single.single, error.constraintName);
        }
      },
    );

    Future<void> rejectsAtPort(
      String state,
      Future<void> Function() write,
    ) async {
      final before = await snapshot();
      final domainError = switch (state) {
        _unique => isA<IdDuplicateException>(),
        _foreignKey => isA<IdNotFoundException>(),
        _check => isA<IdWrongException>(),
        _ => throw ArgumentError.value(state),
      };
      await expectLater(
        Future<void>.sync(write),
        throwsA(
          anyOf(
            domainError,
            isA<ServerException>().having((e) => e.code, 'SQLSTATE', state),
          ),
        ),
      );
      expect(await snapshot(), before);
    }

    for (final subject in [_b, _a]) {
      test(
        '${subject == _a ? 'self-description' : 'third-party statement'} starts at undecided revision one',
        () async {
          final ids = await store.create(subject: subject);
          expect(ids.statementId, matches(r'^S.{12}$'));
          expect(ids.revisionId, matches(r'^R.{12}$'));
          for (final read in [
            await store.current(ids),
            await store.revision(ids),
          ]) {
            final row = read!;
            expect(row.statementId, ids.statementId);
            expect(row.revisionId, ids.revisionId);
            expect(row.authorId, _a);
            expect(row.subjectId, subject);
            expect(row.text, _wording);
            expect(row.revisionNumber, 1);
            expect(row.requestId, isNull);
            expect(row.decision, isNull);
            expect(row.decidedAt, isNull);
            expect(row.withdrawnAt, isNull);
          }
          final rows = await snapshot();
          expect(rows[layout.identity], hasLength(1));
          expect(rows[layout.revision], hasLength(1));
          expect(rows[layout.decision], isEmpty);
          expect(rows[layout.response], isEmpty);
        },
      );
    }

    test(
      'revision two becomes current without inheriting approval or rewriting history',
      () async {
        final first = await store.create();
        await store.decide(first, 'approved');
        final approved = (await store.revision(first))!;
        expect(approved.text, _wording);
        expect(approved.decision, 'approved');
        final second = await store.revise(first);
        expect(second.statementId, first.statementId);
        expect(second.revisionId, isNot(first.revisionId));
        final current = (await store.current(first))!;
        _expectSameRevision((await store.revision(second))!, current);
        expect(current.revisionId, second.revisionId);
        expect(current.revisionNumber, 2);
        expect(current.text, _second);
        expect(current.decision, isNull);
        expect(current.decidedAt, isNull);
        _expectSameRevision((await store.revision(first))!, approved);
        expect((await snapshot())[layout.decision], hasLength(1));
      },
    );

    test(
      'PostgreSQL forbids rewriting text and reusing a revision number',
      () async {
        expectStorage();
        final ids = await store.create();
        await rejects(
          '''
UPDATE public."${layout.revision}" SET "${layout.text}" = 'edited'
WHERE "${layout.revisionId}" = '${ids.revisionId}' ''',
          _check,
          immutable: true,
        );
        // Copy every required column except identifiers unrelated to the ordinal.
        final changes = jsonEncode({
          layout.revisionId: 'R999999999999',
          if (layout.key != null) layout.key!: 'duplicate-number',
        });
        await rejects(
          '''
INSERT INTO public."${layout.revision}"
SELECT (jsonb_populate_record(r, '$changes')).*
FROM public."${layout.revision}" r WHERE "${layout.revisionId}" = '${ids.revisionId}'
''',
          _unique,
          duplicateNumber: true,
        );
        expect((await store.revision(ids))!.text, _wording);
      },
    );

    test(
      'current pointer, decision and response cannot cross statements',
      () async {
        expectStorage();
        final one = await store.create();
        final two = await store.create(key: 'another', subject: _c);
        expect(two.statementId, isNot(one.statementId));
        await rejects(
          '''
UPDATE public."${layout.identity}" SET "${layout.current}" = '${two.revisionId}'
WHERE "${layout.statementId}" = '${one.statementId}'
''',
          _foreignKey,
        );
        final mixed = (
          statementId: one.statementId,
          revisionId: two.revisionId,
        );
        await rejects(
          layout.insertDecision(mixed, 'approved'),
          _foreignKey,
        );
        // Both revisions have a decision, just not the supplied pair.
        await store.decide(one, 'approved');
        await store.decide(two, 'declined');
        await rejects(
          layout.insertResponse(mixed, _note),
          _foreignKey,
        );
      },
    );

    test('only exact approved and declined values are decisions', () async {
      final ids = await store.create();
      for (final value in ['maybe', '', 'Approved', 'DECLINED', 'approved ']) {
        await rejectsAtPort(_check, () => store.decide(ids, value));
        await rejects(layout.insertDecision(ids, value), _check);
        expect((await store.current(ids))!.decision, isNull);
        expect((await snapshot())[layout.decision], isEmpty);
      }
    });

    test('a return note requires a decision for that revision', () async {
      final first = await store.create();
      await rejectsAtPort(_foreignKey, () => store.respond(first, _note));
      await rejects(layout.insertResponse(first, _note), _foreignKey);
      expect(await store.response(first, _a), isNull);
      await store.decide(first, 'approved');
      final ids = await store.revise(first);
      await rejectsAtPort(_foreignKey, () => store.respond(ids, _note));
      await rejects(layout.insertResponse(ids, _note), _foreignKey);
      expect((await store.current(ids))!.decision, isNull);
      expect(await store.response(ids, _a), isNull);
    });

    for (final outcome in ['approved', 'declined']) {
      test(
        '$outcome has one decision time and cannot be repeated or reversed',
        () async {
          final ids = await store.create();
          await store.decide(ids, outcome);
          final decided = (await store.revision(ids))!;
          expect(decided.decision, outcome);
          expect(decided.decidedAt, isNotNull);
          _expectSameRevision((await store.current(ids))!, decided);
          for (final retry in ['approved', 'declined']) {
            await rejectsAtPort(_unique, () => store.decide(ids, retry));
            await rejects(layout.insertDecision(ids, retry), _unique);
            _expectSameRevision((await store.revision(ids))!, decided);
          }
        },
      );

      test(
        '$outcome permits just one nonblank return note visible only to the author',
        () async {
          final ids = await store.create();
          await store.decide(ids, outcome);
          final ordinary = (await store.current(ids))!;
          expect(ordinary.text, _wording);
          for (final blank in ['', '   ', ' \t\n ']) {
            await rejectsAtPort(_check, () => store.respond(ids, blank));
            await rejects(layout.insertResponse(ids, blank), _check);
          }
          await store.respond(ids, _note);
          for (final retry in [_note, 'another']) {
            await rejectsAtPort(_unique, () => store.respond(ids, retry));
            await rejects(layout.insertResponse(ids, retry), _unique);
          }
          expect(await store.response(ids, _a), _note);
          expect(await store.response(ids, _b), isNull);
          expect(await store.response(ids, _c), isNull);
          for (final read in [
            await store.current(ids),
            await store.revision(ids),
          ]) {
            _expectSameRevision(read!, ordinary);
            _expectPrivateTextAbsent(read, [_note]);
          }
        },
      );
    }

    test(
      'only the author can withdraw and the first timestamp and history survive retries',
      () async {
        final first = await store.create();
        await store.decide(first, 'approved');
        final latest = await store.revise(first);
        await store.decide(latest, 'declined');
        final before = await snapshot();
        for (final actor in [_b, _c]) {
          // A denied withdrawal can be a no-op, explicit denial, or an
          // authorization-safe not-found. Infrastructure errors still fail.
          try {
            await store.withdraw(first, actor);
          } on ExceptionBase catch (error) {
            expect(
              error,
              anyOf(isA<UnauthorizedException>(), isA<IdNotFoundException>()),
            );
          } on ServerException catch (error) {
            expect(error.code, '42501');
          }
          expect(await snapshot(), before);
          expect((await store.current(first))!.withdrawnAt, isNull);
        }
        await store.withdraw(first, _a);
        final time = (await store.current(first))!.withdrawnAt;
        expect(time, isNotNull);
        final withdrawn = await snapshot();
        expect(withdrawn[layout.identity], isNot(before[layout.identity]));
        for (final table in [layout.revision, layout.decision]) {
          expect(withdrawn[table], hasLength(2));
          expect(withdrawn[table], before[table]);
        }
        await store.withdraw(first, _a);
        expect((await store.current(first))!.withdrawnAt, time);
        expect(await snapshot(), withdrawn);
      },
    );

    test(
      'create and revision retries return original IDs, scoped to the author',
      () async {
        final first = await store.create();
        final created = await snapshot();
        expect(created[layout.identity], hasLength(1));
        expect(created[layout.revision], hasLength(1));
        expect(await store.create(), first);
        expect(await snapshot(), created);
        final second = await store.revise(first);
        final revised = await snapshot();
        expect(revised[layout.revision], hasLength(2));
        expect(await store.revise(first), second);
        expect(await store.create(), first);
        expect(await snapshot(), revised);
        final other = await store.create(author: _c);
        expect(other.statementId, isNot(first.statementId));
        expect(other.revisionId, isNot(first.revisionId));
        expect((await store.current(other))!.authorId, _c);
        final separate = await snapshot();
        expect(separate[layout.identity], hasLength(2));
        expect(separate[layout.revision], hasLength(3));
        final otherEdit = await store.revise(other, author: _c);
        expect(otherEdit.statementId, other.statementId);
        expect(otherEdit.revisionId, isNot(second.revisionId));
        expect((await store.current(other))!.revisionId, otherEdit.revisionId);
        expect((await snapshot())[layout.revision], hasLength(4));
      },
    );

    test(
      'concurrent creates and edits on independent connections commit once per key',
      () async {
        // Two independent leases of the production DI pool. Start both
        // submissions only after PostgreSQL confirms distinct sessions.
        Future<List<StatementIds>> race(
          Future<StatementIds> Function() write,
        ) async {
          final ready = Completer<void>();
          final sessions = <int>{};
          Future<StatementIds> submit() => db.withConnectionScope(() async {
            final row = await db
                .customSelect('SELECT pg_backend_pid() AS pid')
                .getSingle();
            sessions.add(row.read<int>('pid'));
            if (sessions.length == 2) ready.complete();
            await ready.future.timeout(const Duration(seconds: 10));
            return write();
          });
          final result = await Future.wait([submit(), submit()]);
          expect(sessions, hasLength(2));
          return result;
        }

        final creates = await race(() => store.create());
        expect(creates.last, creates.first);
        final created = await snapshot();
        expect(created[layout.identity], hasLength(1));
        expect(created[layout.revision], hasLength(1));
        expect(await store.create(), creates.first);
        expect(await snapshot(), created);
        final edits = await race(() => store.revise(creates.first));
        expect(edits.last, edits.first);
        expect(edits.first.statementId, creates.first.statementId);
        expect(edits.first.revisionId, isNot(creates.first.revisionId));
        final revised = await snapshot();
        expect(revised[layout.identity], hasLength(1));
        expect(revised[layout.revision], hasLength(2));
        expect(await store.revise(creates.first), edits.first);
        expect(await snapshot(), revised);
        expect(
          (await store.current(creates.first))!.revisionId,
          edits.first.revisionId,
        );
      },
    );

    test(
      'Request association is optional, revision-local and cleared on hard deletion',
      () async {
        await rejectsAtPort(
          _foreignKey,
          () => store.create(request: 'Bmissing00001'),
        );
        final linked = await store.create(request: _request);
        expect((await store.current(linked))!.requestId, _request);
        final next = await store.revise(linked);
        expect((await store.revision(next))!.requestId, isNull);
        expect((await store.revision(linked))!.requestId, _request);
        final deleted = await pg.execute(
          "DELETE FROM public.beacon WHERE id = '$_request' RETURNING id",
        );
        expect(deleted.single.single, _request);
        final cleared = (await store.revision(linked))!;
        expect(cleared.requestId, isNull);
        expect(cleared.text, _wording);
        expect((await store.current(linked))!.text, _second);
      },
    );

    Future<void> erase(String id) async {
      expect(await _erasure(db, fresh.databaseEnv).deleteById(id: id), isTrue);
      expect(
        await pg.execute('SELECT id FROM public."user" WHERE id = \'$id\''),
        isEmpty,
      );
    }

    for (final (person, role) in [(_a, 'author'), (_b, 'subject')]) {
      test(
        'erasing the $role removes both directions and keeps unrelated history intact',
        () async {
          final unrelated = await store.create(
            author: _c,
            subject: _d,
            text: 'Unaffected',
          );
          await store.decide(unrelated, 'approved');
          await store.respond(unrelated, 'Keep this');
          final keep = await snapshot();
          final removed = <StatementIds>[];
          final secrets = <String>[];
          for (final (from, to) in [(_a, _b), (_b, _a)]) {
            final text = 'Erased statement from $from';
            final note = 'Confidential response to $from';
            final edit = 'Erased revision by $from';
            secrets.addAll([text, note, edit]);
            final first = await store.create(
              author: from,
              subject: to,
              text: text,
              request: _request,
            );
            await store.decide(first, 'approved');
            await store.respond(first, note);
            expect(await store.response(first, from), note);
            expect((await store.revision(first))!.requestId, _request);
            final next = await store.revise(first, author: from, text: edit);
            await store.decide(next, 'declined');
            removed.addAll([first, next]);
          }
          final before = await snapshot();
          for (final secret in secrets) {
            expect(
              before.values.expand((r) => r).any((r) => r.contains(secret)),
              isTrue,
            );
          }
          await erase(person);
          final after = await snapshot();
          for (final table in added) {
            for (final secret in secrets) {
              expect(
                after[table]!.any((r) => r.contains(secret)),
                isFalse,
                reason: table,
              );
            }
          }
          expect(after, keep);
          for (final ids in removed) {
            expect(await store.current(ids), isNull);
            expect(await store.revision(ids), isNull);
            expect(await store.response(ids, _a), isNull);
            expect(await store.response(ids, _b), isNull);
          }
          expect(await store.response(unrelated, _c), 'Keep this');
        },
      );
    }

    test('an account with no statements can still be erased', () async {
      final before = await snapshot();
      expect(before.values, everyElement(isEmpty));
      await erase(_b);
      expectStorage();
      expect(await snapshot(), before);
    });

    for (final (source, label) in [
      (_a, 'author'),
      (_b, 'subject'),
      (null, 'statement'),
    ]) {
      test(
        'only moderation can read both report copies after deleting the $label',
        () async {
          final ids = await store.create();
          await store.decide(ids, 'declined');
          await store.respond(ids, _note);
          final ordinary = (await store.current(ids))!;
          expect(ordinary.text, _wording);
          expect(await store.response(ids, _a), _note);
          final moderation = _Moderation(store);
          final copies = <String, StatementEvidence>{};
          for (final (kind, text) in [
            ('statement', _wording),
            ('response', _note),
          ]) {
            final id = await moderation.save(ids, kind);
            final copy = (await moderation.read(id))!;
            expect(copy.revisionId, ids.revisionId);
            expect(copy.kind, kind);
            expect(copy.text, text);
            expect(copy.createdAt.isAfter(DateTime.utc(2000)), isTrue);
            copies[id] = copy;
          }
          expect(copies, hasLength(2));
          // The source text is legitimately readable; it must not appear
          // twice or be accompanied by the copy or the other source text.
          for (final read in [
            await store.current(ids),
            await store.revision(ids),
          ]) {
            _expectSameRevision(read!, ordinary);
            _expectPrivateTextAbsent(read, [_note, ...copies.keys]);
          }
          expect(await store.response(ids, _a), _note);
          expect(await store.response(ids, _b), isNull);
          expect(await store.response(ids, _c), isNull);
          // A copy must not be addressable by any ordinary lookup, even
          // when its opaque ID is already known to the original author.
          for (final id in copies.keys) {
            for (final lookup in <Future<Object?> Function()>[
              () => store.port.readCurrent(id),
              () => store.port.readRevision(id),
              for (final viewer in [_a, _b, _c])
                () => store.port.readResponse(revisionId: id, viewerId: viewer),
            ]) {
              try {
                expect(await lookup(), isNull);
              } on ExceptionBase catch (error) {
                expect(
                  error,
                  anyOf(
                    isA<IdWrongException>(),
                    isA<IdNotFoundException>(),
                    isA<UnauthorizedException>(),
                  ),
                );
              }
            }
          }
          final reports = (await snapshot())[layout.report];
          expect(reports, hasLength(2));
          if (source == null) {
            await pg.execute(
              '''DELETE FROM public."${layout.identity}" WHERE "${layout.statementId}" = '${ids.statementId}' ''',
            );
          } else {
            await erase(source);
          }
          final after = await snapshot();
          expect(after[layout.report], reports);
          for (final table in added.where((t) => t != layout.report)) {
            expect(after[table], isEmpty, reason: table);
          }
          expect(await store.current(ids), isNull);
          expect(await store.revision(ids), isNull);
          for (final viewer in [_a, _b, _c]) {
            expect(await store.response(ids, viewer), isNull);
          }
          for (final entry in copies.entries) {
            final kept = (await moderation.read(entry.key))!;
            expect(kept.revisionId, entry.value.revisionId);
            expect(kept.text, entry.value.text);
            expect(kept.kind, entry.value.kind);
            expect(kept.createdAt, entry.value.createdAt);
          }
        },
      );
    }

    test(
      'worker expires 91-day notes and reports, keeps 89-day rows and all decisions on both runs',
      () async {
        // Fix both ages against one instant, not two wall-clock reads. Seed
        // at insertion so this works even for append-only review records.
        final now = DateTime.timestamp();
        final moderation = _Moderation(store);
        final revisions = <int, StatementIds>{};
        final reports = <int, List<String>>{};
        for (final days in [89, 91]) {
          final ids = await store.create(key: 'age-$days');
          revisions[days] = ids;
          await store.decide(ids, 'approved');
          final created = now.subtract(Duration(days: days));
          await _atCreationTime(pg, layout, created, () async {
            await store.respond(ids, 'Note $days');
            reports[days] = [
              for (final kind in ['statement', 'response'])
                await moderation.save(ids, kind),
            ];
          });
          expect(await store.response(ids, _a), 'Note $days');
          for (final id in reports[days]!) {
            final copy = (await moderation.read(id))!;
            expect(
              copy.createdAt.toUtc().difference(created).abs(),
              lessThan(const Duration(seconds: 1)),
            );
          }
        }
        final before = await snapshot();
        expect(before[layout.response], hasLength(2));
        expect(before[layout.report], hasLength(4));
        for (final table in [
          layout.identity,
          layout.revision,
          layout.decision,
        ]) {
          expect(before[table], hasLength(2));
        }
        // TaskWorkerCase.tick() calls runIfDue on every job. A fresh worker
        // starts every last-run time at the Unix epoch, so even a daily job
        // is due on its first pass. Do not assume it runs on every tick.
        final worker = await getIt.getAsync<TaskWorkerCase>();
        await worker.tick();
        final after = await snapshot();
        expect(after[layout.response], hasLength(1));
        expect(after[layout.report], hasLength(2));
        expect(await store.response(revisions[91]!, _a), isNull);
        expect(await store.response(revisions[89]!, _a), 'Note 89');
        for (final id in reports[91]!) {
          expect(await moderation.read(id), isNull);
        }
        for (final id in reports[89]!) {
          expect(
            (await moderation.read(id))!.revisionId,
            revisions[89]!.revisionId,
          );
        }
        for (final table in [
          layout.identity,
          layout.revision,
          layout.decision,
        ]) {
          expect(after[table], before[table]);
        }
        // A second tick of the same instance could skip the job on cadence.
        await getIt.resetLazySingleton<TaskWorkerCase>();
        final restarted = await getIt.getAsync<TaskWorkerCase>();
        expect(restarted, isNot(same(worker)));
        await restarted.tick();
        expect(await snapshot(), after);
      },
    );
  });
}

// docs/plans/capability-alloy.md §D01 describes data roles, not SQL names.
// A single disposable round trip identifies tables and columns by the values
// actually stored. No writes in a test depend on a guessed SQL identifier.
final class _Layout {
  late final String identity;
  late final String revision;
  late final String decision;
  late final String response;
  late final String report;
  late final String current;
  late final String statementId;
  late final String revisionId;
  late final String revisionOwner;
  late final String text;
  late final String ordinal;
  late final String? key;
  late final String Function(StatementIds, String) insertDecision;
  late final String Function(StatementIds, String) insertResponse;

  static Future<_Layout> discover(
    Connection pg,
    List<String> tables,
    _Store store,
  ) async {
    const submission = 'layout-submission';
    final ids = await store.create(key: submission);
    // A decline leaves only the current head pointing to this revision,
    // so the sample can distinguish it from the publication pointer.
    await store.decide(ids, 'declined');
    await store.respond(ids, _note);
    final rows = await _rows(pg, tables);
    final sample = {
      for (final entry in rows.entries)
        if (entry.value.length == 1)
          entry.key: jsonDecode(entry.value.single) as Map<String, Object?>,
    };
    String withValues(List<String> values) => sample.keys.singleWhere(
      (table) => values.every(sample[table]!.containsValue),
    );
    String column(String table, Object value) =>
        sample[table]!.entries.singleWhere((entry) => entry.value == value).key;

    final schema = _Layout()
      ..identity = withValues([ids.statementId, ids.revisionId, _a, _b])
      ..revision = withValues([ids.revisionId, _wording])
      ..decision = withValues([ids.revisionId, 'declined'])
      ..response = withValues([ids.revisionId, _note]);
    final revision = schema.revision;
    schema
      ..statementId = column(schema.identity, ids.statementId)
      ..current = column(schema.identity, ids.revisionId)
      ..revisionId = column(revision, ids.revisionId)
      ..revisionOwner = column(revision, ids.statementId)
      ..text = column(revision, _wording)
      ..ordinal = column(revision, 1)
      ..key = sample[revision]!.containsValue(submission)
          ? column(revision, submission)
          : null;

    String Function(StatementIds, String) insert(
      String table,
      String sampleValue,
    ) {
      final owner = column(table, ids.statementId);
      final version = column(table, ids.revisionId);
      final value = column(table, sampleValue);
      return (pair, input) =>
          '''
INSERT INTO public."$table" ("$owner", "$version", "$value")
VALUES ('${pair.statementId}', '${pair.revisionId}', '$input')
''';
    }

    schema
      ..insertDecision = insert(schema.decision, 'declined')
      ..insertResponse = insert(schema.response, _note);
    final copyId = await _Moderation(store).save(ids, 'response');
    final copied = await _rows(pg, tables);
    schema.report = tables.singleWhere(
      (t) =>
          copied[t]!.any((row) => row.contains(copyId) && row.contains(_note)),
    );
    expect({
      schema.identity,
      revision,
      schema.decision,
      schema.response,
      schema.report,
    }, hasLength(5));
    return schema;
  }
}

Future<Set<String>> publicTableNames(Connection pg) async => {
  for (final row in await pg.execute(
    "SELECT tablename FROM pg_tables WHERE schemaname = 'public'",
  ))
    row.single! as String,
};

Future<_Rows> _rows(Connection pg, Iterable<String> tables) async => {
  for (final table in tables)
    table: [
      for (final row in await pg.execute(
        'SELECT to_jsonb(t)::text FROM public."$table" t ORDER BY 1',
      ))
        row.single! as String,
    ],
};

Future<Result> statementTableSchema(Connection pg, String table) =>
    pg.execute('''
SELECT 'column', attname::text, concat_ws('|',attnum,format_type(atttypid,atttypmod),
       attnotnull,attidentity,attgenerated,pg_get_expr(adbin,adrelid))
FROM pg_attribute LEFT JOIN pg_attrdef ON attrelid = adrelid AND attnum = adnum
WHERE attrelid = 'public."$table"'::regclass AND attnum > 0 AND NOT attisdropped
UNION ALL
SELECT 'constraint', conname, pg_get_constraintdef(oid) FROM pg_constraint
WHERE conrelid = 'public."$table"'::regclass
UNION ALL
SELECT 'index', indexname, indexdef FROM pg_indexes
WHERE schemaname = 'public' AND tablename = '$table'
UNION ALL
SELECT 'trigger', tgname, tgenabled::text || pg_get_triggerdef(oid) FROM pg_trigger
WHERE tgrelid = 'public."$table"'::regclass AND NOT tgisinternal
ORDER BY 1, 2
''');

Future<void> _seedPeopleAndRequest(Connection pg) async {
  var slot = 0;
  for (final id in [_a, _b, _c, _d]) {
    await pg.execute(
      Sql.named('''
INSERT INTO public."user" (id, display_name, public_key) VALUES (@id, @id, @key)
ON CONFLICT (id) DO NOTHING
'''),
      parameters: {'id': id, 'key': pgTestPublicKey('statement', ++slot)},
    );
  }
  await pg.execute('''
INSERT INTO public.beacon (id, user_id, title, description, published_at)
VALUES ('$_request', '$_d', 'Help with setup', '', now()) ON CONFLICT (id) DO NOTHING
''');
}

Future<void> _seedLegacy(Connection pg) async {
  await _seedPeopleAndRequest(pg);
  await pg.executeWithOwnerScopes(
    [_a],
    '''
INSERT INTO public.person_note (owner_id, subject_user_id, body)
VALUES ('$_a', '$_b', 'Personal reminder')
''',
  );
  await seedLegacyLabel(pg, subject: _b, observer: _d, request: _request);
}

/// Shared pre-upgrade fixture: this label must never become a statement.
Future<void> seedLegacyLabel(
  Connection pg, {
  required String subject,
  required String observer,
  required String request,
}) async {
  await pg.execute('''
INSERT INTO public.person_capability_event
  (id, subject_user_id, observer_user_id, tag_slug, source_type, beacon_id)
VALUES ('CEstatement001', '$subject', '$observer', 'plumbing', 3, '$request')
''');
}

UserErasureCase _erasure(TenturaDb db, Env env) {
  final logger = Logger('StatementErasure');
  return buildUserErasureTestStack(
    db: db,
    userRepository: buildDefaultUserRepository(db),
    lifecycleEffects: BeaconLifecycleEffectsCase(
      BeaconHierarchyOutboxRepository(db),
      env: env,
      logger: logger,
    ),
    attention: TransactionalAttentionCase(
      MutatingUnitOfWork(db),
      AttentionDispatchRepository(db, logger),
    ),
    logger: logger,
  ).erasureCase;
}

class _Store {
  final port = getIt<StatementRepositoryPort>();

  Future<StatementIds> create({
    String author = _a,
    String subject = _b,
    String text = _wording,
    String key = 'create',
    String? request,
  }) => port.create(
    authorId: author,
    subjectId: subject,
    text: text,
    submissionKey: key,
    requestId: request,
  );

  Future<StatementIds> revise(
    StatementIds ids, {
    String author = _a,
    String text = _second,
  }) => port.revise(
    statementId: ids.statementId,
    authorId: author,
    text: text,
    submissionKey: 'revise',
  );

  Future<StatementRevisionView?> current(StatementIds ids) =>
      port.readCurrent(ids.statementId);

  Future<StatementRevisionView?> revision(StatementIds ids) =>
      port.readRevision(ids.revisionId);

  Future<void> decide(StatementIds ids, String outcome) => port.decide(
    statementId: ids.statementId,
    revisionId: ids.revisionId,
    decision: outcome,
  );

  Future<void> respond(StatementIds ids, String text) => port.respond(
    statementId: ids.statementId,
    revisionId: ids.revisionId,
    text: text,
  );

  Future<String?> response(StatementIds ids, String viewer) =>
      port.readResponse(revisionId: ids.revisionId, viewerId: viewer);

  Future<void> withdraw(StatementIds ids, String actor) =>
      port.withdraw(statementId: ids.statementId, actorId: actor);
}

// The Flutter workspace analyzer does not expose dart:mirrors. Inspect the
// public contract with the analyzer and exercise the real values via typed DI.
final _contract = parseString(
  content: File(
    'lib/domain/port/statement_repository_port.dart',
  ).readAsStringSync(),
).unit.declarations.whereType<ClassDeclaration>();

Iterable<ClassMember> _members(String name) => _contract
    .singleWhere(
      (c) => c.namePart.typeName.lexeme == name,
    )
    .body
    .members;

class _Moderation {
  _Moderation(_Store store) {
    expect(store.port, isNot(isA<StatementModerationPort>()));
    expect(port, isNot(same(store.port)));
    final methods = _members(
      'StatementRepositoryPort',
    ).whereType<MethodDeclaration>();
    expect(methods, isNotEmpty);
    for (final method in methods) {
      final name = method.name.lexeme;
      expect(
        method.returnType?.toSource(),
        isNot(contains('StatementEvidence')),
        reason: 'Moderation result on statement port: $name',
      );
      final args = method.parameters?.parameters;
      if (args != null && args.length == 1) {
        expect(
          args.single.name?.lexeme,
          isNot(
            matches(
              RegExp(
                r'^(?:(?:report)?copy|report)?(?:id)?$',
                caseSensitive: false,
              ),
            ),
          ),
          reason: 'Copy lookup on statement port: $name',
        );
      }
    }
  }
  final port = getIt<StatementModerationPort>();

  Future<String> save(StatementIds ids, String kind) =>
      port.saveCopy(revisionId: ids.revisionId, kind: kind);

  Future<StatementEvidence?> read(String id) => port.readCopy(id);
}

void _expectSameRevision(
  StatementRevisionView actual,
  StatementRevisionView expected,
) {
  expect(actual.statementId, expected.statementId);
  expect(actual.revisionId, expected.revisionId);
  expect(actual.authorId, expected.authorId);
  expect(actual.subjectId, expected.subjectId);
  expect(actual.text, expected.text);
  expect(actual.revisionNumber, expected.revisionNumber);
  expect(actual.requestId, expected.requestId);
  expect(actual.decision, expected.decision);
  expect(actual.decidedAt, expected.decidedAt);
  expect(actual.withdrawnAt, expected.withdrawnAt);
}

void _expectPrivateTextAbsent(
  StatementRevisionView read,
  List<String> secrets,
) {
  // Check real values, including the complete review record. Fail closed if
  // the projection grows a public field or getter we are not inspecting.
  final values = <String, Object?>{
    'statementId': read.statementId,
    'revisionId': read.revisionId,
    'authorId': read.authorId,
    'subjectId': read.subjectId,
    'text': read.text,
    'revisionNumber': read.revisionNumber,
    'requestId': read.requestId,
    'withdrawnAt': read.withdrawnAt,
    'review': read.review,
    'decision': read.decision,
    'decidedAt': read.decidedAt,
  };
  final members = _members('StatementRevisionView');
  final properties = [
    for (final field in members.whereType<FieldDeclaration>())
      if (!field.isStatic)
        for (final variable in field.fields.variables) variable.name.lexeme,
    for (final method in members.whereType<MethodDeclaration>())
      if (!method.isStatic && method.isGetter) method.name.lexeme,
  ];
  expect(
    values.keys,
    unorderedEquals(properties.where((p) => !p.startsWith('_'))),
  );
  final shape = values.values.join('\n');
  expect(RegExp(RegExp.escape(read.text)).allMatches(shape), hasLength(1));
  for (final secret in secrets) {
    expect(
      shape.contains(secret),
      isFalse,
      reason: 'Confidential data in ordinary read',
    );
  }
}

// Supply the creation time *before* each insert, not by updating protected
// records. Both ports use their usual production connections and writes.
Future<void> _atCreationTime(
  Connection pg,
  _Layout layout,
  DateTime created,
  Future<void> Function() insert,
) async {
  await pg.execute(r'''
CREATE FUNCTION test_review_clock() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  NEW := jsonb_populate_record(NEW, jsonb_build_object(TG_ARGV[0], TG_ARGV[1]));
  RETURN NEW;
END $$
''');
  try {
    for (final table in [layout.response, layout.report]) {
      final timestamps = await pg.execute('''
SELECT column_name FROM information_schema.columns
WHERE table_schema = 'public' AND table_name = '$table' AND data_type LIKE 'timestamp%'
ORDER BY (column_name LIKE 'creat%') DESC, ordinal_position
''');
      final column = timestamps.first.single! as String;
      expect(column, matches(r'^[a-z_][a-z0-9_]*$'));
      await pg.execute('''
CREATE TRIGGER test_creation_time BEFORE INSERT ON public.$table
FOR EACH ROW EXECUTE FUNCTION test_review_clock('$column', '${created.toIso8601String()}')
''');
    }
    await insert();
  } finally {
    await pg.execute('DROP FUNCTION test_review_clock() CASCADE');
  }
}
