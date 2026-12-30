@Tags(['pg', 'multi-connection'])
library;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/invite_acceptance.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/phantom_merge_repository_port.dart';
import 'package:tentura_server/domain/port/phantom_merge_wake_port.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/owner_graph_contention.dart' show enforceOwnerScope;
import '../../support/pg_test_public_keys.dart';
import '../../support/phantom_invite_batch_locks.dart';
import '../../support/session_database_di_harness.dart';
import '../../support/post_pending_forward_pg_fixture.dart';

const _owner = 'Uinvbatch0001';
const _joining = 'Uinvbatch0002';
const _linked = 'Uinvbatch0003';
const _other = 'Uinvbatch0004';

typedef _Invite = ({String? code, String? reason});

Future<Map<String, _Invite>> _ensure(List<String> ids) async {
  final rows = await getIt<PhantomCase>().phantomInviteEnsureBatch(
    ownerId: _owner,
    ids: ids,
  );
  expect(rows, hasLength(ids.length));
  final result = {
    for (final row in rows)
      row.phantomId: (code: row.code, reason: row.reason?.name),
  };
  expect(result.keys, unorderedEquals(ids));
  return result;
}

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_PHANTOM_INVITE_BATCH_TEST_DB',
    defaultNamePrefix: 'tentura_test_phantom_invite_batch',
    useDevBindings: true,
  );
  final skip = await pgSkipReason(target);
  group('Preparing private map invitations in one owner transaction', () {
    late Connection writer;

    setUpAll(() async {
      final warning = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(() {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = warning;
      });
      final session = await setUpDisposablePgWriter(target: target);
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      await enforceOwnerScope(session);
      writer = session.writer;
      addTearDown(() async {
        getIt.skipDoubleRegistration = false;
        await getIt.reset();
      });
      // Leave accepted invitations queued until the batch has observed them.
      getIt.registerSingleton<PhantomMergeWakePort>(
        const PhantomMergeWakePort.disabled(),
      );
      await configureSessionDatabaseTestGraph(target.databaseEnv);
    });

    setUp(() async {
      await writer.execute('TRUNCATE public."user" CASCADE');
      for (final (index, id) in [_owner, _joining, _linked, _other].indexed) {
        await writer.execute(
          Sql.named(
            'INSERT INTO public."user" (id, display_name, public_key) '
            'VALUES (@id, @name, @key)',
          ),
          parameters: {
            'id': id,
            'name': 'Account $index',
            'key': pgTestPublicKey('invite-batch', index + 1),
          },
        );
      }
    });

    Future<List<String>> contacts(int count) async => [
      for (var i = 0; i < count; i++)
        await getIt<PhantomCase>().create(ownerId: _owner, name: 'Contact $i'),
    ];

    Future<String> saveInvite(String id) => getIt<PhantomCase>().saveInvite(
      ownerId: _owner,
      id: id,
      rotate: false,
    );

    Future<List<(String, String)>> invitations() async => [
      for (final row in await writer.execute(
        'SELECT phantom_id, id FROM public.invitation WHERE phantom_id IS NOT NULL',
      ))
        (row.first! as String, row.last! as String),
    ];

    group('Posts pending for saved people', () {
      Future<String> forwardRequest(String phantom, String title) async {
        final request =
            (await writer.execute(
                  Sql.named('''
INSERT INTO public.beacon (user_id, title, description, status, published_at)
VALUES (@owner, @title, '', 0, now()) RETURNING id
'''),
                  parameters: {'owner': _owner, 'title': title},
                )).single.single!
                as String;
        await getIt<PhantomCase>().forwardRequest(
          ownerId: _owner,
          phantomId: phantom,
          beaconId: request,
          note: '',
        );
        return request;
      }

      test(
        'implicit invite metadata uses the newest pending Request, not a newer Post',
        () async {
          final [mixed, postOnly] = await contacts(2);
          final earlier = await forwardRequest(mixed, 'Older game night');
          await writer.executeWithOwnerScopes(
            [_owner],
            Sql.named('''
UPDATE public.phantom_pending_forward
SET created_at = now() - interval '1 day'
WHERE beacon_id = @earlier AND phantom_id = @mixed
'''),
            parameters: {'earlier': earlier, 'mixed': mixed},
          );
          const title = 'Organize the book swap';
          final request = await forwardRequest(mixed, title);
          final codes = {
            for (final id in [mixed, postOnly]) id: await saveInvite(id),
          };
          await seedPendingPost(
            writer,
            owner: _owner,
            phantoms: [mixed, postOnly],
          );

          final rows = await getIt<PhantomCase>().phantomInviteEnsureBatch(
            ownerId: _owner,
            ids: [mixed, postOnly],
          );
          expect({for (final row in rows) row.phantomId: row.code}, codes);
          expect(
            {for (final row in rows) row.phantomId: row.share?.id},
            {
              mixed: request,
              postOnly: null,
            },
          );
          expect(
            {for (final row in rows) row.phantomId: row.share?.title},
            {
              mixed: title,
              postOnly: null,
            },
          );
        },
      );

      test(
        'an explicit Post is refused without minting invites or changing pending rows',
        () async {
          final [shared, fresh] = await contacts(2);
          final post = await seedPendingPost(
            writer,
            owner: _owner,
            phantoms: [shared],
          );
          final pending = await pendingForwardSnapshot(writer, _owner);
          expect(await invitations(), isEmpty);

          // The fresh person alone already exercises rollback after finding no share.
          // A preexisting Post row must not let the other call bypass validation.
          for (final ids in [
            [fresh],
            [shared, fresh],
            [shared],
          ]) {
            await expectLater(
              getIt<PhantomCase>().phantomInviteEnsureBatch(
                ownerId: _owner,
                ids: ids,
                requestId: post,
              ),
              throwsA(isA<BeaconNotRequestException>()),
            );
            expect(await invitations(), isEmpty);
            expect(await pendingForwardSnapshot(writer, _owner), pending);
          }
        },
      );

      test(
        'read-only preparation for an explicit Post returns only the live code',
        () async {
          final person = (await contacts(1)).single;
          final code = await saveInvite(person);
          final post = await seedPendingPost(
            writer,
            owner: _owner,
            phantoms: [person],
          );
          final pending = await pendingForwardSnapshot(writer, _owner);
          final row = (await getIt<PhantomCase>().phantomInviteEnsureBatch(
            ownerId: _owner,
            ids: [person],
            requestId: post,
            createMissing: false,
          )).single;
          expect(row.code, code);
          expect(row.share, isNull);
          expect(await invitations(), [(person, code)]);
          expect(await pendingForwardSnapshot(writer, _owner), pending);
        },
      );

      test(
        'an explicit Request queues once alongside an existing pending Post',
        () async {
          final [other, person] = await contacts(2);
          final post = await seedPendingPost(
            writer,
            owner: _owner,
            phantoms: [person],
          );
          const title = 'Deliver library books';
          final request = await forwardRequest(other, title);
          Future<List<Map<String, Object?>>> forPerson() async =>
              (await pendingForwardSnapshot(
                writer,
                _owner,
              )).where((row) => row['phantom_id'] == person).toList();
          final before = (await forPerson()).single;
          expect(
            before,
            allOf(
              containsPair('beacon_id', post),
              containsPair('state', 'pending'),
            ),
          );
          final code = await saveInvite(person);

          for (final first in [true, false]) {
            final row = (await getIt<PhantomCase>().phantomInviteEnsureBatch(
              ownerId: _owner,
              ids: [person],
              requestId: request,
            )).single;
            expect(row.code, code);
            expect(row.shareQueued, first);
            expect(row.share?.id, request);
            expect(row.share?.title, title);
            expect(
              await forPerson(),
              unorderedEquals([
                before,
                allOf(
                  containsPair('beacon_id', request),
                  containsPair('state', 'pending'),
                ),
              ]),
            );
          }
        },
      );
    });

    test('50 people get distinct codes that a second batch reuses', () async {
      final ids = await contacts(50);
      final first = await _ensure(ids);
      final stored = await invitations();
      expect(stored.map((row) => row.$1), unorderedEquals(ids));
      expect(stored.map((row) => row.$2).toSet(), hasLength(50));
      for (final (id, code) in stored) {
        expect(first[id], (code: code, reason: null));
      }
      expect(await _ensure(ids.reversed.toList()), first);
      expect(await invitations(), unorderedEquals(stored));
    });

    test('51 people are rejected without committing a partial batch', () async {
      final ids = await contacts(51);
      await expectLater(
        _ensure(ids),
        throwsA(
          anyOf(isA<IdWrongException>(), isA<PayloadTooLargeException>()),
        ),
      );
      expect(await invitations(), isEmpty);
    });

    test(
      'joining, merged and foreign people are skipped individually while neighbours get codes',
      () async {
        final ids = await contacts(4);
        final joining = ids[1];
        final merged = ids[2];
        final foreign = await getIt<PhantomCase>().create(
          ownerId: _other,
          name: 'Private contact',
        );
        final claimed = await saveInvite(joining);
        expect(
          await getIt<InvitationCase>().acceptAsExisting(
            code: claimed,
            userId: _joining,
          ),
          InviteAcceptance.accepted,
        );
        expect(
          await getIt<PhantomMergeCase>().merge(
            ownerId: _owner,
            phantomId: merged,
            userId: _linked,
            origin: PhantomMergeOrigin.manualLink.code,
          ),
          isA<PhantomMerged>(),
        );
        final job = await writer.execute(
          Sql.named('''
SELECT j.state FROM public.invitation i
JOIN public.phantom_merge_job j ON j.invitation_id = i.id
WHERE i.id = @code AND i.invited_id = @account
'''),
          parameters: {'code': claimed, 'account': _joining},
        );
        expect(job.single.single, 'queued');
        final rows = await _ensure([
          ids.first,
          joining,
          foreign,
          merged,
          ids.last,
        ]);
        expect(rows[joining], (code: null, reason: 'joining'));
        expect(rows[merged], (code: null, reason: 'merged'));
        expect(rows[foreign]!.code, isNull);
        expect(rows[foreign]!.reason, anyOf('notFound', 'not_found'));
        for (final id in [ids.first, ids.last]) {
          expect(rows[id]!.code, isNotEmpty);
          expect(rows[id]!.reason, isNull);
        }
        expect(
          await invitations(),
          unorderedEquals([
            (joining, claimed),
            (ids.first, rows[ids.first]!.code),
            (ids.last, rows[ids.last]!.code),
          ]),
        );
      },
    );

    test(
      'the owner scope covers invitation locks acquired in ascending code order across people',
      () async {
        final ids = await contacts(3);
        final existing = {for (final id in ids) id: await saveInvite(id)};
        final rows = await checkInviteBatchLocks(writer, _owner, _ensure);
        for (final id in ids) {
          expect(rows[id], (code: existing[id], reason: null));
        }
      },
      timeout: const Timeout(Duration(seconds: 75)),
    );
  }, skip: skip);
}
