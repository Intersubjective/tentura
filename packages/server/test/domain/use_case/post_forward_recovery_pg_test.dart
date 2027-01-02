@Tags(['pg', 'multi-connection'])
@Timeout(Duration(minutes: 2))
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';
import 'package:tentura_server/domain/use_case/post_case.dart';
import 'package:tentura_server/domain/use_case/user_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/invite_unlink_fixture.dart';
import '../../support/post_forward_delivery_fixture.dart';

Future<void> main() => postDeliveryGroup(
  'Recovering Post delivery after an invitation merge',
  'post_forward_recovery',
  (db) {
    test(
      'the next sweep delivers a missed Post once and respects cancellation',
      () async {
        final share = await db.publish();
        final merge = await db.interrupt(share);
        await db.sweep();
        await db.expectDelivered(share.post, merge);
        final delivered = await db.pending(share.post);
        final edgeId = delivered['forward_edge_id']! as String;
        final receipt = (await db.receipts(share.post, joiner)).single;

        expect(await db.edges(share.post, joiner), [
          fields({'id': edgeId, 'recipient_read_at': null}),
        ]);
        expect(
          await getIt<ForwardCase>().cancelForward(
            edgeId: edgeId,
            senderId: author,
          ),
          isTrue,
        );
        expect(await db.pending(share.post), delivered);
        expect(await db.edges(share.post, joiner), [
          fields({
            'id': edgeId,
            'cancelled_at': isA<DateTime>(),
          }),
        ]);
        expect(await db.participants(share.post, joiner), [
          fields({'role': 6, 'room_access': 0}),
        ]);
        expect(await db.receipts(share.post, joiner), [
          containsPair('id', receipt['id']),
        ]);
        final cancelled = await db.snapshot(share.post, joiner);
        await db.sweep();
        await db.sweep();
        expect(await db.snapshot(share.post, joiner), cancelled);
        expect(await db.canRead(share.post, joiner), isFalse);
      },
    );

    test(
      'overlapping sweeps give the same joiner just one admission and receipt',
      () async {
        final share = await db.publish();
        final merge = await db.interrupt(share);
        await db.overlapSweeps();
        await db.expectDelivered(share.post, merge);
        final once = await db.snapshot(share.post, joiner);
        await db.sweep();
        expect(await db.snapshot(share.post, joiner), once);
      },
    );

    test('a Post closed after the claim lapses silently on recovery', () async {
      final share = await db.publish();
      final merge = await db.interrupt(share);
      await db.sql('UPDATE public.beacon SET status = 6 WHERE id = @post', {
        'post': share.post,
      });
      await db.sweep();
      await db.expectLapsed(share.post, merge);
      await db.expectExcluded(share.post, joiner);
    });

    test('sweeps preserve a voluntary leave after invite delivery', () async {
      final share = await db.publish();
      final merge = await db.redeem(share);
      await db.expectDelivered(share.post, merge);
      final edge = (await db.edges(share.post, joiner)).single;
      final receipt = (await db.receipts(share.post, joiner)).single;
      await getIt<PostCase>().leave(userId: joiner, beaconId: share.post);
      expect(await db.participants(share.post, joiner), [
        fields({'role': 6, 'room_access': 5}),
      ]);
      final left = await db.snapshot(share.post, joiner);
      await db.sweep();
      await db.sweep();
      expect(await db.snapshot(share.post, joiner), left);
      // Leaving can update rejection fields on the original edge. Neither
      // leaving nor replay should have created a replacement edge or receipt.
      expect(await db.edges(share.post, joiner), [
        containsPair('id', edge['id']),
      ]);
      expect(await db.receipts(share.post, joiner), [
        containsPair('id', receipt['id']),
      ]);
    });

    // Keep an eligible claim in the same recovery batch. A worker that skips
    // every Post must not pass a negative test just by doing nothing.
    Future<void> recoverAlongsideLivePost() async {
      final live = await db.publish(contact: await db.createContact('Blair'));
      final merge = await db.interrupt(live, recipient: peer);
      await db.sweep();
      await db.expectDelivered(live.post, merge, recipient: peer);
    }

    Future<void> expectGone(String post) async {
      expect(
        await db.pending(post),
        fields({
          'state': 'lapsed',
          'lapse_reason': 'recipient_gone',
          'forward_edge_id': null,
        }),
      );
      for (final user in [joiner, previous, peer]) {
        await db.expectExcluded(post, user);
      }
    }

    test(
      'recovery lapses an erased recipient without losing another live Post',
      () async {
        final share = await db.publish();
        await db.interrupt(share);
        expect(await getIt<UserCase>().deleteById(id: joiner), isTrue);
        expect(
          await db.pending(share.post),
          containsPair('state', 'claimed'),
        );
        await recoverAlongsideLivePost();
        await expectGone(share.post);
      },
    );

    test(
      'only current claims deliver, never the old or replacement account for a stale claim',
      () async {
        final share = await db.publish();
        final current = await db.interrupt(share);
        await db.connect(previous);
        final stale = generateId('PM');
        await db.writer.executeWithOwnerScopes(
          [author],
          Sql.named('''
WITH old_merge AS (
  INSERT INTO public.phantom_merge
    (id, phantom_id, owner_id, user_id, origin, undo, created_at, undone_at)
  VALUES (@old, @contact, @owner, @previous, 2, '{}'::jsonb,
          now() - interval '2 days', now() - interval '1 day') RETURNING id
)
UPDATE public.phantom_pending_forward
SET merge_id = (SELECT id FROM old_merge), recipient_id = @previous
WHERE beacon_id = @post
'''),
          parameters: {
            'old': stale,
            'contact': share.contact,
            'owner': author,
            'previous': previous,
            'post': share.post,
          },
        );
        expect(
          await db.pending(share.post),
          fields({
            'state': 'claimed',
            'merge_id': stale,
            'recipient_id': previous,
          }),
        );
        expect(
          (await db.sql(
            '''
SELECT current_merge_id, merged_user_id FROM public.phantom WHERE id = @contact
''',
            {'contact': share.contact},
          )).single.toList(),
          [current, joiner],
        );
        await recoverAlongsideLivePost();
        await expectGone(share.post);
      },
    );

    test(
      'undo restores the pending Chat while sweeps deliver other current claims',
      () async {
        await seedOtherConnection(db.writer, author);
        final share = await db.publish();
        final merge = await db.interrupt(share);
        expect(
          await getIt<PhantomMergeCase>().unmerge(
            confirmTrustLoss: true,
            ownerId: author,
            phantomId: share.contact,
            mergeId: merge,
          ),
          isTrue,
        );
        final restored = await db.pending(share.post);
        expect(
          restored,
          fields({
            'state': 'pending',
            'merge_id': null,
            'recipient_id': null,
            'forward_edge_id': null,
            'lapse_reason': null,
          }),
        );
        await recoverAlongsideLivePost();
        await db.sweep();
        expect(await db.pending(share.post), restored);
        await db.expectExcluded(share.post, joiner);
        await db.expectExcluded(share.post, peer);
      },
    );
    group('$deferredPostAvailability after unmerge', () {
      Future<void> unmerge(PendingPost share, String merge) async {
        expect(
          await getIt<PhantomMergeCase>().unmerge(
            confirmTrustLoss: true,
            ownerId: author,
            phantomId: share.contact,
            mergeId: merge,
          ),
          isTrue,
        );
      }

      for (final cause in PostUnavailable.values) {
        for (final offered in [false, true]) {
          final state = offered ? 'offered' : 'claimed';
          test(
            'undo and a second personal invite cannot revive a $state share of an ${cause.name} Post',
            () async {
              final share = await db.publish();
              final merge = offered
                  ? await db.linkManually(share)
                  : await db.interrupt(share);
              expect(
                await db.pending(share.post),
                fields({
                  'state': state,
                  'merge_id': merge,
                  'recipient_id': joiner,
                }),
              );
              await db.makeUnavailable(share.post, cause);
              if (!offered) await seedOtherConnection(db.writer, author);
              await unmerge(share, merge);
              await db.expectUnavailable(share.post, joiner);
              final lapsed = await db.pending(share.post);

              // Ensure a new code: the merge consumed or revoked the old one.
              // Deliver a live share too, so a no-op second merge cannot pass.
              final code = await getIt<PhantomCase>().saveInvite(
                ownerId: author,
                id: share.contact,
                rotate: false,
              );
              expect(code, isNot(share.invite));
              final live = await db.publish(contact: share.contact);
              expect(live.invite, code);
              await db.accept(live, recipient: previous);
              final nextMerge = await db.merge(live, recipient: previous);
              await db.expectDelivered(
                live.post,
                nextMerge,
                recipient: previous,
              );
              await db.sweep();
              expect(await db.pending(share.post), lapsed);
              await db.expectUnavailable(share.post, previous);
              await db.expectUnavailable(share.post, joiner);
            },
          );
        }
      }

      test(
        'undo restores the still-open manual offer to an unassigned pending share',
        () async {
          final share = await db.publish();
          final merge = await db.linkManually(share);
          expect(
            await db.pending(share.post),
            containsPair('state', 'offered'),
          );
          await unmerge(share, merge);
          expect(
            await db.pending(share.post),
            fields({
              'state': 'pending',
              'merge_id': null,
              'recipient_id': null,
            }),
          );
          await db.expectExcluded(share.post, joiner);
        },
      );
    });
  },
);
