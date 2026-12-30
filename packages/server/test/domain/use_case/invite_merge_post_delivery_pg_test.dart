@Tags(['pg', 'multi-connection'])
@Timeout(Duration(minutes: 2))
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/port/person_visibility_repository_port.dart';
import 'package:tentura_server/domain/port/user_repository_port.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';
import 'package:tentura_server/domain/use_case/post_case.dart';
import 'package:tentura_server/domain/use_case/user_availability_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/post_forward_delivery_fixture.dart';

Future<void> main() => postDeliveryGroup(
  'Posts shared before a contact joins',
  'invite_merge_post_delivery',
  (db) {
    test(
      'signing up with a personal link admits the new account to the Post',
      () async {
        final share = await db.publish();
        final user = await getIt<UserRepositoryPort>()
            .createInvitedWithCredential(
              invitationId: share.invite,
              type: CredentialType.emailOtp,
              identifier: 'greenhouse@example.test',
              displayName: 'Avery',
            );
        final merge = await db.merge(share, recipient: user.id);
        await db.expectDelivered(share.post, merge, recipient: user.id);
      },
    );

    test(
      'only the existing account accepting the link can read and join',
      () async {
        final share = await db.publish();
        final merge = await db.redeem(share);
        await db.expectDelivered(share.post, merge);
        await db.expectExcluded(share.post, peer);
      },
    );

    test(
      'one receipt matches a direct Post forward and survives another sweep unchanged',
      () async {
        final share = await db.publish();
        await db.connect(peer);
        await db.direct(share.post, peer);
        await db.expectRelay(share.post, peer, postNote);
        final ordinary = (await db.receipts(share.post, peer)).single;

        final merge = await db.redeem(share);
        await db.expectDelivered(share.post, merge);
        final receipt = (await db.receipts(share.post, joiner)).single;
        expect(receipt['presentation_key'], ordinary['presentation_key']);
        expect(receipt['kind'], ordinary['kind']);
        final before = await db.snapshot(share.post, joiner);
        await db.sweep();
        expect(await db.snapshot(share.post, joiner), before);
      },
    );

    group('$deferredPostAvailability on a shared personal link', () {
      for (final signup in [true, false]) {
        test(
          'an ${signup ? 'invited signup' : 'existing-account acceptance'} gets only the active siblings',
          () async {
            final expired = await db.publish();
            final closed = await db.publish(contact: expired.contact);
            final live = await db.publish(contact: expired.contact);
            final request = await db.queueRequest(expired);
            expect(closed.invite, expired.invite);
            expect(live.invite, expired.invite);
            await db.makeUnavailable(expired.post, PostUnavailable.expired);
            await db.makeUnavailable(closed.post, PostUnavailable.closed);
            final unavailable = [expired.post, closed.post];
            final before = {
              for (final post in unavailable) post: await db.lifecycle(post),
            };

            final String recipient;
            if (signup) {
              final user = await getIt<UserRepositoryPort>()
                  .createInvitedWithCredential(
                    invitationId: expired.invite,
                    type: CredentialType.emailOtp,
                    identifier: 'late-contact@example.test',
                    displayName: 'Avery',
                  );
              recipient = user.id;
              expect(recipient, isNot(anyOf(author, joiner, peer, previous)));
            } else {
              await db.accept(expired);
              recipient = joiner;
            }
            final merge = await db.merge(expired, recipient: recipient);
            await db.expectDelivered(live.post, merge, recipient: recipient);
            final requestDelivery = await db.pending(request);
            expect(
              requestDelivery,
              fields({
                'state': 'delivered',
                'merge_id': merge,
                'recipient_id': recipient,
                'forward_edge_id': isA<String>(),
              }),
            );
            expect(await db.edges(request, recipient), [
              fields({
                'id': requestDelivery['forward_edge_id'],
                'sender_id': author,
              }),
            ]);
            await db.expectRelay(request, recipient, postNote);

            for (final post in unavailable) {
              expect(await db.lifecycle(post), before[post]);
              await db.expectUnavailable(post, recipient, mergeId: merge);
            }
          },
        );
      }
    });

    for (final (label, change) in [
      ('closed', 'status = 6'),
      ('rootless', 'post_root_message_id = NULL'),
      ('expired', "expires_at = now() - interval '1 minute'"),
    ]) {
      test(
        'the $label Post lapses silently while the same merge delivers another Post',
        () async {
          final first = await db.publish();
          final second = await db.publish(contact: first.contact);
          expect(second.invite, first.invite);
          await db.accept(first);
          await db.sql('UPDATE public.beacon SET $change WHERE id = @id', {
            'id': first.post,
          });
          final merge = await db.merge(first);
          await db.expectLapsed(first.post, merge);
          await db.expectExcluded(first.post, joiner);
          await db.expectDelivered(second.post, merge);
        },
      );
    }

    for (final parent in [true, false]) {
      test(
        'a non-author sender cannot deliver an open-policy Post ${parent ? 'with' : 'without'} a saved parent edge',
        () async {
          final person = await db.createContact();
          final code = await getIt<PhantomCase>().saveInvite(
            ownerId: author,
            id: person,
            rotate: false,
          );
          final post = (await db.publishPost(peer)).post;
          await db.connect(peer);
          await db.direct(post, author, sender: peer);
          expect(await db.canRead(post, author), isTrue);
          final inbound = (await db.edges(post, author)).single;
          expect(inbound['cancelled_at'], isNull);
          // The reader has a valid inbound edge in both variants. A missing
          // parent pointer alone must not make a sender look like the author.
          await db.writer.executeWithOwnerScopes(
            [author],
            Sql.named('''
INSERT INTO public.phantom_pending_forward
  (id, phantom_id, sender_id, beacon_id, parent_forward_edge_id, note)
VALUES (@id, @person, @owner, @post, @parent, @note)
'''),
            parameters: {
              'id': generateId('PF'),
              'person': person,
              'owner': author,
              'post': post,
              'parent': parent ? inbound['id'] : null,
              'note': postNote,
            },
          );
          final merge = await db.redeem((
            post: post,
            contact: person,
            invite: code,
          ));
          await db.expectLapsed(post, merge);
          await db.expectExcluded(post, joiner);
        },
      );
    }

    test(
      'closing onward forwarding still allows the author to deliver a Post',
      () async {
        final share = await db.publish(policy: BeaconForwardPolicyValue.closed);
        final merge = await db.redeem(share);
        await db.expectDelivered(share.post, merge);
      },
    );

    test(
      'an active author edge satisfies the claim without replacing the note or receipt',
      () async {
        const note = 'Already shared';
        final share = await db.publish();
        await db.connect(joiner);
        await db.direct(share.post, joiner, note: note);
        final original = (await db.edges(share.post, joiner)).single;
        await db.expectRelay(share.post, joiner, note);
        final receipts = await db.receipts(share.post, joiner);

        final merge = await db.redeem(share);
        await db.expectDelivered(share.post, merge, note: note);
        expect(
          (await db.pending(share.post))['forward_edge_id'],
          original['id'],
        );
        expect(await db.edges(share.post, joiner), [original]);
        expect(await db.receipts(share.post, joiner), receipts);
      },
    );

    test(
      'leaving before redemption prevents readmission and repeat notification',
      () async {
        final share = await db.publish();
        await db.connect(joiner);
        await db.direct(share.post, joiner);
        await getIt<PostCase>().leave(userId: joiner, beaconId: share.post);
        final edges = await db.edges(share.post, joiner);
        final receipts = await db.receipts(share.post, joiner);
        expect(edges, hasLength(1));
        expect(receipts, hasLength(1));
        final merge = await db.redeem(share);
        await db.expectLapsed(share.post, merge);
        expect(await db.participants(share.post, joiner), [
          fields({'role': 6, 'room_access': 5}),
        ]);
        expect(await db.edges(share.post, joiner), edges);
        expect(await db.receipts(share.post, joiner), receipts);
        expect(await db.lapseCards(joiner), isEmpty);
      },
    );

    for (final (label, blocker, blocked) in [
      ('author blocks joiner', author, joiner),
      ('joiner blocks author', joiner, author),
    ]) {
      test(
        'delivery stops when the $label after merge',
        () async {
          final share = await db.publish();
          final merge = await db.interrupt(share);
          await db.sql(
            '''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES (@blocker, @blocked, @blocked)
''',
            {'blocker': blocker, 'blocked': blocked},
          );
          await db.sweep();
          await db.expectLapsed(share.post, merge);
          await db.expectExcluded(share.post, joiner);
          await db.sweep();
          await db.expectExcluded(share.post, joiner);
        },
      );
    }

    test(
      'a recipient who pauses incoming forwards gets a silent paused lapse',
      () async {
        final share = await db.publish();
        await db.accept(share);
        final availability = getIt<UserAvailabilityCase>();
        await availability.pause(
          userId: joiner,
          resumeOn: availability
              .todayUtcFrom(DateTime.now())
              .add(const Duration(days: 7)),
        );
        final merge = await db.merge(share);
        await db.expectLapsed(share.post, merge, reason: 'recipient_paused');
        await db.expectExcluded(share.post, joiner);
      },
    );

    test('a dismissed Post lapses without admission or notification', () async {
      final share = await db.publish();
      await db.accept(share);
      await db.sql(
        '''
INSERT INTO public.inbox_item (user_id, beacon_id, status) VALUES (@user, @post, 2)
''',
        {'user': joiner, 'post': share.post},
      );
      final merge = await db.merge(share);
      await db.expectLapsed(share.post, merge);
      await db.expectExcluded(share.post, joiner);
    });

    test('losing mutual visibility after merge prevents the forward', () async {
      final share = await db.publish();
      final merge = await db.interrupt(share);
      await db.writer.executeWithOwnerScopes(
        [author, joiner],
        Sql.named('''
DELETE FROM public.vote_user WHERE (subject = @sender AND object = @user)
  OR (subject = @user AND object = @sender)
'''),
        parameters: {'sender': author, 'user': joiner},
      );
      expect(
        await getIt<PersonVisibilityRepositoryPort>().personVisiblePeerIds(
          viewerId: author,
          peerIds: [joiner],
          context: '',
        ),
        isEmpty,
      );
      await db.sweep();
      await db.expectLapsed(share.post, merge);
      await db.expectExcluded(share.post, joiner);
    });

    test(
      'a stray preapproval on a claimed Post never transfers to its edge',
      () async {
        final share = await db.publish();
        final merge = await db.interrupt(share);
        await db.writer.executeWithOwnerScopes(
          [author],
          Sql.named('''
UPDATE public.phantom_pending_forward SET preapproved_at = now() WHERE beacon_id = @post
'''),
          parameters: {'post': share.post},
        );
        expect(
          await db.pending(share.post),
          fields({'state': 'claimed', 'preapproved_at': isA<DateTime>()}),
        );
        await db.sweep();
        await db.expectDelivered(share.post, merge);
      },
    );

    for (final label in ['both open', 'Post closed', 'Request closed']) {
      test(
        'one link keeps Request preapproval and Post admission separate: $label',
        () async {
          const note = 'Can you help plant seedlings?';
          final person = await db.createContact();
          final request =
              (await db.sql(
                    '''
INSERT INTO public.beacon (user_id, title, description, status, is_discoverable, published_at)
VALUES (@owner, 'Plant seedlings', '', 0, false, now()) RETURNING id
''',
                    {'owner': author},
                  )).single.single!
                  as String;
          final link = await getIt<PhantomCase>().forwardRequest(
            ownerId: author,
            phantomId: person,
            beaconId: request,
            note: note,
            preapprove: true,
          );
          final share = await db.publish(contact: person);
          expect(share.invite, link);
          final queued = await db.pending(request);
          expect(queued['preapproved_at'], isA<DateTime>());
          final closedRequest = label == 'Request closed';
          final closedPost = label == 'Post closed';
          if (closedPost || closedRequest) {
            await db.sql('UPDATE public.beacon SET status = 6 WHERE id = @id', {
              'id': closedPost ? share.post : request,
            });
          }
          final merge = await db.redeem(share);
          if (closedRequest) {
            await db.expectLapsed(request, merge);
            expect(await db.edges(request, joiner), isEmpty);
            expect(await db.receipts(request, joiner), isEmpty);
            expect(await db.lapseCards(joiner), [
              fields({
                'source_event_key': 'requestForwardLapsed:${queued['id']}',
                'actor_user_id': author,
                'account_id': joiner,
                'id': isNotNull,
              }),
            ]);
          } else {
            final edge = (await db.edges(request, joiner)).single;
            expect(
              edge,
              fields({
                'sender_id': author,
                'cancelled_at': null,
                'preapproved_at': isA<DateTime>(),
              }),
            );
            expect(
              await db.pending(request),
              fields({
                'state': 'delivered',
                'merge_id': merge,
                'recipient_id': joiner,
                'forward_edge_id': edge['id'],
              }),
            );
            await db.expectRelay(request, joiner, note);
          }
          expect(
            await db.participants(request, joiner),
            isNot(contains(containsPair('role', 6))),
          );
          if (closedPost) {
            await db.expectLapsed(share.post, merge);
            await db.expectExcluded(share.post, joiner);
          } else {
            await db.expectDelivered(
              share.post,
              merge,
              closedRequest: closedRequest,
            );
          }
        },
      );
    }
  },
);
