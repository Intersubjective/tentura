@Tags(['pg', 'multi-connection'])
library;

// Statements on one connection are separate steps of an interleaving.
// ignore_for_file: cascade_invocations

import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/beacon_hierarchy_repository.dart';
import 'package:tentura_server/data/repository/beacon_room_repository.dart';
import 'package:tentura_server/data/repository/polling_act_repository.dart';
import 'package:tentura_server/data/repository/polling_repository.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/policy/discussion_product_policy.dart';
import 'package:tentura_server/domain/port/polling_act_repository_port.dart';
import 'package:tentura_server/domain/use_case/polling_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_wait.dart';
import '../../support/post_write_guard_fixture.dart';

/// The two ways a vote is taken back: (poll type, score sent).
const _removals = <String, (String, int?)>{
  'a score of 0 in a range poll': ('range', 0),
  'choosing a chosen option again in a multiple-choice poll': (
    'multiple',
    null,
  ),
};

const _readVote =
    'SELECT count(*)::int FROM public.polling_act '
    "WHERE author_id = '$guardAuthor' AND polling_variant_id = '$guardVariant'";

/// Runs [around] in the gap between the use case's read-only check and the
/// vote transaction.
final class _Between implements PollingActRepositoryPort {
  _Between(this.inner);

  final PollingActRepositoryPort inner;
  Future<void> Function(Future<void> Function() write)? around;

  @override
  Future<void> upsert({
    required String authorId,
    required String pollingId,
    required List<String> variantIds,
    required String pollType,
    required bool allowRevote,
    int? score,
  }) {
    Future<void> write() => inner.upsert(
      authorId: authorId,
      pollingId: pollingId,
      variantIds: variantIds,
      pollType: pollType,
      allowRevote: allowRevote,
      score: score,
    );
    return around?.call(write) ?? write();
  }
}

final _readOnly = throwsA(
  isA<BeaconCreateException>().having(
    (e) => e.description,
    'description',
    'Discussion is read-only for this request',
  ),
);

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_POST_VOTE_REMOVAL_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_post_vote_removal',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late DisposablePgWriterSession session;
  late TenturaDb db;
  late Connection writer;
  late Connection closer;
  late _Between votes;
  late PollingCase polls;

  setUpAll(() async {
    session = await setUpDisposablePgWriter(target: target);
    writer = session.writer;
    db = openDisposablePgDatabase(target);
    closer = await Connection.open(
      target.databaseEnv.pgEndpoint,
      settings: target.databaseEnv.pgEndpointSettings,
    );
  });
  tearDownAll(() async {
    await closer.close();
    await tearDownDisposablePgWriter(session: session, drift: db);
  });
  setUp(() async {
    await seedPostWriteGuard(writer);
    votes = _Between(PollingActRepository(db));
    polls = PollingCase(
      votes,
      PollingRepository(db),
      BeaconRoomRepository(db),
      BeaconHierarchyRepository(db),
      const ProductionDiscussionProductPolicy(),
      env: Env(environment: Environment.test),
      logger: Logger('ArchivedPostVoteRemoval'),
    );
  });

  Future<void> seedVote(String pollType) async {
    await writer.execute(
      "UPDATE public.polling SET poll_type = '$pollType' "
      "WHERE id = '$guardPoll'",
    );
    await writer.execute('''
INSERT INTO public.polling_act (author_id, polling_id, polling_variant_id, score)
VALUES ('$guardAuthor', '$guardPoll', '$guardVariant', 4)
''');
  }

  Future<bool> takeBack(int? score) => polls.vote(
    authorId: guardAuthor,
    pollingId: guardPoll,
    variantIds: [guardVariant],
    score: score,
  );

  Future<Object?> voteCount() async =>
      (await writer.execute(_readVote)).single.single;

  Future<bool> someoneWaitsOnALock() async =>
      (await writer.execute('''
SELECT count(*)::int FROM pg_stat_activity
WHERE datname = current_database() AND wait_event_type = 'Lock'
''')).single.single !=
      0;

  for (final MapEntry(key: name, value: (pollType, score))
      in _removals.entries) {
    group(name, () {
      test('removes the vote on an active Post', () async {
        await seedVote(pollType);
        expect(await takeBack(score), isTrue);
        expect(await voteCount(), 0);
      });

      for (final state in ['closed', 'expired', 'deleted']) {
        test(
          'is refused as read-only, keeping the vote, when the Post is $state '
          'just after the read-only check',
          () async {
            await seedVote(pollType);
            votes.around = (write) async {
              await archiveGuardPost(closer, state);
              await write();
            };

            await expectLater(takeBack(score), _readOnly);
            expect(await voteCount(), 1);
          },
        );
      }

      test(
        'waits for a close that is still committing, then is refused and '
        'keeps the vote',
        () async {
          await seedVote(pollType);
          votes.around = (write) async {
            await closer.execute('BEGIN');
            var committed = false;
            var finished = false;
            Future<void>? running;
            try {
              await archiveGuardPost(closer, 'closed');
              running = write().whenComplete(() => finished = true);
              running.ignore();
              final budget = Stopwatch()..start();
              while (!finished &&
                  !await someoneWaitsOnALock() &&
                  budget.elapsed < kStableStateWait) {
                await Future<void>.delayed(const Duration(milliseconds: 20));
              }
              await closer.execute('COMMIT');
              committed = true;
            } finally {
              if (!committed) await closer.execute('ROLLBACK');
            }
            await running.timeout(kCompletionWait);
          };

          await expectLater(takeBack(score), _readOnly);
          expect(await voteCount(), 1);
        },
      );
    });
  }

  group('votes on an archived Post do not block deletion', () {
    for (final (what, statement) in [
      ('the Post', "DELETE FROM public.beacon WHERE id = '$guardPost'"),
      ('its poll', "DELETE FROM public.polling WHERE id = '$guardPoll'"),
      (
        "the voter's account",
        '''
DELETE FROM public."user" WHERE id = '$guardMember'
''',
      ),
    ]) {
      test('of $what', () async {
        await writer.execute('''
INSERT INTO public.polling_act (author_id, polling_id, polling_variant_id, score)
VALUES ('$guardMember', '$guardPoll', '$guardVariant', 4)
''');
        await archiveGuardPost(writer, 'closed');

        await writer.execute(statement);

        // Removing the Post leaves the poll row, and with it the vote.
        if (what == 'the Post') {
          expect(
            await writer.execute(
              "SELECT 1 FROM public.beacon WHERE id = '$guardPost'",
            ),
            isEmpty,
          );
        } else {
          expect(
            (await writer.execute(
              'SELECT count(*)::int FROM public.polling_act',
            )).single.single,
            0,
          );
        }
      });
    }
  });
}
