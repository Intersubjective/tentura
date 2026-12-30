@Tags(['pg', 'multi-connection'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:async';

import 'package:drift/drift.dart' as drift show Variable, driftRuntimeOptions;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/domain/entity/invite_acceptance.dart';
import 'package:tentura_server/domain/entity/phantom_invite.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/lock_step_hook.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';
import 'package:tentura_server/domain/port/phantom_merge_repository_port.dart';
import 'package:tentura_server/domain/port/phantom_merge_wake_port.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/mocks/barrier_lock_step_hook.dart';
import '../../support/owner_graph_contention.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/pg_wait.dart';
import '../../support/phantom_invite_batch_locks.dart';
import '../../support/post_pending_forward_pg_fixture.dart';
import '../../support/post_phantom_preparation_fixture.dart';
import '../../support/session_database_di_harness.dart';

const _author = 'Upostprep001';
const _other = 'Upostprep002';
const _joiner = 'Upostprep003';
const _accounts = [_author, _other, _joiner];

// Foreign and missing must expose the same public not-found code, not just
// two similarly worded failures. A linked contact has that same refusal.
final _notFound = isA<IdNotFoundException>().having(
  (error) => error.code.codeNumber,
  'public error code',
  const IdNotFoundException().code.codeNumber,
);

enum _Unavailable { foreign, missing, merged, joining }

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_POST_PHANTOM_PREPARATION_TEST_DB',
    defaultNamePrefix: 'tentura_test_post_phantom_prep',
    useDevBindings: true,
  );
  final skip = await pgSkipReason(target);
  group('Preparing saved recipients for Post publication', () {
    late Connection writer;
    late String post;
    final barrier = BarrierLockStepHook();

    setUpAll(() async {
      final warning = drift.driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      drift.driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(
        () =>
            drift.driftRuntimeOptions.dontWarnAboutMultipleDatabases = warning,
      );
      final session = await setUpDisposablePgWriter(target: target);
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      await enforceOwnerScope(session);
      writer = session.writer;
      addTearDown(() async {
        getIt.skipDoubleRegistration = false;
        await getIt.reset();
      });
      getIt
        ..registerSingleton<PhantomMergeWakePort>(
          const PhantomMergeWakePort.disabled(),
        )
        ..registerSingleton<LockStepHook>(barrier);
      await configureSessionDatabaseTestGraph(target.databaseEnv);
    });

    setUp(() async {
      await writer.execute('TRUNCATE public."user" CASCADE');
      for (final (index, id) in _accounts.indexed) {
        await writer.execute(
          Sql.named('''
INSERT INTO public."user" (id, display_name, public_key) VALUES (@id, @id, @key)
'''),
          parameters: {
            'id': id,
            'key': pgTestPublicKey('post-prep', index + 1),
          },
        );
      }
      post = await seedPostAwaitingRoot(writer, _author);
    });

    Future<String> contact(String name, {String owner = _author}) =>
        getIt<PhantomCase>().create(ownerId: owner, name: name);
    Future<List<String>> contacts(int count) async => [
      for (var i = 0; i < count; ++i) await contact('Contact $i'),
    ];
    Future<String> saveInvite(String id) => getIt<PhantomCase>().saveInvite(
      ownerId: _author,
      id: id,
      rotate: false,
    );
    Future<InviteAcceptance> accept(String code) =>
        getIt<InvitationCase>().acceptAsExisting(code: code, userId: _joiner);

    Future<List<Map<String, Object?>>> invitations() async => [
      for (final row in await writer.execute(
        'SELECT * FROM public.invitation ORDER BY id',
      ))
        row.toColumnMap(),
    ];
    Future<List<Map<String, Object?>>> jobs() async => [
      for (final row in await writer.execute(
        'SELECT * FROM public.phantom_merge_job ORDER BY id',
      ))
        row.toColumnMap(),
    ];
    Future<List<Map<String, Object?>>> pending() async => [
      for (final account in _accounts)
        ...await pendingForwardSnapshot(writer, account),
    ];
    Future<Map<String, List<Map<String, Object?>>>> snapshot() async => {
      'invitations': await invitations(),
      'pending': await pending(),
      'jobs': await jobs(),
    };

    Future<List<Map<String, Object?>>> postRows() async => [
      for (final row in await pending())
        if (row['beacon_id'] == post) row,
    ];
    Future<Map<String, String>> liveCodes(List<String> ids) async {
      final rows = await invitations();
      expect(rows.map((row) => row['phantom_id']), unorderedEquals(ids));
      for (final row in rows) {
        expect(row['user_id'], _author);
        expect(row['invited_id'], isNull);
        expect(
          row['id'],
          isA<String>().having((code) => code.isNotEmpty, 'nonempty', isTrue),
        );
      }
      return {
        for (final row in rows)
          row['phantom_id']! as String: row['id']! as String,
      };
    }

    Future<void> expectRefused(
      List<String> ids,
      Matcher error, {
      String caller = _author,
    }) async {
      final before = await snapshot();
      await expectLater(
        preparePostRecipients(post, caller, ids),
        throwsA(error),
      );
      expect(await snapshot(), before);
    }

    Future<String> unavailable(_Unavailable kind) async {
      switch (kind) {
        case _Unavailable.foreign:
          return contact('Someone else’s contact', owner: _other);
        case _Unavailable.missing:
          final id = generateId('PH');
          expect(
            await writer.execute(
              Sql.named('SELECT id FROM public.phantom WHERE id = @id'),
              parameters: {'id': id},
            ),
            isEmpty,
          );
          return id;
        case _Unavailable.merged:
          final id = await contact('Already linked');
          expect(
            await getIt<PhantomMergeCase>().merge(
              ownerId: _author,
              phantomId: id,
              userId: _joiner,
              origin: PhantomMergeOrigin.manualLink.code,
            ),
            isA<PhantomMerged>(),
          );
          return id;
        case _Unavailable.joining:
          final id = await contact('Joining now');
          final code = await saveInvite(id);
          expect(await accept(code), InviteAcceptance.accepted);
          expect(
            (await invitations())
                .where((row) => row['phantom_id'] == id)
                .single,
            allOf(
              containsPair('id', code),
              containsPair('invited_id', _joiner),
            ),
          );
          expect(
            (await jobs()).single,
            allOf(
              containsPair('invitation_id', code),
              containsPair('state', 'queued'),
            ),
          );
          return id;
      }
    }

    test(
      'an open Post queues fresh and already invited people without changing their Request',
      () async {
        final [fresh, shared] = await contacts(2);
        final request =
            (await writer.execute(
                  Sql.named('''
INSERT INTO public.beacon (user_id, title, description, status, published_at)
VALUES (@author, 'Help at the garden', '', 0, now()) RETURNING id
'''),
                  parameters: {'author': _author},
                )).single.single!
                as String;
        final live = await getIt<PhantomCase>().forwardRequest(
          ownerId: _author,
          phantomId: shared,
          beaconId: request,
          note: 'For the Request',
        );
        final requestRow = (await pending()).single;
        expect(
          requestRow,
          allOf(
            containsPair('beacon_id', request),
            containsPair('state', 'pending'),
          ),
        );
        final existingInvite = (await invitations()).single;
        expect(existingInvite['id'], live);

        const note = 'For the Post';
        final codes = await preparePostRecipients(
          post,
          _author,
          [fresh, shared],
          {fresh: note},
        );

        expect(codes, await liveCodes([fresh, shared]));
        expect(codes[shared], live);
        expect(
          await invitations(),
          unorderedEquals([
            existingInvite,
            allOf(
              containsPair('phantom_id', fresh),
              containsPair('id', codes[fresh]),
            ),
          ]),
        );
        expect(
          await pending(),
          unorderedEquals([
            requestRow,
            for (final (id, savedNote) in [(fresh, note), (shared, '')])
              allOf([
                containsPair('phantom_id', id),
                containsPair('beacon_id', post),
                containsPair('sender_id', _author),
                containsPair('state', 'pending'),
                containsPair('note', savedNote),
                containsPair('parent_forward_edge_id', isNull),
                containsPair('preapproved_at', isNull),
                containsPair('preapproved_by_operation', isNull),
                containsPair('preapproved_by_grant', isNull),
              ]),
          ]),
        );
      },
    );

    test(
      '50 distinct people get 50 different live codes and one pending Post each',
      () async {
        expect(kPhantomInviteBatchLimit, 50);
        final ids = await contacts(50);
        final codes = await preparePostRecipients(post, _author, ids);
        expect(codes, await liveCodes(ids));
        expect(codes.values.toSet(), hasLength(50));
        final rows = await pending();
        expect(rows.map((row) => row['phantom_id']), unorderedEquals(ids));
        expect(
          rows,
          everyElement(
            allOf(
              containsPair('sender_id', _author),
              containsPair('beacon_id', post),
              containsPair('state', 'pending'),
            ),
          ),
        );
      },
    );

    test(
      '51 distinct people exceed the limit without creating any invites or forwards',
      () async {
        await expectRefused(await contacts(51), isA<IdWrongException>());
      },
    );

    test(
      'a repeated person in a batch is refused rather than silently deduplicated',
      () async {
        final [a, b] = await contacts(2);
        await expectRefused([a, b, a], isA<IdWrongException>());
      },
    );

    for (final kind in _Unavailable.values) {
      final error = kind == _Unavailable.joining
          ? isA<PhantomJoiningException>()
          : _notFound;
      test(
        'a ${kind.name} contact is refused without changing invitations or forwards',
        () async {
          await expectRefused([await unavailable(kind)], error);
        },
      );
      test(
        'a ${kind.name} contact leaves both valid neighbours untouched',
        () async {
          final [fresh, invited] = await contacts(2);
          await saveInvite(invited);
          await expectRefused([fresh, await unavailable(kind), invited], error);
        },
      );
    }

    test(
      'retries before a root exists keep the original invite and pending row in both transactions',
      () async {
        final ids = await contacts(2);
        final graph = getIt<OwnerGraphTransactionPort>();
        Future<Map<String, String>> run() =>
            preparePostRecipients(post, _author, ids);
        final db = getIt<TenturaDb>();
        Future<List<Map<String, Object?>>> activeRows() async => [
          for (final row
              in await db
                  .customSelect(
                    r'''
SELECT id, phantom_id, created_at FROM public.phantom_pending_forward
WHERE beacon_id = $1 AND state IN ('pending', 'claimed') ORDER BY id
''',
                    variables: [drift.Variable<String>(post)],
                  )
                  .get())
            row.data,
        ];
        late Map<String, String> originalCodes;
        late List<Map<String, Object?>> originalRows;
        await graph.run({_author}, _author, (_) async {
          originalCodes = await run();
          originalRows = await activeRows();
          expect(
            originalRows.map((row) => row['phantom_id']),
            unorderedEquals(ids),
          );
          expect(await run(), originalCodes);
          expect(await activeRows(), originalRows);
        });
        expect(await liveCodes(ids), originalCodes);
        expect(
          await graph.run({_author}, _author, (_) => run()),
          originalCodes,
        );
        expect(await liveCodes(ids), originalCodes);
        expect(await activeRows(), originalRows);
        expect(await postRows(), hasLength(ids.length));
      },
    );

    test(
      'descending invite input waits on the middle code holding only the lowest invite and the author scope',
      () async {
        final ids = await contacts(3);
        final existing = {for (final id in ids) id: await saveInvite(id)};
        var observedMiddleLockWait = false;
        final codes = await checkInviteBatchLocks(
          writer,
          _author,
          (descendingIds) =>
              preparePostRecipients(post, _author, descendingIds),
          onMiddleInviteWait: () => observedMiddleLockWait = true,
        );
        expect(
          observedMiddleLockWait,
          isTrue,
          reason: 'Preparation must block on the held middle invitation.',
        );
        expect(codes, existing);
        expect(await liveCodes(ids), existing);
      },
    );

    test(
      'preparation waits for a claimed invite and refuses the now-joining contact',
      () async {
        final id = await contact('Accepts first');
        final code = await saveInvite(id);
        final before = await snapshot();
        const point = LockStepHook.acceptAfterClaim;
        barrier.arm(point);
        final accepting = accept(code)..ignore();
        Future<void>? refusal;
        try {
          await Future.any([
            barrier.waitUntilReached(point),
            accepting.then(
              (_) => fail('Acceptance did not pause after its claim'),
            ),
          ]).timeout(kStableStateWait);
          expect(
            await snapshot(),
            before,
            reason: 'The claim has not committed.',
          );
          final preparing = preparePostRecipients(post, _author, [id]);
          refusal = expectLater(
            preparing,
            throwsA(isA<PhantomJoiningException>()),
          )..ignore();
          await _waitUntilBlocked(writer, preparing);
        } finally {
          barrier.release(point);
          expect(
            await accepting.timeout(kCompletionWait),
            InviteAcceptance.accepted,
          );
          await refusal?.timeout(kCompletionWait);
        }
        expect(await pending(), before['pending']);
        expect(
          (await invitations()).single,
          allOf(
            containsPair('id', code),
            containsPair('phantom_id', id),
            containsPair('invited_id', _joiner),
          ),
        );
        expect(
          (await jobs()).single,
          allOf(
            containsPair('invitation_id', code),
            containsPair('state', 'queued'),
          ),
        );
      },
    );

    test(
      'acceptance waits for preparation to commit and claims the same live invite',
      () async {
        final id = await contact('Preparation starts first');
        final code = await saveInvite(id);
        final prepared = Completer<void>();
        final commit = Completer<void>();
        final preparing = getIt<OwnerGraphTransactionPort>().run(
          {_author},
          _author,
          (_) async {
            final codes = await preparePostRecipients(post, _author, [id]);
            expect(codes, {id: code});
            prepared.complete();
            await commit.future;
          },
        )..ignore();
        Future<InviteAcceptance>? accepting;
        try {
          await Future.any([
            prepared.future,
            preparing.then(
              (_) => fail('Preparation did not pause before commit'),
            ),
          ]).timeout(kStableStateWait);
          accepting = accept(code)..ignore();
          await _waitUntilBlocked(writer, accepting);
          expect(await liveCodes([id]), {id: code});
          expect(
            await postRows(),
            isEmpty,
            reason: 'The pending row is still uncommitted.',
          );
        } finally {
          commit.complete();
          await preparing.timeout(kCompletionWait);
          if (accepting != null) {
            expect(
              await accepting.timeout(kCompletionWait),
              InviteAcceptance.accepted,
            );
          }
        }
        expect(
          (await invitations()).single,
          allOf(
            containsPair('id', code),
            containsPair('phantom_id', id),
            containsPair('invited_id', _joiner),
          ),
        );
        expect(
          (await postRows()).single,
          allOf(
            containsPair('phantom_id', id),
            containsPair('sender_id', _author),
          ),
        );
      },
    );

    test(
      'owner-scope enforcement allows the author but refuses writes under another owner’s scope',
      () async {
        final [permitted, denied] = await contacts(2);
        final db = getIt<TenturaDb>();
        await expectDefaultOwnerScopeEnforcement(db);
        final codes = await preparePostRecipients(post, _author, [permitted]);
        expect(codes, await liveCodes([permitted]));
        expect(
          (await postRows()).single,
          containsPair('phantom_id', permitted),
        );
        final before = await snapshot();
        await expectLater(
          getIt<OwnerGraphTransactionPort>().run(
            {_other},
            _author,
            (_) => preparePostRecipients(post, _author, [denied]),
          ),
          throwsA(isA<StateError>()),
        );
        expect(await snapshot(), before);
      },
    );

    test(
      'a reader who did not author the Post cannot prepare even their own valid contacts',
      () async {
        await writer.execute(
          Sql.named('''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
VALUES (@post, @author, @reader)
'''),
          parameters: {'post': post, 'author': _author, 'reader': _other},
        );
        final canRead = await writer.execute(
          Sql.named('SELECT public.beacon_can_read_content(@post, @reader)'),
          parameters: {'post': post, 'reader': _other},
        );
        expect(canRead.single.single, isTrue);
        final id = await contact('Reader’s contact', owner: _other);
        await expectRefused([id], isA<UnauthorizedException>(), caller: _other);
      },
    );
  }, skip: skip);
}

/// The suite creates a fresh disposable database and uses the DI harness with
/// background I/O stubbed. In these tests the holder and contender are its only
/// concurrent writes. Poll for a database-local wait, not a sleep duration.
Future<void> _waitUntilBlocked(
  Connection writer,
  Future<Object?> contender,
) async {
  var finished = false;
  final observed = contender.whenComplete(() => finished = true)..ignore();
  final clock = Stopwatch()..start();
  while (clock.elapsed < kStableStateWait) {
    if (finished) {
      await observed;
      fail(
        'The contender completed before the other transaction released its locks',
      );
    }
    final waiting = await writer.execute('''
SELECT EXISTS (
  SELECT 1 FROM pg_stat_activity
  WHERE datname = current_database() AND cardinality(pg_blocking_pids(pid)) > 0
)
''');
    if (waiting.single.single == true) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('No lock wait while the other transaction held its locks');
}
