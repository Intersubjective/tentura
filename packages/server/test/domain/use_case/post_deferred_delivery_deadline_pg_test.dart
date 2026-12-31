@Tags(['pg', 'multi-connection'])
@Timeout(Duration(minutes: 2))
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/forward_delivery_result.dart';
import 'package:tentura_server/domain/entity/phantom_pending_forward.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/use_case/phantom_forward_delivery_case.dart';

import '../../support/pg_wait.dart';
import '../../support/post_forward_delivery_fixture.dart';

final _reportsDelivery = anyOf(
  isTrue,
  isA<ForwardDeliveryResult>(),
  isA<PhantomForwardDelivered>(),
);

Future<void> main() => postDeliveryGroup(
  'Deferred Post delivery deadlines',
  'post_delivery_deadline',
  (db) {
    test(
      'a recovered invite claim lapses if the Post expires during delivery',
      () async {
        final share = await db.publish();
        final merge = await db.interrupt(share);

        await _acrossAvailabilityWait(
          db,
          share.post,
          db.sweep,
          expireWhileWaiting: true,
        );

        await db.expectUnavailable(share.post, joiner, mergeId: merge);
      },
    );

    test(
      'confirming a saved offer cannot admit a recipient after expiry',
      () async {
        final share = await db.publish();
        final merge = await db.linkManually(share);
        final offer = await db.pending(share.post);
        expect(offer, fields({'state': 'offered', 'recipient_id': joiner}));
        await db.expectExcluded(share.post, joiner);

        final outcome = await _acrossAvailabilityWait(
          db,
          share.post,
          () async {
            try {
              return await getIt<PhantomForwardDeliveryCase>().confirm(
                senderId: author,
                id: offer['id']! as String,
                mergeId: merge,
              );
            } on PostNotOpenException {
              return false;
            } on UnauthorizedException {
              return false;
            }
          },
          expireWhileWaiting: true,
        );

        expect(
          outcome,
          isNot(_reportsDelivery),
          reason:
              'Confirming must refuse the expired Post, not report delivery.',
        );
        // A refusal may leave the offer unsettled or record a lapse;
        // neither outcome can leave a forward edge or admit the recipient.
        expect(
          await db.pending(share.post),
          fields({
            'state': isIn(['offered', 'lapsed']),
            'forward_edge_id': null,
          }),
        );
        await db.expectExcluded(share.post, joiner);
      },
    );
    test(
      'a recovered invite claim delivers after waiting if the Post is still open',
      () async {
        final share = await db.publish();
        final merge = await db.interrupt(share);

        await _acrossAvailabilityWait(
          db,
          share.post,
          db.sweep,
          expireWhileWaiting: false,
        );

        await db.expectDelivered(share.post, merge);
      },
    );

    test(
      'confirming a saved offer admits the recipient after waiting if the Post is still open',
      () async {
        final share = await db.publish();
        final merge = await db.linkManually(share);
        final offer = await db.pending(share.post);
        expect(offer, fields({'state': 'offered', 'recipient_id': joiner}));
        await db.expectExcluded(share.post, joiner);

        final confirmed = await _acrossAvailabilityWait(
          db,
          share.post,
          () => getIt<PhantomForwardDeliveryCase>().confirm(
            senderId: author,
            id: offer['id']! as String,
            mergeId: merge,
          ),
          expireWhileWaiting: false,
        );

        expect(confirmed, _reportsDelivery);
        await db.expectDelivered(share.post, merge);
      },
    );
  },
);

Future<T> _acrossAvailabilityWait<T>(
  PostDeliveryFixture db,
  String post,
  Future<T> Function() deliver, {
  required bool expireWhileWaiting,
}) async {
  // Use the fixture's independent writer as the blocker. This does not
  // change the recipient's availability or close the Post. The key must
  // match the recipient availability lock in ForwardEdgeRepository.
  const key = "hashtextextended('user_availability:' || @recipient, 4242)";
  const args = {'recipient': joiner};
  await db.sql('SELECT pg_advisory_lock($key)', args);
  Future<T>? operation;
  try {
    if (expireWhileWaiting) {
      // Set up the short deadline last, preserving the published lifetime.
      await db.sql(
        '''
WITH deadline AS (SELECT clock_timestamp() + interval '4 seconds' AS instant)
UPDATE public.beacon b
SET published_at = deadline.instant - (b.expires_at - b.published_at),
    expires_at = deadline.instant
FROM deadline WHERE b.id = @post
''',
        {'post': post},
      );
    }
    var finished = false;
    // Observe errors after unlocking, not while polling the blocked session.
    operation = deliver().whenComplete(() => finished = true)..ignore();
    final wait = Stopwatch()..start();
    while (true) {
      final rows = await db.sql(
        '''
SELECT a.query_start < b.expires_at
FROM pg_stat_activity a CROSS JOIN public.beacon b
WHERE a.datname = current_database() AND b.id = @post
  AND a.wait_event = 'advisory'
  AND pg_backend_pid() = ANY(pg_blocking_pids(a.pid))
''',
        {'post': post},
      );
      if (rows.isNotEmpty) {
        expect(
          rows.single.single,
          isTrue,
          reason: 'Delivery must reach the availability lock before expiry.',
        );
        break;
      }
      if (finished || wait.elapsed >= kStableStateWait) {
        fail(
          'Deferred delivery did not wait for the recipient availability lock.',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 15));
    }

    if (expireWhileWaiting) {
      // Cross the deadline without editing the locked Post row.
      await db.sql(
        '''
SELECT pg_sleep_until(expires_at + interval '20 milliseconds')
FROM public.beacon WHERE id = @post
''',
        {'post': post},
      );
    }
  } finally {
    await db.sql('SELECT pg_advisory_unlock($key)', args);
  }
  final result = await operation!.timeout(kCompletionWait);
  if (!expireWhileWaiting) {
    expect(
      (await db.sql(
        '''
SELECT clock_timestamp() < expires_at FROM public.beacon WHERE id = @post
''',
        {'post': post},
      )).single.single,
      isTrue,
      reason: 'The positive control must finish before the Post expires.',
    );
  }
  return result;
}
