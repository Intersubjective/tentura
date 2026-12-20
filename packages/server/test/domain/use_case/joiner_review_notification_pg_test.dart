@Tags(['pg', 'multi-connection', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/invite_acceptance.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/owner_graph_contention.dart';
import '../../support/pg_notification_recorder.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/session_database_di_harness.dart';

const _owner = 'U0000b0100001';
const _joiner = 'U0000b0100002';
const _bystander = 'U0000b0100003';
const _injectedFailure = 'test failure at merge commit';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_JOINER_REVIEW_NOTIFICATION_TEST_DB',
    defaultNamePrefix: 'tentura_test_joiner_review_notification',
    useDevBindings: true,
  );
  final skip = await pgSkipReason(target);

  group('Joiner review notifications', () {
    late Connection writer;
    late PhantomMergeCase merges;
    late String phantom;
    late Set<String> knownWireKinds;

    setUpAll(() async {
      knownWireKinds = _knownRealtimeWireKinds();
      final previousWarning =
          driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(() {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = previousWarning;
      });
      final session = await setUpDisposablePgWriter(
        target: target,
        createPgmer2Extension: true,
      );
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      await enforceOwnerScope(session);
      writer = session.writer;
      addTearDown(() async {
        getIt.skipDoubleRegistration = false;
        await getIt.reset();
      });
      await configureSessionDatabaseTestGraph(target.databaseEnv);
      merges = getIt<PhantomMergeCase>();
    });

    setUp(() async {
      await writer.execute('TRUNCATE TABLE public."user" CASCADE');
      for (final (index, id) in [_owner, _joiner, _bystander].indexed) {
        await writer.execute(
          Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @id, @key)
'''),
          parameters: {
            'id': id,
            'key': pgTestPublicKey('joiner-review-notification', index + 1),
          },
        );
      }
      phantom = await getIt<PhantomCase>().create(
        ownerId: _owner,
        name: 'Neighbour',
      );
    });

    Future<void> barrier(String token) async {
      await writer.execute(
        Sql.named("SELECT pg_notify('entity_changes', @payload)"),
        parameters: {
          'payload': jsonEncode({'entity': 'barrier', 'id': token}),
        },
      );
    }

    Future<PgNotificationRecorder> recordRealtime() async {
      final listener = await Connection.open(
        target.databaseEnv.pgEndpoint,
        settings: target.databaseEnv.pgEndpointSettings,
      );
      addTearDown(listener.close);
      await listener.execute('LISTEN entity_changes');
      final recorder = PgNotificationRecorder(
        listener.channels['entity_changes'],
      );
      addTearDown(recorder.cancel);
      await recorder.drain(sendBarrier: barrier);
      return recorder;
    }

    Future<Result> mergeRows() => writer.execute(
      Sql.named('''
SELECT user_id, origin FROM public.phantom_merge WHERE phantom_id = @phantom
'''),
      parameters: {'phantom': phantom},
    );

    Future<void> acceptInvite() async {
      final invite = await getIt<PhantomCase>().saveInvite(
        ownerId: _owner,
        id: phantom,
        rotate: false,
      );
      expect(
        await getIt<InvitationCase>().acceptAsExisting(
          code: invite,
          userId: _joiner,
        ),
        InviteAcceptance.accepted,
      );
      expect(await mergeRows(), isEmpty);
    }

    Future<T> withMergeCommitFailure<T>(
      Future<T> Function() body, {
      String table = 'phantom_merge',
    }) async {
      await writer.execute('''
CREATE FUNCTION public.test_fail_merge_commit() RETURNS trigger
LANGUAGE plpgsql AS \$\$
BEGIN
  RAISE EXCEPTION '$_injectedFailure';
END;
\$\$
''');
      try {
        await writer.execute('''
CREATE CONSTRAINT TRIGGER test_fail_merge_commit
AFTER INSERT ON public.$table DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION public.test_fail_merge_commit()
''');
        return await body();
      } finally {
        await writer.execute(
          'DROP TRIGGER IF EXISTS test_fail_merge_commit ON public.$table',
        );
        await writer.execute('DROP FUNCTION public.test_fail_merge_commit()');
      }
    }

    void expectCommittedNotifications(PgNotificationRecorder recorder) {
      expect(
        recorder.messages,
        contains(
          allOf(
            containsPair('entity', 'phantom'),
            containsPair('user_ids', contains(_owner)),
          ),
        ),
        reason: 'The owner still receives the private map invalidation.',
      );
      expect(
        recorder.messages,
        everyElement(
          containsPair('user_ids', everyElement(isIn([_owner, _joiner]))),
        ),
        reason: 'A merge owned by one account cannot notify unrelated users.',
      );
      final forJoiner = recorder.messages.where(
        (message) => (message['user_ids'] as List).contains(_joiner),
      );
      expect(
        forJoiner,
        isNotEmpty,
        reason: 'Commit must notify the joiner. Received ${recorder.messages}.',
      );
      expect(
        forJoiner,
        everyElement(containsPair('entity', isIn(knownWireKinds))),
        reason: 'The client must recognize the wire kinds sent to the joiner.',
      );
    }

    test(
      'The worker notifies the joiner after merging an accepted invite',
      () async {
        await acceptInvite();
        final recorder = await recordRealtime();

        await merges.runDue(
          leaseOwner: 'joiner-review-worker',
          clock: DateTime.timestamp,
        );
        await recorder.flush(sendBarrier: barrier);

        expect((await mergeRows()).single.toColumnMap(), {
          'user_id': _joiner,
          'origin': 2,
        });
        expectCommittedNotifications(recorder);
      },
    );

    test(
      'An invite merge retry notifies the joiner only after it commits',
      () async {
        await acceptInvite();
        final recorder = await recordRealtime();

        Future<Map<String, Object?>> readJob() async => (await writer.execute(
          Sql.named('''
SELECT id, state, last_error, next_attempt_at
FROM public.phantom_merge_job
WHERE phantom_id = @phantom AND user_id = @joiner
'''),
          parameters: {'phantom': phantom, 'joiner': _joiner},
        )).single.toColumnMap();

        final rolledBackJob = await withMergeCommitFailure(() async {
          await merges.runDue(
            leaseOwner: 'joiner-review-worker',
            clock: DateTime.timestamp,
          );
          await recorder.flush(sendBarrier: barrier);

          final job = await readJob();
          expect(job['last_error'], contains(_injectedFailure));
          expect(job['state'], 'queued');
          expect(await mergeRows(), isEmpty);
          expect(
            recorder.messages,
            isNot(contains(containsPair('user_ids', contains(_joiner)))),
            reason: 'The worker’s rolled-back merge cannot notify the joiner.',
          );
          return job;
        });
        recorder.messages.clear();

        final retryAt = rolledBackJob['next_attempt_at']! as DateTime;
        await merges.runDue(
          leaseOwner: 'joiner-review-worker',
          clock: () => retryAt,
        );
        await recorder.flush(sendBarrier: barrier);

        final completedJob = await readJob();
        expect(completedJob['id'], rolledBackJob['id']);
        expect(completedJob['state'], 'done');
        expect((await mergeRows()).single.toColumnMap(), {
          'user_id': _joiner,
          'origin': 2,
        });
        expectCommittedNotifications(recorder);
      },
    );

    test(
      'A private link notifies the joiner only when its proposal commits',
      () async {
        await writer.execute(
          Sql.named('''
INSERT INTO public.vote_user (subject, object, amount)
VALUES (@owner, @joiner, 1)
'''),
          parameters: {'owner': _owner, 'joiner': _joiner},
        );
        final recorder = await recordRealtime();

        Future<bool> link() =>
            merges.link(ownerId: _owner, phantomId: phantom, userId: _joiner);

        await withMergeCommitFailure(table: 'phantom_link_proposal', () async {
          await expectLater(
            link(),
            throwsA(
              predicate<Object>(
                (error) => error.toString().contains(_injectedFailure),
                'the injected post-insert failure',
              ),
            ),
          );
          await recorder.flush(sendBarrier: barrier);
          expect(await mergeRows(), isEmpty);
          expect(await merges.pendingLinkProposalIds(_joiner), isEmpty);
          expect(
            recorder.messages,
            isNot(contains(containsPair('user_ids', contains(_joiner)))),
            reason:
                'A rolled-back proposal cannot invalidate the joiner’s review.',
          );
        });
        recorder.messages.clear();

        expect(await link(), isTrue);
        await recorder.flush(sendBarrier: barrier);

        expect(
          await mergeRows(),
          isEmpty,
          reason: 'The link waits for the joiner’s answer.',
        );
        final proposals = await writer.execute(
          Sql.named('''
SELECT p.id, p.user_id, p.state
FROM public.phantom_link_proposal p
WHERE p.phantom_id = @phantom
'''),
          parameters: {'phantom': phantom},
        );
        expect(proposals.single.toColumnMap(), {
          'id': isNotEmpty,
          'user_id': _joiner,
          'state': 'pending',
        });
        expect(await merges.pendingLinkProposalIds(_joiner), [
          proposals.single[0],
        ]);
        expectCommittedNotifications(recorder);
      },
    );
  }, skip: skip);
}

Set<String> _knownRealtimeWireKinds() {
  final file = File('../../docs/contracts/realtime-entity-contract.json');
  final manifest = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  final kinds = (manifest['kinds'] as List).cast<Map<String, dynamic>>();
  return {
    for (final entry in kinds)
      ...(entry['acceptedWireKinds'] as List).cast<String>(),
  };
}
