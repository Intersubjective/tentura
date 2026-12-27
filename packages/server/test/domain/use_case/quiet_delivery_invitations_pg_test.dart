@Tags(['pg'])
@Timeout(Duration(minutes: 3))
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/port/notification_outbox_repository_port.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/link_proposal_confirm.dart';
import '../../support/quiet_delivery_probe.dart';
import '../../support/quiet_forwards_harness.dart';
import '../../support/quiet_forwards_probe.dart';

const _kinds = {'Request': kindRequest, 'Post': kindPost};

/// An author's invitation is no forward: it arrives as usual from a quieted
/// author too, on an edge of its own or on an earlier forward. A Request or
/// Post that arrives through a link or a saved forward is a forward like any
/// other. Everything goes through the production GraphQL endpoint.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_QUIET_DELIVERY_INVITATIONS_TEST_DB',
    defaultNamePrefix: 'tentura_test_quiet_inv',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late QuietForwardsHarness app;
  late QuietDeliveries forwards;

  setUpAll(() async {
    app = await QuietForwardsHarness.start(target);
    forwards = QuietDeliveries(app);
  });
  setUp(() => app.reset());
  tearDownAll(() => app.stop());

  /// The Request the author invited the viewer to with `beaconAuthorInvite`.
  Future<String> invitedDirectly({required bool warm}) async {
    final item = await app.invitable(warm: warm, forwarded: false);
    await app.invite(item);
    return item.beacon;
  }

  /// The same with `beaconBudFromPost`, which makes the Request and invites.
  Future<String> invitedFromPost({required bool warm}) async {
    final post = await app.forward(kind: kindPost, sender: quietDecoySender);
    if (warm) await app.writeInPost(post);
    final answer =
        (await app.app.data(
              quietAuthor,
              r'''
mutation($post: String!, $command: String!, $who: [PostBudInviteeInput!]) {
  beaconBudFromPost(postId: $post, clientCommandId: $command,
    title: "Bring chairs", description: "Two of them", context: "",
    invitees: $who) { childBeaconId invitees { userId outcome } } }
''',
              {
                'post': post.beacon,
                'command': 'bud-${post.beacon}',
                'who': [
                  {'userId': quietViewer},
                ],
              },
            ))['beaconBudFromPost']
            as Map;
    expect(answer['invitees'], [
      {'userId': quietViewer, 'outcome': 'invited'},
    ]);
    return answer['childBeaconId']! as String;
  }

  /// Status and warmth of the invitations to [beacon].
  Future<List<(int, bool)>> invitations(String beacon) async => [
    for (final row in await app.db.execute(
      'SELECT status::int, warm FROM public.beacon_author_invite '
      "WHERE beacon_id = '$beacon' AND invitee_id = '$quietViewer'",
    ))
      (row[0]! as int, row[1]! as bool),
  ];

  /// The invitation to [beacon] has one receipt that may be pushed and
  /// emailed, and one waiting job.
  Future<void> expectInvitationDelivered(
    String beacon, {
    String? reason,
  }) async {
    final receipt = (await forwards.receipts(
      quietViewer,
      beacon: beacon,
    )).singleWhere((r) => r.event == 'authorInviteReceived');
    expect(receipt.actor, quietAuthor, reason: reason);
    expect(receipt.channelEligible, isTrue, reason: reason);
    expect(
      (await forwards.jobs(
        quietViewer,
      )).where((job) => job.receiptId == receipt.id).map((job) => job.status),
      ['pending'],
      reason: reason,
    );
  }

  for (final MapEntry(key: path, value: invited)
      in <String, Future<String> Function({required bool warm})>{
        'to an existing Request': invitedDirectly,
        'with a Request made from a Post': invitedFromPost,
      }.entries) {
    for (final warm in [true, false]) {
      test('a ${warm ? 'warm' : 'cold'} candidate invited $path gets the '
          'invitation as usual from a quieted author too', () async {
        for (final quiet in [false, true]) {
          final reason = quiet ? 'quieted' : 'not quieted';
          await app.reset();
          if (quiet) await forwards.quietManually(quietAuthor);

          final beacon = await invited(warm: warm);

          final edge = await forwards.edge(beacon, sender: quietAuthor);
          expect(edge.quiet, isFalse, reason: reason);
          expect(edge.invitation, isTrue, reason: reason);
          expect(await invitations(beacon), [(0, warm)], reason: reason);
          expect(
            await forwards.receipts(quietViewer, beacon: beacon),
            hasLength(1),
            reason: reason,
          );
          await expectInvitationDelivered(beacon, reason: reason);
        }
        // While what the same author forwards is quiet.
        expect(await forwards.quietForNew(sender: quietAuthor), isTrue);
      });
    }
  }

  /// The author forwards a Request to the viewer, quietly or not, is quiet
  /// from then on and invites them to it.
  Future<({String beacon, DeliveredEdge edge, String invite})> invitedAgain({
    required bool warm,
    required bool quietly,
  }) async {
    final item = await app.invitable(warm: warm, forwarded: false);
    if (quietly) await forwards.quietManually(quietAuthor);
    final edge = await forwards.deliver(item.beacon, sender: quietAuthor);
    await forwards.expectDelivery(
      item.beacon,
      sender: quietAuthor,
      quiet: quietly,
    );
    if (!quietly) await forwards.quietManually(quietAuthor);
    final invite = await app.invite(item);
    return (beacon: item.beacon, edge: edge, invite: invite);
  }

  for (final warm in [true, false]) {
    for (final quietly in [true, false]) {
      test('inviting a ${warm ? 'warm' : 'cold'} candidate over a forward '
          'delivered ${quietly ? 'quietly' : 'as usual'} leaves that delivery '
          'as it was and tells them of the invitation', () async {
        final (:beacon, :edge, invite: _) = await invitedAgain(
          warm: warm,
          quietly: quietly,
        );

        final edges = await app.db.execute(
          'SELECT id FROM public.beacon_forward_edge '
          "WHERE beacon_id = '$beacon' AND recipient_id = '$quietViewer'",
        );
        expect(edges.map((row) => row.single), [edge.id]);
        expect(await forwards.stamp(edge.id), quietly);
        expect(await invitations(beacon), [(0, warm)]);
        await expectInvitationDelivered(beacon);

        final forward = await forwards.forwardReceipt(
          beacon,
          actor: quietAuthor,
        );
        final jobs = await forwards.jobs(quietViewer);
        expect(jobs, hasLength(quietly ? 1 : 2));
        expect(
          jobs.any((job) => job.receiptId == forward.id),
          !quietly,
          reason: 'the forward is told of only if it was a usual one',
        );
        expect(
          [
            for (final receipt
                in await getIt<NotificationOutboxRepositoryPort>()
                    .pendingForAccount(quietViewer))
              receipt.presentationKey,
          ],
          unorderedEquals([
            'author_invite_received',
            if (!quietly) 'relay_received',
          ]),
          reason: 'what is still to be emailed',
        );
        expect(await forwards.quietForNew(sender: quietAuthor), isTrue);
      });
    }

    for (final action in ['Accept', 'Decline', 'Withdraw']) {
      test('$action of a ${warm ? 'warm' : 'cold'} candidate’s invitation '
          'over a quiet forward ends as over a usual one', () async {
        Future<List<Object?>> ended({required bool quietly}) async {
          await app.reset();
          final (:beacon, :edge, :invite) = await invitedAgain(
            warm: warm,
            quietly: quietly,
          );
          await app.answerInvite(action, invite);
          expect(await forwards.stamp(edge.id), quietly);
          return [
            await invitations(beacon),
            await forwards.inbox(beacon),
            for (final row in await app.db.execute(
              'SELECT cancelled_at IS NOT NULL, contact_outcome '
              "FROM public.beacon_forward_edge WHERE id = '${edge.id}'",
            ))
              '$row',
            for (final row in await app.db.execute(
              'SELECT status FROM public.beacon_help_offer WHERE '
              "beacon_id = '$beacon' AND user_id = '$quietViewer'",
            ))
              'offer $row',
          ];
        }

        final usual = await ended(quietly: false);
        expect(usual.first, isNot([(0, warm)]), reason: 'it was answered');
        expect(await ended(quietly: true), usual);
      });
    }
  }

  /// [sender] sends the viewer a link to a new item, who accepts it.
  Future<String> acceptedLink(int kind) async {
    final item = await forwards.item(kind: kind, holders: [quietSender]);
    final link =
        (await app.app.data(
              quietSender,
              r'''
mutation($b: String) {
  invitationCreate(addresseeName: "Viewer", beaconId: $b) { id } }
''',
              {'b': item},
            ))['invitationCreate']
            as Map;
    final answer = await app.app.data(
      quietViewer,
      r'mutation($id: String!) { invitationAccept(id: $id) }',
      {'id': link['id']},
    );
    expect(answer['invitationAccept'], isTrue);
    return item;
  }

  /// The link to [item] was an ordinary forward with one receipt.
  Future<void> expectForwardedByLink(String item, {required bool quiet}) async {
    expect(
      await forwards.receipts(quietViewer, beacon: item),
      hasLength(1),
      reason: 'a link tells the viewer once',
    );
    await forwards.expectDelivery(item, quiet: quiet);
  }

  for (final MapEntry(key: name, value: kind) in _kinds.entries) {
    group('A $name link accepted by an existing account', () {
      test('delivers as usual until its sender is quieted by hand, and '
          'quietly from then on', () async {
        final usual = await acceptedLink(kind);
        await expectForwardedByLink(usual, quiet: false);

        await forwards.quietManually();
        await expectForwardedByLink(await acceptedLink(kind), quiet: true);
        await expectForwardedByLink(usual, quiet: false);
      });

      for (final MapEntry(key: quietedName, value: quieted) in _kinds.entries) {
        test('delivers ${kind == quieted ? 'quietly' : 'as usual'} when its '
            'sender is quieted for ${quietedName}s', () async {
          await app.playAll([4, 4, 4], kind: quieted);
          await app.quiet.accept(
            quietViewer,
            (await app.state()).offers.single.id,
          );

          await expectForwardedByLink(
            await acceptedLink(kind),
            quiet: kind == quieted,
          );
          expect(await forwards.quietForNew(kind: quieted), isTrue);
        });
      }
    });
  }

  test('a forward saved for somebody without an account is delivered quietly '
      'when that turns out to be a viewer who quieted its sender', () async {
    for (final quiet in [false, true]) {
      await app.reset();
      if (quiet) await forwards.quietManually();
      final item = await forwards.item(holders: [quietSender]);
      final entry =
          (await app.app.data(
                quietSender,
                'mutation { phantomCreate(name: "Desk mover") }',
              ))['phantomCreate']!
              as String;
      await getIt<PhantomCase>().forwardRequest(
        ownerId: quietSender,
        phantomId: entry,
        beaconId: item,
        note: 'Bring the folding table',
      );
      // Only somebody they know may be named as that person.
      await app.db.execute('''
INSERT INTO public.vote_user (subject, object, amount)
VALUES ('$quietSender', '$quietViewer', 1), ('$quietViewer', '$quietSender', 1)
''');
      await app.app.data(
        quietSender,
        r'mutation($e: String!, $u: String!) '
        r'{ phantomLink(phantomId: $e, userId: $u) }',
        {'e': entry, 'u': quietViewer},
      );
      await confirmPendingLink(
        (query, variables) => app.app.post(quietViewer, query, variables),
      );
      final saved = (await app.db.execute(
        'SELECT id, merge_id, state FROM public.phantom_pending_forward '
        "WHERE beacon_id = '$item'",
      )).single;
      expect(saved[2], 'offered');

      final delivered = (await app.app.data(
        quietSender,
        r'mutation($b: String!, $to: [String!], $id: String, $m: String) '
        r'{ beaconForward(id: $b, recipientIds: $to, offeredForwardId: $id, '
        r'offeredForwardMergeId: $m) { deliveredRecipientIds } }',
        {
          'b': item,
          'to': [quietViewer],
          'id': saved[0],
          'm': saved[1],
        },
      ))['beaconForward'];
      expect(delivered, {
        'deliveredRecipientIds': [quietViewer],
      });

      await forwards.expectDelivery(item, quiet: quiet);
    }
  });
}
