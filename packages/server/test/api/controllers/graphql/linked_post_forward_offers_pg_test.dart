@Tags(['pg', 'multi-connection'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';

import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart' show Handler, Request;
import 'package:test/test.dart';

import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/notification_kind.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/notification/notification_copy_renderer.dart';
import 'package:tentura_server/domain/notification/notification_identity.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../support/disposable_pg_target.dart';
import '../../../support/link_proposal_confirm.dart';
import '../../../support/owner_graph_contention.dart';
import '../../../support/post_forward_delivery_fixture.dart';

const _name = 'Anna';

Future<void> main() => postDeliveryGroup(
  'Manual links and saved Post deliveries',
  'linked_post_offers',
  (db) {
    late _App app;
    setUp(() async {
      app = _App(db, (await getIt.getAsync<RootRouter>()).routeHandler());
      await db.sql(
        'UPDATE public."user" SET display_name = @name WHERE id = @user',
        {'name': _name, 'user': joiner},
      );
    });

    Future<_Offer> offer() async {
      final saved = await db.publish();
      final merge = await app.link(saved.contact);
      return (
        post: saved.post,
        id: await app.pendingId(saved.post),
        merge: merge,
      );
    }

    test(
      'linking and sweeping leave a private Post offer without admission',
      () async {
        final saved = await offer();
        final original = await db.pending(saved.post);
        expect(original, _offered(saved.merge, joiner));
        await app.expectExcluded(saved.post, joiner);
        final cards = await app.offers(saved.post, saved.id);
        expect(cards, [
          fields({
            'targetEntityId': saved.id,
            'beaconId': saved.post,
            'beaconKind': 1,
            'postRootExcerpt': postBody,
          }),
        ]);
        expect(
          _payload(cards.single),
          fields({
            'mergeId': saved.merge,
            'recipientId': joiner,
            'displayName': _name,
          }),
        );
        for (final viewer in [joiner, peer]) {
          expect(
            await app.offers(saved.post, saved.id, actor: viewer),
            isEmpty,
          );
          _refused(await app.confirm(saved, actor: viewer), code: '1002');
          expect(await db.pending(saved.post), original);
          await app.expectExcluded(saved.post, joiner);
          await app.expectExcluded(saved.post, peer);
        }
        await db.sweep();
        expect(await db.pending(saved.post), original);
        await app.expectExcluded(saved.post, joiner);
        expect(await app.offers(saved.post, saved.id), cards);
      },
    );

    for (final photoOnly in [false, true]) {
      for (final locale in ['en', 'ru']) {
        test(
          'Activity calls a ${photoOnly ? 'photo-only' : 'text'} Post a post in $locale',
          () async {
            final saved = await db.publish(photoOnly: photoOnly);
            await app.link(saved.contact);
            final cards = await app.offers(
              saved.post,
              await app.pendingId(saved.post),
            );
            expect(cards, hasLength(1));
            if (photoOnly) {
              final root = await db.rows(
                '''
SELECT m.body, a.image_id::text AS image_id
FROM public.beacon b
JOIN public.beacon_room_message m ON m.id = b.post_root_message_id
JOIN public.beacon_room_message_attachment a ON a.message_id = m.id
WHERE b.id = @post
''',
                {'post': saved.post},
              );
              expect(root, [
                fields({'body': '', 'image_id': isNotEmpty}),
              ]);
            }
            expectPostCopy(await app.render(cards.single, locale), locale);
          },
        );
      }
    }

    for (final concurrent in [false, true]) {
      test(
        'confirmation delivers once with ${concurrent ? 'overlapping attempts' : 'a later replay'}',
        () async {
          final saved = await offer();
          await app.expectExcluded(saved.post, joiner);
          if (concurrent) {
            late Future<List<DeliveryRow>> replies;
            await whileOwnerGraphScopeHeld(
              getIt<OwnerGraphTransactionPort>(),
              author,
              () async {
                replies = Future.wait([app.confirm(saved), app.confirm(saved)]);
                expect(
                  await waitsForOwnerGraphScope(db.writer, author, replies),
                  isTrue,
                );
              },
            );
            final results = await replies.timeout(ownerGraphWriteLimit);
            expect(results.where((reply) => reply['data'] != null), [
              {
                'data': {'phantomForwardConfirm': true},
              },
            ]);
            _refused(
              results.singleWhere((reply) => reply['data'] == null),
              code: '1002',
            );
          } else {
            _success(await app.confirm(saved), 'phantomForwardConfirm', true);
            await db.expectDelivered(saved.post, saved.merge);
            final once = await db.snapshot(saved.post, joiner);
            _refused(await app.confirm(saved), code: '1002');
            expect(await db.snapshot(saved.post, joiner), once);
          }
          await db.expectDelivered(saved.post, saved.merge);
          expect(await app.offers(saved.post, saved.id), isEmpty);
        },
      );
    }

    test(
      'forwarding by saved offer refuses the wrong publication and recipient before delivering once',
      () async {
        final saved = await offer();
        final other = (await db.publishPost(author)).post;
        await db.connect(peer);
        final original = await db.pending(saved.post);
        for (final (post, recipient) in [(other, joiner), (saved.post, peer)]) {
          _refused(
            await app.forward(saved, post: post, recipient: recipient),
            code: '1002',
          );
          expect(await db.pending(saved.post), original);
          for (final (beacon, user) in [
            (saved.post, joiner),
            (other, joiner),
            (saved.post, peer),
          ]) {
            await app.expectExcluded(beacon, user);
          }
        }
        _success(
          await app.forward(saved, post: saved.post, recipient: joiner),
          'beaconForward',
          {
            'deliveredRecipientIds': [joiner],
          },
        );
        await db.expectDelivered(saved.post, saved.merge);
        final once = await db.snapshot(saved.post, joiner);
        _refused(
          await app.forward(saved, post: saved.post, recipient: joiner),
          code: '1002',
        );
        expect(await db.snapshot(saved.post, joiner), once);
        expect(await app.offers(saved.post, saved.id), isEmpty);
      },
    );

    test(
      'only the author can dismiss a prompt and later deliver the same saved Post',
      () async {
        final first = await db.publish();
        final second = await db.publish(contact: first.contact);
        final merge = await app.link(first.contact);
        final saved = (
          post: first.post,
          id: await app.pendingId(first.post),
          merge: merge,
        );
        final otherId = await app.pendingId(second.post);
        final before = await app.offers(saved.post, saved.id);
        final other = await app.offers(second.post, otherId);
        expect(before, hasLength(1));
        expect(other, hasLength(1));
        final original = await db.pending(saved.post);
        final untouched = await db.pending(second.post);
        _refused(await app.cancel(saved, actor: joiner), code: '1002');
        expect(await app.offers(saved.post, saved.id), before);
        expect(await db.pending(saved.post), original);
        await app.expectExcluded(saved.post, joiner);
        _success(await app.cancel(saved), 'phantomForwardCancel', true);
        for (final sweep in [false, true]) {
          if (sweep) await db.sweep();
          expect(await app.offers(saved.post, saved.id), isEmpty);
          expect(await db.pending(saved.post), original);
          expect(await db.pending(second.post), untouched);
          expect(await app.offers(second.post, otherId), other);
          await app.expectExcluded(saved.post, joiner);
          await app.expectExcluded(second.post, joiner);
        }
        _success(await app.confirm(saved), 'phantomForwardConfirm', true);
        await db.expectDelivered(saved.post, merge);
        expect(await app.offers(saved.post, saved.id), isEmpty);
      },
    );

    test(
      'a valid merge id from another contact cannot authorize confirmation',
      () async {
        final saved = await offer();
        final unrelated = await app.link(
          await db.createContact(),
          recipient: peer,
        );
        expect(unrelated, isNot(saved.merge));
        _refused(
          await app.confirm((post: saved.post, id: saved.id, merge: unrelated)),
          code: '1002',
        );
        await app.expectUndelivered(saved.post);
        await app.expectExcluded(saved.post, peer);
      },
    );

    test(
      'a pending row naming an account other than the current linked account cannot deliver',
      () async {
        final saved = await offer();
        await db.connect(peer);
        await db.writer.executeWithOwnerScopes(
          [author],
          Sql.named('''
UPDATE public.phantom_pending_forward SET recipient_id = @peer WHERE id = @id
'''),
          parameters: {'peer': peer, 'id': saved.id},
        );
        _refused(await app.confirm(saved));
        await app.expectUndelivered(saved.post);
        await app.expectExcluded(saved.post, peer);
      },
    );

    for (final (blocker, blocked, direction) in [
      (author, joiner, 'the author blocked the linked account'),
      (joiner, author, 'the linked account blocked the author'),
    ]) {
      test('confirmation delivers nothing after $direction', () async {
        final saved = await offer();
        await db.sql(
          '''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES (@blocker, @blocked, @blocker)
''',
          {'blocker': blocker, 'blocked': blocked},
        );
        _refused(await app.confirm(saved));
        await app.expectUndelivered(saved.post);
      });
    }

    for (final reason in PostUnavailable.values) {
      test(
        'confirmation delivers nothing after a Post is ${reason.name}',
        () async {
          final saved = await offer();
          await db.makeUnavailable(saved.post, reason);
          final error = _refused(await app.confirm(saved));
          final unavailable = (const PostNotOpenException()).code.codeNumber
              .toString();
          expect(error, anyOf(unavailable, '1002'));
          if (error == '1002') {
            expect(
              await db.pending(saved.post),
              containsPair('state', 'lapsed'),
            );
          }
          await app.expectUndelivered(saved.post);
        },
      );
    }

    test(
      'a non-author cannot deliver a saved Post even with a valid inbound edge',
      () async {
        final contact = await db.createContact();
        final merge = await app.link(contact);
        final post = (await db.publishPost(peer)).post;
        await db.connect(peer);
        await db.direct(post, author, sender: peer);
        final inbound = (await db.edges(post, author)).single;
        final id = generateId('PF');
        await db.writer.executeWithOwnerScopes(
          [author],
          Sql.named('''
INSERT INTO public.phantom_pending_forward
  (id, phantom_id, sender_id, beacon_id, parent_forward_edge_id, note, state, merge_id, recipient_id)
VALUES (@id, @contact, @sender, @post, @parent, @note, 'offered', @merge, @joiner)
'''),
          parameters: {
            'id': id,
            'contact': contact,
            'sender': author,
            'post': post,
            'parent': inbound['id'],
            'note': postNote,
            'merge': merge,
            'joiner': joiner,
          },
        );
        _refused(await app.confirm((post: post, id: id, merge: merge)));
        await app.expectUndelivered(post);
        expect(await db.edges(post, author), [inbound]);
      },
    );

    for (final keepDelivered in [false, true]) {
      test(
        keepDelivered
            ? 'a delivered Post and its receipt survive unmerge, a sweep, and relink'
            : 'unmerge hides an unresolved offer and only a new merge can deliver it',
        () async {
          final second = await db.publish();
          final first = keepDelivered
              ? await db.publish(contact: second.contact)
              : null;
          final merge = await app.link(second.contact);
          final open = (
            post: second.post,
            id: await app.pendingId(second.post),
            merge: merge,
          );
          expect(await app.offers(open.post, open.id), hasLength(1));
          final sent = first == null
              ? null
              : (
                  post: first.post,
                  id: await app.pendingId(first.post),
                  merge: merge,
                );
          final Map<String, Object>? delivered;
          if (sent == null) {
            delivered = null;
          } else {
            _success(await app.confirm(sent), 'phantomForwardConfirm', true);
            await db.expectDelivered(sent.post, merge);
            delivered = await db.snapshot(sent.post, joiner);
          }

          Future<void> expectNoReplay() async {
            if (sent == null) return;
            expect(await db.snapshot(sent.post, joiner), delivered);
            expect(await app.offers(sent.post, sent.id), isEmpty);
            await app.expectExcluded(sent.post, peer);
          }

          await app.unmerge(second.contact, merge);
          expect(
            await db.pending(open.post),
            fields({
              'id': open.id,
              'state': 'pending',
              'merge_id': null,
              'recipient_id': null,
              'forward_edge_id': null,
            }),
          );
          expect(await app.offers(open.post, open.id), isEmpty);
          await expectNoReplay();
          _refused(await app.confirm(open), code: '1002');
          await app.expectExcluded(open.post, joiner);
          final restored = await db.pending(open.post);
          await db.sweep();
          expect(await db.pending(open.post), restored);
          expect(await app.offers(open.post, open.id), isEmpty);
          await app.expectExcluded(open.post, joiner);
          await expectNoReplay();

          final renewed = await app.link(second.contact, recipient: peer);
          expect(renewed, isNot(merge));
          expect(
            await db.pending(open.post),
            allOf(containsPair('id', open.id), _offered(renewed, peer)),
          );
          final newCards = await app.offers(open.post, open.id);
          expect(newCards, [
            fields({
              'targetEntityId': open.id,
              'beaconId': open.post,
              'beaconKind': 1,
            }),
          ]);
          expect(
            _payload(newCards.single),
            fields({'mergeId': renewed, 'recipientId': peer}),
          );
          await expectNoReplay();
          _refused(await app.confirm(open), code: '1002');
          await app.expectExcluded(open.post, joiner);
          await app.expectExcluded(open.post, peer);
          expect(await db.pending(open.post), _offered(renewed, peer));
          expect(await app.offers(open.post, open.id), newCards);
          _success(
            await app.confirm((post: open.post, id: open.id, merge: renewed)),
            'phantomForwardConfirm',
            true,
          );
          await db.expectDelivered(open.post, renewed, recipient: peer);
          await app.expectExcluded(open.post, joiner);
          await expectNoReplay();
        },
      );
    }

    for (final actOnPost in [false, true]) {
      for (final dismiss in [false, true]) {
        final kind = actOnPost ? 'Post' : 'Request';
        test(
          '${dismiss ? 'dismissing' : 'confirming'} a $kind offer leaves the other publication untouched',
          () async {
            final saved = await db.publish();
            final request = await db.queueRequest(saved);
            final merge = await app.link(saved.contact);
            final postId = await app.pendingId(saved.post);
            final requestId = await app.pendingId(request);
            expect(postId, isNot(requestId));
            final postOffer = (await app.offers(saved.post, postId)).single;
            final requestOffer = (await app.offers(request, requestId)).single;
            expect(
              postOffer,
              fields({
                'beaconId': saved.post,
                'beaconKind': 1,
                'targetEntityId': postId,
              }),
            );
            expect(
              requestOffer,
              fields({
                'beaconId': request,
                'beaconKind': 0,
                'targetEntityId': requestId,
              }),
            );
            for (final item in [postOffer, requestOffer]) {
              expect(
                _payload(item),
                fields({'mergeId': merge, 'recipientId': joiner}),
              );
            }
            expect(
              (await app.activity())
                  .where((item) => _payload(item)['mergeId'] == merge)
                  .map((item) => item['targetEntityId']),
              unorderedEquals([requestId, postId]),
            );
            final postCopy = await app.render(postOffer, 'en');
            final beforeCopy = (await app.render(requestOffer, 'en')).sentence;
            expect(beforeCopy, 'Forward «Help with the garden» to Anna now?');
            final chosen = (
              post: actOnPost ? saved.post : request,
              id: actOnPost ? postId : requestId,
              merge: merge,
            );
            final untouched = actOnPost ? request : saved.post;
            final untouchedCard = actOnPost ? requestOffer : postOffer;
            final original = await db.snapshot(untouched, joiner);
            if (dismiss) {
              _success(await app.cancel(chosen), 'phantomForwardCancel', true);
              expect(await db.pending(chosen.post), _offered(merge, joiner));
              await app.expectExcluded(chosen.post, joiner);
            } else {
              _success(
                await app.confirm(chosen),
                'phantomForwardConfirm',
                true,
              );
              expect(
                await db.pending(chosen.post),
                containsPair('state', 'delivered'),
              );
            }
            expect(await app.offers(chosen.post, chosen.id), isEmpty);
            expect(await db.snapshot(untouched, joiner), original);
            expect(
              await app.offers(
                untouched,
                untouchedCard['targetEntityId']! as String,
              ),
              [untouchedCard],
            );
            expectPostCopy(postCopy, 'en');
          },
        );
      }
    }
  },
);

typedef _Offer = ({String post, String id, String merge});

Matcher _offered(String merge, String recipient) => fields({
  'state': 'offered',
  'merge_id': merge,
  'recipient_id': recipient,
  'forward_edge_id': null,
});

DeliveryRow _payload(DeliveryRow item) {
  final json = item['presentationPayloadJson'];
  return json is String ? jsonDecode(json) as DeliveryRow : const {};
}

void _success(DeliveryRow reply, String field, Object result) {
  expect(reply['errors'], isNull, reason: jsonEncode(reply));
  expect(reply['data'], {field: result});
}

String _refused(DeliveryRow reply, {String? code}) {
  expect(reply['data'], isNull, reason: jsonEncode(reply));
  expect(reply['errors'], hasLength(1), reason: jsonEncode(reply));
  final error = (reply['errors']! as List<Object?>).single! as DeliveryRow;
  final actual = (error['extensions'] as DeliveryRow?)?['code'];
  expect(
    actual,
    code ??
        allOf(
          matches(RegExp(r'^\d{4}$')),
          isNot(isIn(['1000', '1100', '1200', '1300', '1400'])),
        ),
    reason: jsonEncode(reply),
  );
  return actual! as String;
}

void expectPostCopy(NotificationCopy copy, String locale) {
  final term = locale == 'ru'
      ? r'(?<![\p{L}\p{N}_])пост(?:а|у|ом|е|ы|ов|ам|ами|ах)?(?![\p{L}\p{N}_])'
      : r'\bposts?\b';
  final post = RegExp(term, caseSensitive: false, unicode: true);
  for (final text in [copy.headline, copy.sentence]) {
    expect(
      text,
      allOf(
        matches(post),
        isNot(
          matches(
            RegExp('request|запрос|phantom|фантом', caseSensitive: false),
          ),
        ),
      ),
      reason: 'Activity copy in $locale',
    );
  }
  expect(
    copy.sentence,
    contains(_name),
    reason: 'Linked recipient in $locale',
  );
}

final class _App {
  const _App(this.db, this.handler);

  final PostDeliveryFixture db;
  final Handler handler;

  Future<DeliveryRow> gql(
    String document, {
    String actor = author,
    DeliveryRow variables = const {},
  }) async {
    final token = getIt<AuthCase>().issueAccessToken(actor).rawToken;
    final response = await handler(
      Request(
        'POST',
        Uri.parse('http://127.0.0.1:2080/api/v2/graphql'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer $token',
        },
        body: jsonEncode({'query': document, 'variables': variables}),
      ),
    );
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: body);
    return jsonDecode(body) as DeliveryRow;
  }

  Future<String> link(String contact, {String recipient = joiner}) async {
    await db.connect(recipient);
    _success(
      await gql(
        'mutation { phantomLink(phantomId: "$contact", userId: "$recipient") }',
      ),
      'phantomLink',
      true,
    );
    await confirmPendingLink(
      (document, variables) =>
          gql(document, variables: variables, actor: recipient),
    );
    final result = await db.sql(
      'SELECT current_merge_id FROM public.phantom WHERE id = @id',
      {'id': contact},
    );
    return result.single.single! as String;
  }

  Future<void> unmerge(String contact, String merge) async => _success(
    await gql(
      'mutation { phantomUnmerge(phantomId: "$contact", mergeId: "$merge") }',
    ),
    'phantomUnmerge',
    true,
  );

  Future<String> pendingId(String beacon) async =>
      (await db.pending(beacon))['id']! as String;

  Future<DeliveryRow> confirm(_Offer offer, {String actor = author}) => gql(
    'mutation { phantomForwardConfirm(id: "${offer.id}", mergeId: "${offer.merge}") }',
    actor: actor,
  );

  Future<DeliveryRow> cancel(_Offer offer, {String actor = author}) => gql(
    'mutation { phantomForwardCancel(id: "${offer.id}", mergeId: "${offer.merge}") }',
    actor: actor,
  );

  Future<DeliveryRow> forward(
    _Offer offer, {
    required String post,
    required String recipient,
  }) => gql('''
mutation {
  beaconForward(id: "$post", recipientIds: ["$recipient"],
    offeredForwardId: "${offer.id}", offeredForwardMergeId: "${offer.merge}") {
    deliveredRecipientIds
  }
}
''');

  Future<List<DeliveryRow>> offers(
    String beacon,
    String id, {
    String actor = author,
  }) async => (await activity(actor: actor)).where((item) {
    if (item['targetEntityId'] == id) return true;
    // Count a duplicate offer for the publication even with a bad target id.
    return item['beaconId'] == beacon && _payload(item).containsKey('mergeId');
  }).toList();

  Future<List<DeliveryRow>> activity({String actor = author}) async {
    final reply = await gql('''
{
  attentionFeed(view: "all", surface: "activity") {
    page { items {
      id targetEntityId beaconId beaconKind postRootExcerpt presentationPayloadJson
    } }
  }
}
''', actor: actor);
    expect(reply['errors'], isNull, reason: jsonEncode(reply));
    final feed =
        (reply['data']! as DeliveryRow)['attentionFeed']! as DeliveryRow;
    final page = feed['page']! as DeliveryRow;
    return (page['items']! as List<Object?>).cast<DeliveryRow>();
  }

  Future<NotificationCopy> render(DeliveryRow card, String locale) async {
    final receipt = (await db.rows(
      '''
SELECT kind, presentation_key, presentation_payload, actor_user_id
FROM public.notification_outbox WHERE id = @id AND account_id = @author
''',
      {'id': card['id'], 'author': author},
    )).single;
    final identity = (await getIt<NotificationIdentityPort>().resolve(author, [
      IdentityRequest(
        beaconId: card['beaconId']! as String,
        actorId: receipt['actor_user_id'] as String?,
      ),
    ])).single;
    return const NotificationCopyRenderer().render(
      presentationKey: receipt['presentation_key']! as String,
      kind: NotificationKind.values.byName(receipt['kind']! as String),
      facts: (receipt['presentation_payload']! as Map).cast<String, Object?>(),
      identity: identity,
      locale: locale,
      tzOffsetMinutes: 0,
      now: DateTime.timestamp(),
    );
  }

  Future<void> expectUndelivered(String post) async {
    expect(
      await db.pending(post),
      allOf(
        containsPair('state', isIn(['offered', 'lapsed'])),
        containsPair('forward_edge_id', null),
      ),
    );
    await expectExcluded(post, joiner);
  }

  Future<void> expectExcluded(String beacon, String recipient) async {
    expect(await db.edges(beacon, recipient), isEmpty);
    expect(await db.participants(beacon, recipient), isEmpty);
    expect(await db.canRead(beacon, recipient), isFalse);
    expect(await db.receipts(beacon, recipient), isEmpty);
  }
}
