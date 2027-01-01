@Tags(['pg', 'repo-files', 'multi-connection'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
import 'dart:convert';
// The server VM supports mirrors; the Flutter workspace analyzer hides them.
// ignore: uri_does_not_exist
import 'dart:mirrors' as vm;

import 'package:clock/clock.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:postgres/postgres.dart' show ServerException;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/data/database/migration/_migrations.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';

import '../support/deny_direct_grants.dart';
import '../support/disposable_pg_target.dart';
import '../support/pg_wait.dart';
import '../support/session_database_di_harness.dart';
import '../support/statement_visibility_fixture.dart';

// The required calling contract. A test has to name what it calls, and nothing
// earlier defines these names, so this file sets them for the implementation:
//
// - StatementAuthoringCase in the library below, registered in the production
//   DI graph, with the five methods typed underneath. It is resolved at run
//   time, so that a missing command is a failed expectation.
// - Receipts and list items are classes whose public getters are all compared:
//   statementId, revisionId, subjectId, status, submittedAt and expiresAt, plus
//   text and the related Request (ID and title, or a record of both) in a list.
//
// The class of the stale-revision error is not part of it: any domain error of
// its own type will do (_isStaleRevision). Neither is storage: new tables are
// found by what the commands write.
const _useCaseLibrary =
    'package:tentura_server/domain/use_case/statement_authoring_case.dart';
const _useCaseClass = #StatementAuthoringCase;

typedef _Submit =
    Future<Object> Function({
      required String authorId,
      required String subjectId,
      required String text,
      required String submissionKey,
      String? requestId,
    });

/// A first publication has no statement ID; an edit names both the statement
/// and the revision it was based on.
typedef _Publish =
    Future<Object> Function({
      required String authorId,
      required String subjectId,
      required String text,
      required String submissionKey,
      String? requestId,
      String? statementId,
      String? baseRevisionId,
    });
typedef _Edit =
    Future<Object> Function({
      required String authorId,
      required String statementId,
      required String baseRevisionId,
      required String text,
      required String submissionKey,
      String? requestId,
    });
typedef _Withdraw =
    Future<void> Function({
      required String authorId,
      required String statementId,
    });
typedef _ListOwn = Future<List<Object>> Function({required String authorId});

final class _Commands {
  _Commands(Object useCase) : _useCase = vm.reflect(useCase);

  final vm.InstanceMirror _useCase;
  Object? _method(Symbol name) => _useCase.getField(name).reflectee as Object?;

  late final _Submit submit = _method(#submit)! as _Submit;
  late final _Publish publish = _method(#publish)! as _Publish;
  late final _Edit edit = _method(#edit)! as _Edit;
  late final _Withdraw withdraw = _method(#withdraw)! as _Withdraw;
  late final _ListOwn listOwn = _method(#listOwn)! as _ListOwn;
}

/// Storage that the commands build on and that already exists.
const _statementTables = [
  'attributed_statement',
  'statement_revision',
  'statement_decision',
  'statement_reservation',
];

const _wording = 'Restored our archive.';
const _rewording = 'Catalogued our archive.';
const _unknownUser = 'U0123456789ab';
const _deletedUser = 'Uba9876543210';
const _phantom = 'PH0123456789ab';
const _unknownStatement = 'S0123456789ab';
const _unknownRequest = 'B0123456789ab';
const _shared = (id: 'Bshared000001', title: 'Restore the archive');
const _other = (id: 'Bshared000002', title: 'Confidential event');
const _tick = Duration(microseconds: 1);
final _start = DateTime.utc(2026, 1, 31, 16, 45);
final _others = [for (var i = 10; i < 72; i++) 'Urecipient0$i'];

DateTime _day(int days) => _start.add(Duration(days: days));

enum _Subject {
  visible,
  approved,
  declined,
  blockedByAuthor,
  blockedBySubject,
  invisible,
  unknown,
  deleted,
  phantom,
}

/// Everything a command or list item tells the author, by public getter.
final class _Shown {
  _Shown(Object value) : fields = _publicFields(value);

  final Map<String, Object?> fields;
  String get statementId => fields['statementId']! as String;
  String get revisionId => fields['revisionId']! as String;
  String get subjectId => fields['subjectId']! as String;
  Object? get status => fields['status'];
  Object? get text => fields['text'];
  Object? get submittedAt => fields['submittedAt'];
  Object? get expiresAt => fields['expiresAt'];

  static Map<String, Object?> _publicFields(Object value) {
    const ignored = {#hashCode, #runtimeType, #copyWith};
    final instance = vm.reflect(value);
    return {
      for (final member in instance.type.instanceMembers.values)
        if (member.isGetter &&
            !member.isPrivate &&
            !ignored.contains(member.simpleName))
          vm.MirrorSystem.getName(member.simpleName): _plain(
            instance.getField(member.simpleName).reflectee as Object?,
          ),
    };
  }

  static Object? _plain(Object? value) {
    if (value is DateTime) return value.toUtc();
    return value is Enum ? value.name : value;
  }
}

/// Replace row and subject identity but keep its shape and repetition, so an
/// ID in an unusual format still distinguishes one case from another.
final class _Anonymizer {
  _Anonymizer(String subjectId) {
    _names[subjectId] = '<subject>';
  }

  final _names = <String, String>{};

  String text(Object? value) {
    var result = '$value';
    for (final MapEntry(:key, value: name) in _names.entries) {
      result = result.replaceAll(key, name);
    }
    return result;
  }

  Map<String, String> shown(_Shown value) {
    for (final id in [value.statementId, value.revisionId]) {
      _names.putIfAbsent(
        id,
        () => '<${id[0]} of ${id.length} #${_names.length}>',
      );
    }
    return value.fields.map((name, field) => MapEntry(name, text(field)));
  }

  String error(Object? error) {
    expect(error, isA<ExceptionBase>(), reason: 'Expected a rejection');
    final rejection = error! as ExceptionBase;
    return text(
      '${rejection.runtimeType} ${rejection.code.codeNumber} $rejection',
    );
  }
}

/// A domain rejection the author can tell from the other reasons an edit fails:
/// an unknown statement, a reused key or invalid link, and a rate limit.
final Matcher _isStaleRevision = isA<ExceptionBase>().having(
  (error) => error.runtimeType,
  'type',
  isNot(
    anyOf(
      ExceptionBase,
      UnspecifiedException,
      IdNotFoundException,
      IdWrongException,
      RateLimitedException,
    ),
  ),
);

/// SQLSTATE raised only by the trigger of `whileRefusingInserts`.
const _refusedState = 'TT001';

/// The command reached the refused insert and passed on that very error.
final Matcher _failsToCommit = throwsA(
  isA<ServerException>().having((e) => e.code, 'SQLSTATE', _refusedState),
);

/// Leaf values of a JSON row by path, whichever columns hold them.
Map<String, Object?> _leaves(Object? value, [String path = '']) =>
    switch (value) {
      final Map<String, Object?> map => {
        for (final MapEntry(:key, value: field) in map.entries)
          ..._leaves(field, '$path/$key'),
      },
      _ => {path: value},
    };

/// The command's value or its domain rejection. Infrastructure errors escape.
Future<Object?> _outcome(Future<Object?> Function() command) async {
  try {
    return await command();
  } on ExceptionBase catch (error) {
    return error;
  }
}

void main() {
  late StatementVisibilityFixture f;
  late MutatingUnitOfWorkPort unitOfWork;
  // Everything the snapshots compare: known statement tables and every table
  // created since, whatever it is called.
  late Set<String> storage;
  var sequence = 0;
  final overlong = '🙂' * 2049;

  Future<Set<String>> publicTables() async => {
    for (final row in await f.pg.execute(
      "SELECT tablename FROM pg_tables WHERE schemaname = 'public'",
    ))
      row.single! as String,
  };

  setUpAll(() async {
    final session = await setUpDisposablePgWriter(
      target: DisposablePgTarget.fromNamedEnvironment(
        envVarName: 'TENTURA_STATEMENT_AUTHORING_TEST_DB',
        defaultNamePrefix: 'tentura_test_statement_authoring',
        useDevBindings: true,
      ),
      lastInclusiveVersion: _reservationStorageVersion(),
    );
    final previousWarning = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    addTearDown(
      () =>
          driftRuntimeOptions.dontWarnAboutMultipleDatabases = previousWarning,
    );
    // Reads and review decisions use a separate connection pool from the
    // commands, so they can only observe committed state.
    f = StatementVisibilityFixture(session);
    addTearDown(
      () => tearDownDisposablePgWriter(session: session, drift: f.db),
    );
    final before = await publicTables();
    expect(before, containsAll(_statementTables));
    await migrateDbSchema(f.pg);
    storage = {
      ..._statementTables,
      ...(await publicTables()).difference(before),
    };
    // Reciprocal explicit trust alone decides visibility here. Real scores
    // have their own serial suite.
    await f.pg.execute('DROP EXTENSION IF EXISTS pgmer2 CASCADE');
    await f.pg.execute(
      'DROP FUNCTION IF EXISTS public.mr_mutual_scores(text, text)',
    );
    addTearDown(() async {
      getIt.skipDoubleRegistration = false;
      await getIt.reset();
    });
    await configureSessionDatabaseTestGraph(session.target.databaseEnv);
    addTearDown(getIt<TenturaDb>().close);
    unitOfWork = getIt<MutatingUnitOfWorkPort>();
  });

  Future<void> reset() async {
    await f.reset();
    // Storage for unavailable references need not have a user foreign key.
    await f.pg.execute(
      'TRUNCATE ${storage.map((t) => 'public."$t"').join(', ')} CASCADE',
    );
    await f.insertUsers(_others);
  }

  setUp(reset);

  _Commands commands() {
    final library =
        vm.currentMirrorSystem().libraries[Uri.parse(
          _useCaseLibrary,
        )];
    final type = library?.declarations[_useCaseClass] as vm.ClassMirror?;
    if (type == null) {
      fail(
        'Statement author commands are not available: the server DI graph has '
        'no StatementAuthoringCase ($_useCaseLibrary).',
      );
    }
    final registered = type.reflectedType as Type;
    return _Commands(getIt.get<Object>(type: registered));
  }

  Future<T> at<T>(DateTime time, Future<T> Function() body) =>
      withClock(Clock.fixed(time), body);

  Future<_Shown> submit(
    String subject, {
    DateTime? time,
    String author = a,
    String? key,
    String text = _wording,
    String? request,
  }) => at(
    time ?? _start,
    () async => _Shown(
      await commands().submit(
        authorId: author,
        subjectId: subject,
        text: text,
        submissionKey: key ?? 'submission-${++sequence}',
        requestId: request,
      ),
    ),
  );

  Future<_Shown> publish({
    DateTime? time,
    String author = a,
    String? subject,
    String? key,
    String text = _wording,
    _Shown? base,
  }) => at(
    time ?? _start,
    () async => _Shown(
      await commands().publish(
        authorId: author,
        subjectId: subject ?? author,
        text: text,
        submissionKey: key ?? 'submission-${++sequence}',
        statementId: base?.statementId,
        baseRevisionId: base?.revisionId,
      ),
    ),
  );

  /// One first publication followed by edits a minute apart.
  Future<_Shown> publishSeries(int total, {_Shown? first}) async {
    var latest = first ?? await publish();
    expect(latest.status, 'published');
    for (var i = 1; i < total; i++) {
      final next = await publish(
        base: latest,
        time: _start.add(Duration(minutes: i)),
        text: 'Wording ${i + 1}',
      );
      expect(next.status, 'published');
      expect(next.revisionId, isNot(latest.revisionId));
      latest = next;
    }
    return latest;
  }

  Future<_Shown> edit(
    _Shown base, {
    DateTime? time,
    String author = a,
    String? statementId,
    String? key,
    String text = _rewording,
    String? request,
  }) => at(
    time ?? _day(7),
    () async => _Shown(
      await commands().edit(
        authorId: author,
        statementId: statementId ?? base.statementId,
        baseRevisionId: base.revisionId,
        text: text,
        submissionKey: key ?? 'submission-${++sequence}',
        requestId: request,
      ),
    ),
  );

  Future<void> withdraw(
    _Shown statement, {
    required DateTime time,
    String author = a,
  }) => at(
    time,
    () => commands().withdraw(
      authorId: author,
      statementId: statement.statementId,
    ),
  );

  Future<List<_Shown>> listOwn({String author = a, DateTime? time}) => at(
    time ?? _start,
    () async => [
      for (final item in await commands().listOwn(authorId: author))
        _Shown(item),
    ],
  );

  Future<void> decide(
    _Shown statement,
    String decision, {
    DateTime? time,
  }) => at(
    time ?? _start,
    () => f.store.decide(
      statementId: statement.statementId,
      revisionId: statement.revisionId,
      decision: decision,
    ),
  );

  Candidate candidate(
    _Shown revision, {
    String author = a,
    String subject = b,
  }) => (
    authorId: author,
    subjectId: subject,
    revisionId: revision.revisionId,
  );

  Future<void> expectDiscovered(
    List<_Shown> revisions,
    List<_Shown> expected, {
    String subject = b,
  }) => f.expectRead(
    c,
    [for (final r in revisions) candidate(r, subject: subject)],
    [for (final r in expected) candidate(r, subject: subject)],
  );

  Future<void> everyoneSeesEachOther() async {
    for (final (left, right) in requiredPairs) {
      await f.trust(left, right);
    }
  }

  Future<Map<String, List<String>>> snapshot() async => {
    for (final table in storage)
      table: [
        for (final row in await f.pg.execute(
          'SELECT to_jsonb(t)::text FROM public."$table" t ORDER BY 1',
        ))
          row.single! as String,
      ],
  };

  Future<int> count(String table) async {
    final rows = await f.pg.execute(
      'SELECT count(*)::integer FROM public."$table"',
    );
    return rows.single.single! as int;
  }

  Future<void> expectStored({
    required int statements,
    required int revisions,
    required int reservations,
    int decisions = 0,
  }) async {
    expect(
      {
        'statements': await count('attributed_statement'),
        'revisions': await count('statement_revision'),
        'reservations': await count('statement_reservation'),
        'decisions': await count('statement_decision'),
      },
      {
        'statements': statements,
        'revisions': revisions,
        'reservations': reservations,
        'decisions': decisions,
      },
    );
  }

  Future<List<Object?>> userIds() async => [
    for (final row in await f.pg.execute(
      'SELECT id FROM public."user" ORDER BY id',
    ))
      row.single,
  ];

  Future<Map<String, int>> rowCounts() async {
    final rows = await f.pg.execute(
      [
        for (final table in await publicTables())
          "SELECT '$table', count(*)::integer FROM public.\"$table\"",
      ].join(' UNION ALL '),
    );
    return {for (final row in rows) row[0]! as String: row[1]! as int};
  }

  /// Rows added to each table by [body].
  Future<Map<String, int>> growth(Future<void> Function() body) async {
    final before = await rowCounts();
    await body();
    final after = await rowCounts();
    return {
      for (final MapEntry(key: table, value: rows) in after.entries)
        if (rows != before[table]) table: rows - (before[table] ?? 0),
    };
  }

  String? changeRecords;

  /// The table of change records, recognized by its behaviour: apart from the
  /// statements themselves it is the one table that gains exactly one row for
  /// every kind of command. Leaves the database as [reset] does.
  Future<String> changeTable() async {
    await reset();
    if (changeRecords case final known?) return known;
    late _Shown submitted;
    late _Shown edited;
    final grown = [
      await growth(() async => submitted = await submit(b)),
      await growth(publish),
      await growth(() async => edited = await edit(submitted)),
      await growth(() => withdraw(edited, time: _day(8))),
    ];
    final recording = {
      for (final table in grown.first.keys)
        if (!_statementTables.contains(table) &&
            grown.every((rows) => rows[table] == 1))
          table,
    };
    expect(
      recording,
      hasLength(1),
      reason:
          'Expected one table with one change record per command. '
          'Rows added by submit, publish, edit and withdraw: $grown',
    );
    storage.add(recording.single);
    await reset();
    return changeRecords = recording.single;
  }

  Future<void> expectMutuallyVisible(
    String left,
    String right, {
    required bool visible,
  }) async {
    for (final (viewer, peer) in [(left, right), (right, left)]) {
      expect(
        await f.people.mutuallyVisiblePeerIds(
          viewerId: viewer,
          peerIds: [peer],
          context: '',
        ),
        visible ? {peer} : isEmpty,
        reason: '${label(viewer)} seeing ${label(peer)}',
      );
    }
  }

  /// How many of thirty-one fresh subjects the author can still write about.
  Future<int> allowance(DateTime time, {int skip = 0}) async {
    for (final (used, person) in _others.skip(skip).take(31).indexed) {
      try {
        // Distinct times keep the order of the own list deterministic.
        await submit(person, time: time.add(Duration(seconds: used + 1)));
      } on RateLimitedException {
        return used;
      }
    }
    return 31;
  }

  Future<String> insertPhantom() async {
    await f.pg.executeWithOwnerScopes(
      [a],
      '''
INSERT INTO public.phantom (id, owner_id, display_name)
VALUES ('$_phantom', '$a', 'Alex Example')
''',
    );
    return _phantom;
  }

  Future<String> insertDeletedUser() async {
    await f.insertUsers([_deletedUser]);
    await f.pg.execute(
      'DELETE FROM public."user" WHERE id = \'$_deletedUser\'',
    );
    return _deletedUser;
  }

  Future<void> shareRequest(({String id, String title}) request) async {
    await f.pg.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, is_discoverable, published_at)
VALUES ('${request.id}', '$d', '${request.title}', '',
        ${BeaconKind.request.value}, ${BeaconStatus.open.smallintValue}, false, now())
''');
    for (final person in [a, b]) {
      await f.pg.execute('''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
VALUES ('${request.id}', '$person', ${BeaconParticipantRoleBits.helper}, ${RoomAccessBits.admitted})
''');
    }
  }

  void expectLink(_Shown item, ({String id, String title})? request) {
    final values = '${item.fields}';
    for (final link in [_shared, _other]) {
      expect(
        values,
        link == request ? contains(link.id) : isNot(contains(link.id)),
      );
      if (link != request) expect(values, isNot(contains(link.title)));
    }
  }

  /// Run [body] while PostgreSQL refuses every insert into [table].
  Future<void> whileRefusingInserts(
    String table,
    Future<void> Function() body,
  ) async {
    await f.pg.execute('''
CREATE OR REPLACE FUNCTION public.refuse_test_insert() RETURNS trigger
LANGUAGE plpgsql AS \$\$ BEGIN
  RAISE EXCEPTION 'refused by the test' USING ERRCODE = '$_refusedState';
END \$\$
''');
    await f.pg.execute('''
CREATE TRIGGER refuse_test_insert BEFORE INSERT ON public."$table"
FOR EACH ROW EXECUTE FUNCTION public.refuse_test_insert()
''');
    try {
      await body();
    } finally {
      await f.pg.execute(
        'DROP TRIGGER refuse_test_insert ON public."$table"',
      );
    }
  }

  /// Hold [first] uncommitted, start [second] on another connection and
  /// release only when it waits for the first one or has already finished.
  Future<(Object?, Object?)> overlap(
    Future<Object?> Function() first,
    Future<Object?> Function() second,
  ) async {
    final entered = Completer<void>();
    final release = Completer<void>();
    final leading = _outcome(
      () => unitOfWork.run(
        actorUserId: a,
        action: () async {
          final result = await first();
          entered.complete();
          await release.future;
          return result;
        },
      ),
    );
    await Future.any([entered.future, leading]).timeout(kStableStateWait);
    if (!entered.isCompleted) {
      fail('The first command was rejected: ${await leading}');
    }
    var finished = false;
    final trailing = _outcome(second).whenComplete(() => finished = true);
    try {
      final waited = Stopwatch()..start();
      while (!finished) {
        final blocked = await f.pg.execute('''
SELECT EXISTS (SELECT 1 FROM pg_stat_activity
  WHERE datname = current_database() AND cardinality(pg_blocking_pids(pid)) > 0)
''');
        if (blocked.single.single! as bool) break;
        if (waited.elapsed > kStableStateWait) {
          fail('The second command neither waited nor finished');
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    } finally {
      release.complete();
    }
    return (
      await leading.timeout(kCompletionWait),
      await trailing.timeout(kCompletionWait),
    );
  }

  group('submitting about another person', () {
    for (final visible in [true, false]) {
      test(
        'without collaboration it is submitted and undiscoverable until approved: ${visible ? 'mutually visible' : 'invisible'} pair',
        () async {
          // One f.trust call stores the votes of both people. C sees A and B
          // either way, so only the pair differs.
          await f.trust(c, a);
          await f.trust(c, b);
          if (visible) await f.trust(b, a);
          expect(await f.people.bondPeerIds(viewerId: a), isEmpty);
          await expectMutuallyVisible(a, b, visible: visible);

          final receipt = await submit(b);

          expect(receipt.status, 'submitted');
          expect(receipt.subjectId, b);
          expect(receipt.submittedAt, _start);
          expect(receipt.expiresAt, _day(30));
          final stored = (await f.store.readCurrent(receipt.statementId))!;
          expect(stored.revisionId, receipt.revisionId);
          expect(stored.authorId, a);
          expect(stored.subjectId, b);
          expect(stored.text, _wording);
          expect(stored.revisionNumber, 1);
          expect(stored.requestId, isNull);
          expect(stored.withdrawnAt, isNull);
          expect(stored.decision, isNull);
          await expectDiscovered([receipt], []);
          // Prove that only the missing approval (and the pair's visibility)
          // kept this exact revision out of discovery.
          await decide(receipt, 'approved');
          await expectDiscovered([receipt], [if (visible) receipt]);
        },
      );
    }

    test(
      'sequential retries return the first receipt and use one daily slot',
      () async {
        final first = await submit(b, key: 'retried');
        final stored = await snapshot();
        for (var i = 1; i <= 4; i++) {
          final retry = await submit(
            b,
            key: 'retried',
            time: _start.add(Duration(minutes: i)),
          );
          expect(retry.fields, first.fields);
        }
        final reworded = await submit(
          b,
          key: 'retried',
          text: _rewording,
          time: _start.add(const Duration(minutes: 5)),
        );
        expect(reworded.fields, first.fields);
        expect(await snapshot(), stored);
        await expectStored(statements: 1, revisions: 1, reservations: 1);
        expect((await listOwn()).single.text, _wording);
        expect(await allowance(_start.add(const Duration(hours: 1))), 29);
      },
    );

    test(
      'the same key from two connections returns one receipt and one submission',
      () async {
        final changes = await changeTable();
        final (first, second) = await overlap(
          () => submit(b, key: 'retried'),
          () => submit(b, key: 'retried'),
        );
        expect((second! as _Shown).fields, (first! as _Shown).fields);
        await expectStored(statements: 1, revisions: 1, reservations: 1);
        expect(await count(changes), 1);
        expect(await allowance(_start.add(const Duration(hours: 1))), 29);
      },
    );

    test('a key cannot be reused for a different subject', () async {
      final first = await submit(b, key: 'taken');
      final stored = await snapshot();
      for (final subject in [c, _unknownUser]) {
        await expectLater(
          submit(subject, key: 'taken'),
          throwsA(isA<IdWrongException>()),
        );
        expect(await snapshot(), stored);
      }
      expect((await listOwn()).single.revisionId, first.revisionId);
    });

    for (final (name, prepare) in [
      ('an unknown user', () async => _unknownUser),
      ('a deleted account', insertDeletedUser),
      ('an unclaimed phantom', insertPhantom),
    ]) {
      test(
        '$name gets an ordinary receipt and creates no person or readable statement',
        () async {
          final registered = await submit(b);
          await reset();
          final subject = await prepare();
          final people = await userIds();

          final receipt = await submit(subject);

          expect(receipt.status, 'submitted');
          expect(
            _Anonymizer(subject).shown(receipt),
            _Anonymizer(b).shown(registered),
          );
          expect(await userIds(), people);
          expect(await count('statement_decision'), 0);
          final item = (await listOwn()).single;
          expect(item.revisionId, receipt.revisionId);
          expect(item.subjectId, subject);
          for (final (viewer, policy) in [
            (c, Access.discovery),
            (subject, Access.review),
          ]) {
            // Within the review period, so expiry cannot hide it instead.
            await at(
              _start,
              () => f.expectRead(
                viewer,
                [candidate(receipt, subject: subject)],
                [],
                policy: policy,
              ),
            );
          }
        },
      );
    }

    test(
      'claiming a phantom does not turn an earlier submission into a statement about the account',
      () async {
        await everyoneSeesEachOther();
        final receipt = await submit(await insertPhantom());
        final before = await listOwn();
        final claimed = await f.pg.executeWithOwnerScopes(
          [a, b],
          '''
UPDATE public.phantom SET merged_user_id = '$b', merged_at = now(), merge_origin = 1
WHERE id = '$_phantom' RETURNING merged_user_id
''',
        );
        expect(claimed.single.single, b);

        final about = await f.pg.execute(
          "SELECT id FROM public.attributed_statement WHERE subject_id = '$b'",
        );
        expect(about, isEmpty);
        await at(
          _start,
          () => f.expectRead(
            b,
            [candidate(receipt)],
            [],
            policy: Access.review,
          ),
        );
        await expectDiscovered([receipt], []);
        expect(
          [for (final item in await listOwn()) item.fields],
          [for (final item in before) item.fields],
        );
        // The same reads do return a submission about the claiming account.
        final real = await submit(b);
        await at(
          _start,
          () => f.expectRead(
            b,
            [candidate(receipt), candidate(real)],
            [candidate(real)],
            policy: Access.review,
          ),
        );
      },
    );
  });

  group('what the author can observe', () {
    /// One author session, from the first submission until after withdrawal.
    Future<List<Object?>> observe(_Subject kind) async {
      final subject = switch (kind) {
        _Subject.unknown => _unknownUser,
        _Subject.deleted => await insertDeletedUser(),
        _Subject.phantom => await insertPhantom(),
        _ => b,
      };
      if (subject == b && kind != _Subject.invisible) await f.trust(a, b);
      // The case the others are compared with is a mutually visible pair.
      // Blocks are checked separately from visibility and hide it as well.
      if (kind
          case _Subject.visible || _Subject.approved || _Subject.declined) {
        await expectMutuallyVisible(a, b, visible: true);
      } else if (kind == _Subject.invisible) {
        await expectMutuallyVisible(a, b, visible: false);
      }
      if (kind == _Subject.blockedByAuthor) await f.block(a, b);
      if (kind == _Subject.blockedBySubject) await f.block(b, a);
      final seen = _Anonymizer(subject);
      final log = <Object?>[];
      Future<void> list(DateTime time) async {
        final rows = <Map<String, String>>[];
        for (final item in await listOwn(time: time)) {
          final row = seen.shown(item);
          if (kind == _Subject.approved &&
              item.fields['earlierPublishedRevisionId'] != null) {
            row['earlierPublishedRevisionId'] = 'null';
          }
          rows.add(row);
        }
        log.add(rows);
      }

      Future<void> refused(Future<Object?> Function() attempt) async =>
          log.add(seen.error(await _outcome(attempt)));

      final first = await submit(subject, key: 'first');
      final retry = await submit(subject, key: 'first');
      log.addAll([seen.shown(first), seen.shown(retry)]);
      if (kind == _Subject.approved || kind == _Subject.declined) {
        await decide(first, kind.name);
      }
      final later = _start.add(const Duration(hours: 1));
      log.add(seen.shown(await submit(subject, key: 'first', time: later)));
      await list(later);
      if (kind == _Subject.declined || kind == _Subject.approved) {
        final row = (log.last! as List).single as Map<String, String>;
        expect(row['decision'], kind.name);
        // Only this explicit decision may distinguish the two histories.
        row['decision'] = 'null';
      }
      log.add(await allowance(later));
      await refused(() => submit(subject, time: _day(7), request: _shared.id));

      final revised = await edit(first, key: 'edit', time: _day(7));
      final replayed = await edit(first, key: 'edit', time: _day(8));
      final remaining = await allowance(_day(7), skip: 31);
      log.addAll([seen.shown(revised), seen.shown(replayed), remaining]);
      await list(_day(7));
      await refused(() => edit(first, time: _day(14)));
      log.add(seen.shown(await submit(subject, time: _day(14))));
      // Exhaust the remaining pair allowance before testing refusal.
      for (var i = 3; i < 15; i++) {
        await submit(subject, time: _day(14).add(Duration(seconds: i)));
      }
      await refused(() => submit(subject, time: _day(21)));

      for (final deadline in [_day(30), _day(37)]) {
        await list(deadline.subtract(_tick));
        await list(deadline);
      }
      await withdraw(revised, time: _day(38));
      await withdraw(revised, time: _day(39));
      await list(_day(39));
      await refused(() => edit(revised, time: _day(45)));
      return log;
    }

    test(
      'apart from the decision, reveals no blocks, visibility or availability',
      () async {
        await _unsharedRequest(f);
        final expected = await observe(_Subject.visible);
        // Anchor the common sequence in absolute terms: equality alone would
        // also hold if every case were equally wrong.
        final receipt = expected.first! as Map<String, String>;
        expect(receipt['status'], 'submitted');
        expect(receipt['submittedAt'], '$_start');
        expect(receipt['expiresAt'], '${_day(30)}');
        expect(
          expected.whereType<int>(),
          [29, 29],
          reason: 'Remaining daily slots after one submission and one edit',
        );
        for (final kind in _Subject.values.skip(1)) {
          await reset();
          await _unsharedRequest(f);
          expect(await observe(kind), expected, reason: kind.name);
        }
      },
      timeout: const Timeout(Duration(minutes: 5)),
    );

    test('the own list has only current submissions, newest first', () async {
      await everyoneSeesEachOther();
      final toB = await submit(b);
      await decide(toB, 'approved');
      final toC = await submit(c, time: _start.add(const Duration(minutes: 1)));
      final gone = await submit(
        d,
        time: _start.add(const Duration(minutes: 2)),
      );
      await withdraw(
        gone,
        time: _start.add(const Duration(minutes: 3)),
      );
      final foreign = await submit(b, author: c);
      final foreignSelf = await submit(a, author: c);

      final items = await listOwn(
        time: _start.add(const Duration(minutes: 4)),
      );

      expect(
        [for (final i in items) i.revisionId],
        [
          toC.revisionId,
          toB.revisionId,
        ],
      );
      for (final (item, receipt, subject) in [
        (items.first, toC, c),
        (items.last, toB, b),
      ]) {
        expect(item.statementId, receipt.statementId);
        expect(item.subjectId, subject);
        expect(item.text, _wording);
        expect(item.status, 'submitted');
        expect(item.submittedAt, receipt.submittedAt);
        expect(
          item.expiresAt,
          (receipt.submittedAt! as DateTime).add(const Duration(days: 30)),
        );
      }
      final reviewed = RegExp(
        'decision|decided|review|approv|declin|note|response|deliver|visib|block',
        caseSensitive: false,
      );
      expect(items.first.fields['decision'], isNull);
      expect(items.last.fields['decision'], 'approved');
      expect(toB.fields, isNot(contains('decision')));
      for (final shown in [...items, toB]) {
        final fields = {...shown.fields}..remove('decision');
        expect(fields.keys, everyElement(isNot(matches(reviewed))));
        expect('${fields.values}', isNot(contains('approved')));
      }
      expect(
        [for (final i in await listOwn(author: c)) i.revisionId],
        unorderedEquals([foreign.revisionId, foreignSelf.revisionId]),
      );
      expect(await listOwn(author: b), isEmpty);

      final revision = _day(7).add(const Duration(minutes: 1));
      final revised = await edit(toC, time: revision);
      final current = await listOwn(time: revision);
      expect(current, hasLength(2));
      expect(current.first.revisionId, revised.revisionId);
      expect(current.first.statementId, toC.statementId);
      expect(current.first.text, _rewording);
      expect(current.first.submittedAt, revision);
      expect(
        current.first.expiresAt,
        revision.add(const Duration(days: 30)),
      );
    });

    test(
      'the own list drops a related Request that is no longer shared',
      () async {
        await shareRequest(_shared);
        final receipt = await submit(b, request: _shared.id);
        expectLink((await listOwn()).single, _shared);
        final removed = await f.pg.execute('''
UPDATE public.beacon_participant SET room_access = ${RoomAccessBits.none}
WHERE beacon_id = '${_shared.id}' AND user_id = '$b' RETURNING user_id
''');
        expect(removed, hasLength(1));
        final item = (await listOwn()).single;
        expect(item.revisionId, receipt.revisionId);
        expect(item.text, _wording);
        expectLink(item, null);
      },
    );
  });

  group('publishing a self-description', () {
    setUp(() async {
      await everyoneSeesEachOther();
      await expectMutuallyVisible(c, a, visible: true);
    });

    test('is approved and discoverable at once, and only once', () async {
      final receipt = await publish(key: 'about-me');
      await expectDiscovered([receipt], [receipt], subject: a);
      final stored = (await f.store.readCurrent(receipt.statementId))!;
      expect(stored.revisionId, receipt.revisionId);
      expect(stored.subjectId, a);
      expect(stored.revisionNumber, 1);
      expect(stored.decision, 'approved');
      final before = await snapshot();
      expect((await publish(key: 'about-me')).fields, receipt.fields);
      expect(await snapshot(), before);
      expect(await count('attributed_statement'), 1);
      expect(await count('statement_decision'), 1);
    });

    test('leaves nothing behind if the approval cannot be saved', () async {
      final before = await snapshot();
      await whileRefusingInserts('statement_decision', () async {
        await expectLater(publish(), _failsToCommit);
      });
      expect(await snapshot(), before);
      expect(await listOwn(), isEmpty);
      final retry = await publish();
      await expectDiscovered([retry], [retry], subject: a);
    });

    test('never approves words about another person', () async {
      for (final subject in [b, _unknownUser]) {
        await _outcome(() => publish(subject: subject));
        expect(await count('statement_decision'), 0);
      }
      final about = await f.pg.execute(
        'SELECT current_revision_id FROM public.attributed_statement',
      );
      await f.expectRead(c, [
        for (final row in about)
          (authorId: a, subjectId: b, revisionId: row.single! as String),
      ], []);
    });

    test(
      'cannot approve an existing statement about another person',
      () async {
        final aboutB = await submit(b);
        final aboutSelf = await publish();
        final before = await snapshot();
        // Naming oneself as the subject does not make B's statement one's own.
        await expectLater(
          publish(base: aboutB, text: _rewording, time: _day(7)),
          throwsA(isA<IdNotFoundException>()),
        );
        // Conversely, an ordinary edit never carries the author's approval.
        await expectLater(
          edit(aboutSelf),
          throwsA(isA<IdNotFoundException>()),
        );
        expect(await snapshot(), before);
        await expectDiscovered([aboutB], []);
        await expectDiscovered([aboutSelf], [aboutSelf], subject: a);
      },
    );

    test('an edit replaces the wording without a waiting period', () async {
      final first = await publish();
      final time = _start.add(const Duration(minutes: 1));
      final second = await publish(base: first, text: _rewording, time: time);
      expect(second.statementId, first.statementId);
      expect(second.revisionId, isNot(first.revisionId));
      await expectDiscovered([first, second], [second], subject: a);
      final current = (await f.store.readCurrent(first.statementId))!;
      expect(current.text, _rewording);
      expect(current.revisionNumber, 2);
      final before = await snapshot();
      await expectLater(
        publish(base: first, text: 'Too late', time: time),
        throwsA(_isStaleRevision),
      );
      expect(await snapshot(), before);
    });

    test(
      'four publications on one day all succeed, with no cooldown or '
      'per-pair limit',
      () async {
        // A minute apart, each expected to be published.
        final latest = await publishSeries(4);
        final current = (await listOwn(
          time: _start.add(const Duration(hours: 1)),
        )).single;
        expect(current.revisionId, latest.revisionId);
        expect(current.text, 'Wording 4');
      },
    );

    for (final asEdit in [true, false]) {
      test(
        'the thirty-first self-publication is refused as '
        '${asEdit ? 'an edit' : 'a new description'} without changing storage',
        () async {
          final latest = await publishSeries(30);
          final time = _start.add(const Duration(hours: 1));
          final before = await snapshot();
          await expectLater(
            publish(base: asEdit ? latest : null, text: _rewording, time: time),
            throwsA(isA<RateLimitedException>()),
          );
          expect(await snapshot(), before);
          final current = (await listOwn(time: time)).single;
          expect(current.revisionId, latest.revisionId);
          expect(current.text, 'Wording 30');
          await expectDiscovered([latest], [latest], subject: a);
          // Only the author who used the thirty slots is limited.
          expect((await publish(author: b, time: time)).status, 'published');
        },
      );
    }

    test('a self-publication slot reopens exactly 24 hours later', () async {
      final latest = await publishSeries(30);
      await expectLater(
        publish(base: latest, time: _day(1).subtract(_tick)),
        throwsA(isA<RateLimitedException>()),
      );
      final next = await publish(base: latest, time: _day(1), text: _rewording);
      expect(next.status, 'published');
      expect(next.revisionId, isNot(latest.revisionId));
      final current = (await listOwn(time: _day(1))).single;
      expect(current.revisionId, next.revisionId);
      expect(current.text, _rewording);
      // Only the oldest publication left the window, so one slot reopened.
      // The second one, made a minute later, holds its slot for that minute.
      final secondExpires = _day(1).add(const Duration(minutes: 1));
      await expectLater(
        publish(base: next, time: secondExpires.subtract(_tick)),
        throwsA(isA<RateLimitedException>()),
      );
      expect(
        (await publish(base: next, time: secondExpires)).status,
        'published',
      );
    });

    test(
      'replaying the first publication uses no slot before or at the cap',
      () async {
        const key = 'original-publication';
        final first = await publish(key: key);
        final beforeRetry = await snapshot();
        expect((await publish(key: key)).fields, first.fields);
        expect(await snapshot(), beforeRetry);
        await publishSeries(30, first: first);
        final atCap = _start.add(const Duration(hours: 1));
        final before = await snapshot();
        expect((await publish(key: key, time: atCap)).fields, first.fields);
        expect(await snapshot(), before);
        await expectLater(
          publish(time: atCap),
          throwsA(isA<RateLimitedException>()),
        );
      },
    );

    test(
      'withdrawing a self-description does not refund a publication slot',
      () async {
        final latest = await publishSeries(30);
        final time = _start.add(const Duration(hours: 1));
        await withdraw(latest, time: time);
        expect(await listOwn(time: time), isEmpty);
        await expectDiscovered([latest], [], subject: a);
        await expectLater(
          publish(time: time),
          throwsA(isA<RateLimitedException>()),
        );
      },
    );

    /// Submissions about thirty different people, all of which must be accepted;
    /// the thirty-first shows that the daily allowance for others is used up.
    Future<void> useUpSubmissions(DateTime time) async {
      for (final person in _others.take(30)) {
        final sent = await submit(person, time: time);
        expect(sent.status, 'submitted');
        expect(sent.subjectId, person);
      }
      await expectLater(
        submit(_others[30], time: time),
        throwsA(isA<RateLimitedException>()),
      );
    }

    test(
      'an author who used up the submissions about others can still publish '
      'a self-description',
      () async {
        await useUpSubmissions(_start);
        final time = _start.add(const Duration(hours: 1));
        final first = await publish(time: time);
        expect(first.status, 'published');
        final corrected = await publish(
          base: first,
          text: _rewording,
          time: time.add(const Duration(minutes: 1)),
        );
        expect(corrected.status, 'published');
        await expectDiscovered([first, corrected], [corrected], subject: a);
      },
    );

    test(
      'an author who used up the self-publications can still submit about thirty '
      'other people',
      () async {
        // All about the same author and subject: more than the pair limit.
        await publishSeries(30);
        final time = _start.add(const Duration(hours: 1));
        await useUpSubmissions(time);
        await expectLater(
          publish(time: time),
          throwsA(isA<RateLimitedException>()),
        );
      },
    );
  });

  group('editing', () {
    setUp(everyoneSeesEachOther);

    for (final (change, from, to, text) in [
      ('the wording', null, null, _rewording),
      ('only adding a Request', null, _shared, _wording),
      ('only the Request', _shared, _other, _wording),
      ('only removing the Request', _shared, null, _wording),
    ]) {
      test(
        'changing $change replaces a declined version and needs a new review',
        () async {
          await shareRequest(_shared);
          await shareRequest(_other);
          final first = await submit(b, request: from?.id);
          await decide(first, 'declined');
          await expectDiscovered([first], []);

          final second = await edit(first, text: text, request: to?.id);

          expect(second.status, 'submitted');
          expect(second.statementId, first.statementId);
          expect(second.revisionId, isNot(first.revisionId));
          await expectDiscovered([first, second], []);
          final current = (await f.store.readCurrent(first.statementId))!;
          expect(current.revisionId, second.revisionId);
          expect(current.revisionNumber, 2);
          expect(current.text, text);
          expect(current.requestId, to?.id);
          expect(current.decision, isNull);
          final previous = (await f.store.readRevision(first.revisionId))!;
          expect(previous.decision, 'declined');
          expect(previous.text, _wording);
          expect(await count('statement_decision'), 1);
          final item = (await listOwn(time: _day(7))).single;
          expect(item.revisionId, second.revisionId);
          expect(item.status, 'submitted');
          expectLink(item, to);

          await decide(second, 'approved', time: _day(7));
          await expectDiscovered([first, second], [second]);
        },
      );
    }

    test(
      'an overlong edit preserves the approved wording',
      () async {
        final first = await submit(b);
        await decide(first, 'approved');
        await expectDiscovered([first], [first]);
        final time = _day(7);
        // Only one daily slot remains. An invalid edit must not take it.
        for (final person in _others.take(29)) {
          await submit(person, time: time);
        }
        final before = await snapshot();
        await expectLater(
          edit(first, text: overlong, time: time),
          throwsA(isA<IdWrongException>()),
        );
        expect(await snapshot(), before);
        final current = (await f.store.readCurrent(first.statementId))!;
        expect(current.revisionId, first.revisionId);
        expect(current.text, _wording);
        expect(current.decision, 'approved');
        await expectDiscovered([first], [first]);
        final valid = await edit(first, time: time);
        await expectDiscovered([first, valid], [first]);
        expect(valid.status, 'submitted');
        expect(valid.revisionId, isNot(first.revisionId));
      },
    );

    test('from a superseded version is rejected as stale', () async {
      final first = await submit(b);
      final second = await edit(first);
      final before = await snapshot();
      await expectLater(
        edit(first, time: _day(14), text: 'Too late'),
        throwsA(_isStaleRevision),
      );
      expect(await snapshot(), before);
      expect(
        (await listOwn(time: _day(14))).single.revisionId,
        second.revisionId,
      );
      // The rejected attempt did not start another waiting period.
      final third = await edit(second, time: _day(14));
      expect(
        (await listOwn(time: _day(14))).single.revisionId,
        third.revisionId,
      );
    });

    test('retrying a committed edit returns its original receipt', () async {
      final first = await submit(b);
      final second = await edit(first, key: 'edit');
      expect((await edit(first, key: 'edit')).fields, second.fields);
      await expectStored(statements: 1, revisions: 2, reservations: 2);
      await edit(second, time: _day(14));
      final before = await snapshot();
      final replay = await edit(first, key: 'edit', time: _day(14));
      expect(replay.fields, second.fields);
      expect(await snapshot(), before);
    });

    test(
      'the statement of another author fails exactly like an unknown one',
      () async {
        final receipt = await submit(b);
        final before = await snapshot();
        final errors = <String>[];
        for (final id in [receipt.statementId, _unknownStatement]) {
          final error = await _outcome(
            () => edit(receipt, author: d, statementId: id),
          );
          errors.add(_Anonymizer(id).error(error));
          expect(await snapshot(), before);
        }
        expect(errors.first, errors.last);
      },
    );

    test(
      'after approval changes only the author’s version until reapproved',
      () async {
        final first = await submit(b);
        await decide(first, 'approved');
        final second = await edit(first, time: _day(7));
        final own = (await listOwn(time: _day(7))).single;
        expect(own.revisionId, second.revisionId);
        expect(own.fields['earlierPublishedRevisionId'], first.revisionId);
        await expectDiscovered([first, second], [first]);
        await decide(second, 'approved', time: _day(7));
        await expectDiscovered([first, second], [second]);
      },
    );

    test('uses a daily slot like a new submission', () async {
      await edit(await submit(b));
      await expectStored(statements: 1, revisions: 2, reservations: 2);
      expect(await allowance(_day(7)), 29);
    });
  });

  group('withdrawing', () {
    setUp(everyoneSeesEachOther);

    for (final loss in [
      'the subject blocks the author',
      'visibility is lost',
    ]) {
      test('still works after $loss and is permanent', () async {
        final blocked = loss.contains('blocks');
        final receipt = await submit(b);
        await decide(receipt, 'approved');
        await expectDiscovered([receipt], [receipt]);
        if (blocked) {
          await f.block(b, a);
        } else {
          await f.disconnect(a, b);
        }

        await withdraw(receipt, time: _day(1));

        expect(await listOwn(time: _day(1)), isEmpty);
        final stored = (await f.store.readCurrent(receipt.statementId))!;
        expect(stored.withdrawnAt, isNotNull);
        final before = await snapshot();
        await withdraw(receipt, time: _day(2));
        expect(await snapshot(), before);
        // Restoring access must not restore the statement.
        if (blocked) {
          await f.unblock(b, a);
        } else {
          await f.trust(a, b);
        }
        await expectDiscovered([receipt], []);
        expect(await _outcome(() => edit(receipt)), isA<ExceptionBase>());
        expect(await snapshot(), before);
        expect(await listOwn(time: _day(7)), isEmpty);
      });
    }

    test('an unavailable submission behaves like any other', () async {
      final receipt = await submit(_unknownUser);
      expect(await listOwn(), hasLength(1));
      await withdraw(receipt, time: _day(1));
      expect(await listOwn(time: _day(1)), isEmpty);
      final before = await snapshot();
      await withdraw(receipt, time: _day(2));
      expect(await snapshot(), before);
      expect(await _outcome(() => edit(receipt)), isA<ExceptionBase>());
      expect(await listOwn(time: _day(7)), isEmpty);
    });

    test('has no effect for anyone but the author', () async {
      final receipt = await submit(b);
      await decide(receipt, 'approved');
      final before = await snapshot();
      for (final person in [b, c]) {
        // Either a silent no-op or a domain rejection is acceptable.
        await _outcome(() => withdraw(receipt, author: person, time: _day(1)));
        expect(await snapshot(), before);
      }
      await expectDiscovered([receipt], [receipt]);
      expect(await listOwn(), hasLength(1));
    });
  });

  group('overlapping commands on separate connections', () {
    late _Shown first;
    setUp(() async {
      await everyoneSeesEachOther();
      first = await submit(b);
      await decide(first, 'declined');
      await expectDiscovered([first], []);
    });

    for (final editFirst in [true, false]) {
      test(
        'withdrawal wins when the ${editFirst ? 'edit' : 'withdrawal'} commits first',
        () async {
          Future<Object?> remove() async {
            await withdraw(first, time: _day(7));
            return null;
          }

          final (leading, trailing) = await overlap(
            editFirst ? () => edit(first) : remove,
            editFirst ? remove : () => edit(first),
          );
          final edited = editFirst ? leading : trailing;
          expect(edited, editFirst ? isA<_Shown>() : isA<ExceptionBase>());
          expect(editFirst ? trailing : leading, isNull);
          final current = (await f.store.readCurrent(first.statementId))!;
          expect(current.withdrawnAt, isNotNull);
          await expectDiscovered([first, if (edited is _Shown) edited], []);
          expect(await listOwn(time: _day(7)), isEmpty);
          final revisions = editFirst ? 2 : 1;
          await expectStored(
            statements: 1,
            revisions: revisions,
            reservations: revisions,
            decisions: 1,
          );
        },
      );
    }

    test(
      'two edits of one version commit once and report the other as stale',
      () async {
        final (winner, loser) = await overlap(
          () => edit(first, text: 'First edit'),
          () => edit(first, text: 'Second edit'),
        );
        expect(winner, isA<_Shown>());
        expect(loser, _isStaleRevision);
        await expectStored(
          statements: 1,
          revisions: 2,
          reservations: 2,
          decisions: 1,
        );
        final item = (await listOwn(time: _day(7))).single;
        expect(item.revisionId, (winner! as _Shown).revisionId);
        expect(item.text, 'First edit');
      },
    );
  });

  group('a rejected or aborted command leaves no trace', () {
    setUp(everyoneSeesEachOther);

    test(
      'an overlong submission leaves storage and its last slot untouched',
      () async {
        for (final person in _others.take(29)) {
          await submit(person);
        }
        final before = await snapshot();
        // The trailing space counts even though it would be removed by trim().
        final padded = '${'🙂' * 2048} ';
        await expectLater(
          submit(b, text: padded),
          throwsA(isA<IdWrongException>()),
        );
        expect(await snapshot(), before);
        // 2050 code points that read as only 1025 characters.
        await expectLater(
          submit(b, text: 'e\u0301' * 1025),
          throwsA(isA<IdWrongException>()),
        );
        expect(await snapshot(), before);
        final valid = await submit(b);
        expect(valid.status, 'submitted');
        expect(valid.subjectId, b);
      },
    );

    for (final asEdit in [false, true]) {
      test(
        'an overlong ${asEdit ? 'self-edit' : 'first self-publication'} '
        'leaves storage and its last slot untouched',
        () async {
          // The valid publication below must get the last slot.
          final latest = await publishSeries(29);
          final base = asEdit ? latest : null;
          final time = _start.add(const Duration(minutes: 29));
          final before = await snapshot();
          await expectLater(
            publish(base: base, time: time, text: overlong),
            throwsA(isA<IdWrongException>()),
          );
          expect(await snapshot(), before);
          final valid = await publish(base: base, time: time, text: _rewording);
          expect(valid.status, 'published');
          expect(valid.revisionId, isNot(latest.revisionId));
          await expectDiscovered(
            [latest, valid],
            [if (!asEdit) latest, valid],
            subject: a,
          );
        },
      );
    }

    test('an invalid related Request', () async {
      final invalid = await _outcome(
        () => f.store.validateRequest(
          authorId: a,
          subjectId: b,
          requestId: _unknownRequest,
        ),
      );
      final expected = _Anonymizer(b).error(invalid);
      final empty = await snapshot();
      for (final subject in [b, _unknownUser]) {
        final error = await _outcome(
          () => submit(subject, request: _unknownRequest),
        );
        expect(_Anonymizer(subject).error(error), expected);
        expect(await snapshot(), empty);
      }
      final first = await submit(b);
      final before = await snapshot();
      final error = await _outcome(
        () => edit(first, request: _unknownRequest),
      );
      expect(_Anonymizer(b).error(error), expected);
      expect(await snapshot(), before);
      await expectDiscovered([first], []);
    });

    test('an enclosing transaction or a failed change record', () async {
      final changes = await changeTable();
      await everyoneSeesEachOther();
      final first = await submit(b);
      final before = await snapshot();
      final commands = <String, Future<Object?> Function()>{
        'submit': () => submit(c),
        'submit to an unavailable reference': () => submit(_unknownUser),
        'publish': publish,
        'edit': () => edit(first),
        'withdraw': () async {
          await withdraw(first, time: _day(8));
          return null;
        },
      };
      for (final MapEntry(key: name, value: run) in commands.entries) {
        final abort = StateError('abort the enclosing write');
        await expectLater(
          unitOfWork.run<void>(
            actorUserId: a,
            action: () async {
              await run();
              throw abort;
            },
          ),
          throwsA(same(abort)),
          reason: name,
        );
        expect(await snapshot(), before, reason: name);
        if (name.contains('unavailable')) continue;
        await whileRefusingInserts(changes, () async {
          await expectLater(
            run(),
            _failsToCommit,
            reason: name,
          );
        });
        expect(await snapshot(), before, reason: name);
      }
      await expectDiscovered([first], []);
      expect(await allowance(_start.add(const Duration(hours: 1))), 29);
    });
  });

  group('durable change records', () {
    test(
      'name the statement, revision and kind once per command, without its text',
      () async {
        final changes = await changeTable();
        final known = <String>{};
        // Compare complete rows, so that text in any column is noticed.
        Future<Map<String, Object?>> added(_Shown expected) async {
          final rows = {
            for (final row in await f.pg.execute(
              'SELECT to_jsonb(t)::text FROM public."$changes" t',
            ))
              row.single! as String,
          };
          final row = rows.difference(known).single;
          expect(rows, hasLength(known.length + 1));
          known.add(row);
          for (final text in [_wording, _rewording]) {
            expect(row, isNot(contains(text)));
          }
          final values = _leaves(jsonDecode(row));
          expect(
            values.values,
            containsAll([expected.statementId, expected.revisionId]),
          );
          return values;
        }

        // Two rounds at different times: only the kind of change is the same
        // in both and different between commands.
        Future<List<Map<String, Object?>>> round(
          String subject,
          Duration offset,
        ) async {
          final start = _start.add(offset);
          final week = _day(7).add(offset);
          final removal = _day(8).add(offset);
          final keys = [
            for (final step in ['submit', 'publish', 'edit']) '$step-$subject',
          ];
          final records = <Map<String, Object?>>[];

          final submitted = await submit(subject, key: keys[0], time: start);
          records.add(await added(submitted));
          await submit(subject, key: keys[0], time: start);
          expect(await count(changes), known.length);

          final published = await publish(key: keys[1], time: start);
          records.add(await added(published));
          await publish(key: keys[1], time: start);
          expect(await count(changes), known.length);

          final edited = await edit(submitted, key: keys[2], time: week);
          records.add(await added(edited));
          await edit(submitted, key: keys[2], time: week);
          expect(await count(changes), known.length);

          await withdraw(edited, time: removal);
          records.add(await added(edited));
          await withdraw(edited, time: removal.add(_tick));
          expect(await count(changes), known.length);
          return records;
        }

        final first = await round(b, Duration.zero);
        final second = await round(c, const Duration(hours: 1));
        bool isKind(String field) {
          final kinds = [for (final record in first) record[field]];
          return !kinds.contains(null) &&
              kinds.toSet().length == kinds.length &&
              [
                for (final (i, record) in second.indexed)
                  record[field] == kinds[i],
              ].every((same) => same);
        }

        expect(
          first.first.keys.where(isKind),
          isNotEmpty,
          reason:
              'No field tells submit, publish, edit and withdraw apart: '
              '$first',
        );
      },
    );

    test(
      'and all storage the commands write deny direct access and stay out of Hasura',
      () async {
        final changes = await changeTable();
        await insertPhantom();
        late _Shown submitted;
        late _Shown published;
        late _Shown edited;
        // Measured one by one, so that a later command cannot hide a table by
        // removing the rows an earlier one added.
        final written = <String>{
          for (final command in <Future<void> Function()>[
            () async => submitted = await submit(b),
            () => submit(_unknownUser),
            () => submit(_phantom),
            () async => published = await publish(),
            () => publish(base: published, text: _rewording),
            () async => edited = await edit(submitted),
            () => withdraw(edited, time: _day(8)),
          ])
            ...(await growth(command)).keys,
        };
        expect(written, containsAll([..._statementTables, changes]));
        // Checks the absence from the Hasura metadata as well as the grants.
        await expectNoDirectGrants(f.pg, written.toList());
      },
    );
  });
}

/// A real Request the pair does not share, for link attempts.
Future<void> _unsharedRequest(StatementVisibilityFixture f) => f.pg.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, is_discoverable, published_at)
VALUES ('${_shared.id}', '$d', '${_shared.title}', '',
        ${BeaconKind.request.value}, ${BeaconStatus.open.smallintValue}, false, now())
''');

/// The last version before this packet's own storage, found by the table it
/// creates because migrations are renumbered on landing.
String _reservationStorageVersion() => migrationsForTesting
    .singleWhere(
      (migration) => migration.statements.any(
        (sql) => sql.contains('CREATE TABLE public.statement_reservation '),
      ),
    )
    .version;
