@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../../support/disposable_pg_target.dart';
import '../../../support/forward_contact_probe.dart';
import '../../../support/forward_unanswered_fixture.dart';
import '../../../support/quiet_forwards_harness.dart';
import '../../../support/quiet_forwards_probe.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_FORWARD_UNANSWERED_TEST_DB',
    defaultNamePrefix: 'tentura_test_forward_unanswered',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  group('unanswered Requests per recipient', () {
    late QuietForwardsHarness app;
    setUpAll(() async => app = await QuietForwardsHarness.start(target));
    setUp(() async {
      await app.reset();
      await app.useBondPeersOnly();
      await app.shareRequestWithViewer(quietAuthor);
    });
    tearDownAll(() => app.stop());

    Future<Forwarded> send({int days = 0, int kind = kindRequest}) =>
        app.forward(
          sender: quietAuthor,
          kind: kind,
          at: DateTime.timestamp().subtract(Duration(days: days)),
        );

    Future<void> count(int? expected) =>
        app.expectUnanswered(quietAuthor, expected);

    Future<void> two() async {
      await send();
      await send();
    }

    test('today and the previous six days need no waiting period', () async {
      await send(days: 6);
      await send(days: 1);
      await count(null);
      await send();
      await count(3);
    });

    test('the 28 days start at delivery, not publication', () async {
      await two();
      await send(days: 29);
      await count(null);
      await send(days: 27);
      await count(3);
      final oldRequest = await app.publish();
      await app.db.execute('''
UPDATE public.beacon SET created_at = now() - interval '40 days',
  published_at = now() - interval '40 days' WHERE id = '$oldRequest'
''');
      await app.forward(beacon: oldRequest, sender: quietAuthor);
      await count(4);
    });

    test('an unanswered Post never contributes to the Request count', () async {
      await two();
      await send(kind: kindPost);
      await count(null);
      await send();
      await count(3);
    });

    test('cancelling removes a Request and resending counts it once', () async {
      await send();
      final item = await send();
      await app.cancel(item, as: quietAuthor);
      await app.forward(beacon: item.beacon, sender: quietAuthor);
      await count(null);
      final third = await send();
      await count(3);
      await app.cancel(third, as: quietAuthor);
      await count(null);
      await send();
      await count(3);
    });

    test('only this sender and this recipient form the counted pair', () async {
      await app.shareRequestWithViewer(quietSecondSender);
      for (var i = 0; i < 3; i++) {
        await app.forward(
          beacon: await app.publish(author: quietSecondSender),
          sender: quietSecondSender,
        );
      }
      await app.expectUnanswered(quietSecondSender, 3);
      await count(null);
      for (var i = 0; i < 3; i++) {
        await app.forward(sender: quietAuthor, viewer: quietHelper);
      }
      await count(null);
      await two();
      await count(null);
      await send();
      await count(3);
    });

    test(
      'another recipient answering the same Request is not this person answering',
      () async {
        await two();
        final item = await send();
        final other = await app.forward(
          beacon: item.beacon,
          sender: quietAuthor,
          viewer: quietHelper,
        );
        await app.remove(other, as: quietHelper);
        await count(3);
      },
    );

    for (final (status, name, active) in [
      (0, 'open', true),
      (7, 'needs more help', true),
      (8, 'enough help', true),
      (5, 'review open', false),
      (6, 'closed', false),
      (1, 'cancelled', false),
      (2, 'deleted', false),
    ]) {
      test('$name Requests ${active ? 'count' : 'do not count'}', () async {
        await two();
        final third = await send();
        await app.db.execute(
          'UPDATE public.beacon SET status = $status '
          "WHERE id = '${third.beacon}'",
        );
        await count(active ? 3 : null);
        await send();
        await count(active ? 4 : 3);
      });
    }

    test(
      'an outgoing edge alone does not preserve involvement access',
      () async {
        await two();
        final request = await app.publish(author: quietSender);
        final inbound = await app.forward(beacon: request, viewer: quietAuthor);
        final outgoing = await app.forward(
          beacon: request,
          sender: quietAuthor,
        );
        await count(3);
        await app.db.execute(
          'UPDATE public.beacon_forward_edge SET cancelled_at = now() '
          "WHERE id = '${inbound.edge}'",
        );
        final access = await app.app.data(
          quietAuthor,
          '{ beaconInvolvements(ids: ["$request"]) { beaconId } }',
        );
        expect(access['beaconInvolvements'], isEmpty);
        expect(
          await app.db.execute(
            'SELECT 1 FROM public.beacon_forward_edge '
            "WHERE id = '${outgoing.edge}' AND cancelled_at IS NULL",
          ),
          hasLength(1),
        );
        await count(null);
        await send();
        await count(3);
      },
    );

    for (final declined in [false, true]) {
      test('a ${declined ? 'declined' : 'pending'} author invitation is not '
          'an ordinary unanswered forward', () async {
        await two();
        final invitation = await app.invite(await app.invitable());
        if (declined) await app.answerInvite('Decline', invitation);
        await count(null);
        await send();
        await count(3);
      });
    }

    test('private contact outcomes do not replace visible reactions', () async {
      await two();
      final third = await send(days: 10);
      for (final outcome in [
        outcomeOpenedSilent,
        outcomePassedOver,
        outcomeNoEvidence,
        outcomeIgnored,
        outcomeEngaged,
        outcomeRemoved,
        outcomeCantHelp,
        outcomeNotForMe,
      ]) {
        await seedContactOutcome(app.db, third.edge, outcome);
        expect(await app.outcome(third), outcome);
        await count(3);
      }
    });

    Future<void> coordinate(Forwarded item, String action) async {
      final reason = action == 'acceptHelpOffer'
          ? ''
          : ', reason: "Plans changed"';
      await app.app.data(
        quietAuthor,
        'mutation { $action(id: "${item.beacon}", offerUserId: "$quietViewer"'
        '$reason) { __typename } }',
      );
    }

    // The Hasura inbox status write: Watching (1) or back to Needs me (0).
    Future<void> watch(Forwarded item, {required bool watching}) =>
        app.db.execute(
          'UPDATE public.inbox_item SET status = ${watching ? 1 : 0} '
          "WHERE user_id = '$quietViewer' AND beacon_id = '${item.beacon}'",
        );

    Future<void> onward(Forwarded item, {required bool viaOther}) async {
      if (viaOther) {
        final other = await app.forward(
          beacon: item.beacon,
          sender: quietSender,
        );
        await app.app.data(
          quietViewer,
          'mutation { beaconForward(id: "${item.beacon}", '
          'parentEdgeId: "${other.edge}", recipientIds: ["$quietHelper"]) '
          '{ deliveredRecipientIds } }',
        );
      } else {
        await app.forwardOn(item);
      }
      // Forwarding also puts the sender in Watching. Isolate the onward edge.
      await watch(item, watching: false);
      final result = await app.app.data(
        quietAuthor,
        '{ beaconInvolvement(id: "${item.beacon}") { watchingIds '
        'myForwardedRecipients { recipientId hasOnwardChild } } }',
      );
      final visible = result['beaconInvolvement'] as Map;
      expect(visible['watchingIds'], isNot(contains(quietViewer)));
      final edge = (visible['myForwardedRecipients'] as List).single as Map;
      expect(edge['hasOnwardChild'], !viaOther);
    }

    final reactions = <String, (String, Future<void> Function(Forwarded))>{
      'removed from Activity': (
        'rejectedIds',
        (item) async {
          await app.remove(item);
        },
      ),
      'removed as Not for me': (
        'rejectedIds',
        (item) async {
          await app.notForMe(item);
        },
      ),
      'cannot help': ('rejectedIds', (item) => app.cantHelp(item)),
      'active help offer': ('helpOfferedIds', (item) => app.offerHelp(item)),
      'helper withdrew': (
        'withdrawnIds',
        (item) async {
          await app.offerHelp(item);
          await app.app.data(
            quietViewer,
            'mutation { beaconWithdraw(id: "${item.beacon}", '
            'withdrawReason: "timing") }',
          );
        },
      ),
      'author declined help': (
        'declinedOfferIds',
        (item) async {
          await app.offerHelp(item);
          await coordinate(item, 'declineHelpOffer');
        },
      ),
      'author removed an accepted helper': (
        'withdrawnIds',
        (item) async {
          await app.offerHelp(item);
          await coordinate(item, 'acceptHelpOffer');
          await coordinate(item, 'removeFromRoom');
        },
      ),
      'forwarded onward': (
        'onwardForwarderIds',
        (item) => onward(item, viaOther: false),
      ),
      'forwarded onward from a different sender': (
        'onwardForwarderIds',
        (item) => onward(item, viaOther: true),
      ),
      'Watching': ('watchingIds', (item) => watch(item, watching: true)),
    };

    for (final MapEntry(key: name, value: (field, react))
        in reactions.entries) {
      test('sender-visible reaction stops counting: $name', () async {
        await two();
        final third = await send();
        await count(3);
        await react(third);
        final result = await app.app.data(
          quietAuthor,
          '{ beaconInvolvement(id: "${third.beacon}") { $field } }',
        );
        final visible = result['beaconInvolvement'] as Map;
        expect(visible[field], contains(quietViewer));
        await count(null);
        await send();
        await count(3);
      });
    }
  });
}
