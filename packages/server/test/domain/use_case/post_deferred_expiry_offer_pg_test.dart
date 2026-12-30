@Tags(['pg', 'multi-connection'])
@Timeout(Duration(minutes: 2))
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/attention/attention_models.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/attention_query_port.dart';
import 'package:tentura_server/domain/use_case/phantom_forward_delivery_case.dart';

import '../../support/post_forward_delivery_fixture.dart';

Future<void> main() => postDeliveryGroup(
  '$deferredPostAvailability for manual offers',
  'post_deferred_offer',
  (db) {
    Future<bool> confirm(DeliveryRow offer, String mergeId) =>
        getIt<PhantomForwardDeliveryCase>().confirm(
          senderId: author,
          id: offer['id']! as String,
          mergeId: mergeId,
        );

    Future<Iterable<String?>> offersInActivity() async {
      final feed = await getIt<AttentionQueryPort>().attentionFeed(
        accountId: author,
        view: AttentionFeedView.all,
        surface: AttentionSurface.activity,
      );
      return feed.page.items
          .where(
            (item) =>
                item.presentationKey == kRequestForwardOfferedPresentationKey,
          )
          .map((item) => item.targetEntityId);
    }

    for (final cause in PostUnavailable.values) {
      test(
        'linking a contact after their Post is ${cause.name} creates no offer',
        () async {
          final share = await db.publish();
          final request = await db.queueRequest(share);
          await db.makeUnavailable(share.post, cause);
          final merge = await db.linkManually(share);
          final postRow = await db.pending(share.post);
          final requestRow = await db.pending(request);
          expect(requestRow, containsPair('state', 'offered'));
          await db.expectUnavailable(share.post, joiner);

          // The occurrence, not just its visible card, must be absent for the
          // Post. The same link really did generate an offer for the Request.
          final notices = await db.rows(
            '''
SELECT o.id
FROM public.attention_occurrence o
JOIN public.attention_occurrence_recipient r ON r.occurrence_id = o.id
WHERE o.event_type = 'requestForwardOffered' AND r.account_id = @author
''',
            {'author': author},
          );
          expect(notices, hasLength(1));
          expect(await offersInActivity(), [requestRow['id']]);
          await expectLater(
            confirm(postRow, merge),
            throwsA(isA<IdNotFoundException>()),
          );
        },
      );

      test(
        'an existing offer disappears and cannot be confirmed after its Post is ${cause.name}',
        () async {
          final share = await db.publish();
          final request = await db.queueRequest(share);
          final merge = await db.linkManually(share);
          final postOffer = await db.pending(share.post);
          final requestOffer = await db.pending(request);
          for (final row in [postOffer, requestOffer]) {
            expect(row, fields({'state': 'offered', 'merge_id': merge}));
          }
          await db.expectExcluded(share.post, joiner);
          expect(
            await offersInActivity(),
            unorderedEquals([postOffer['id'], requestOffer['id']]),
          );

          await db.makeUnavailable(share.post, cause);
          final beforeConfirm = await offersInActivity();
          for (var attempt = 0; attempt < 2; attempt++) {
            await expectLater(
              confirm(postOffer, merge),
              throwsA(isA<PostNotOpenException>()),
            );
            await db.expectExcluded(share.post, joiner);
          }
          expect(beforeConfirm, [requestOffer['id']]);
          expect(await offersInActivity(), [requestOffer['id']]);
        },
      );
    }
  },
);
