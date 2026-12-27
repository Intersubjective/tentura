@Tags(['pg'])
@Timeout(Duration(minutes: 3))
library;

import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/quiet_delivery_probe.dart';
import '../../support/quiet_forwards_harness.dart';
import '../../support/quiet_forwards_probe.dart';
import '../../support/quiet_placement_probe.dart';

const _kinds = {'Request': kindRequest, 'Post': kindPost};

/// What makes a forward count for Quiet at all: it is an ordinary forward by
/// somebody the viewer has not blocked, of an item they may read and have not
/// answered, muted or outlived. Invitations, blocks and answers are made
/// through the production GraphQL endpoint.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_QUIET_PLACEMENT_GUARDS_TEST_DB',
    defaultNamePrefix: 'tentura_test_quiet_guard',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late QuietForwardsHarness app;
  late QuietPlacement placement;
  late QuietDeliveries forwards;

  setUpAll(() async {
    app = await QuietForwardsHarness.start(target);
    placement = QuietPlacement(app);
    forwards = placement.forwards;
  });
  setUp(() => app.reset());
  tearDownAll(() => app.stop());

  Forwarded named(String beacon, [int kind = kindRequest]) =>
      (beacon: beacon, edge: '', kind: kind);

  /// Forwards [item] by each of [quietly], whom the viewer keeps quiet, and
  /// by each of [usually].
  Future<void> deliver(
    String item, {
    List<String> quietly = const [quietSender],
    List<String> usually = const [],
  }) async {
    for (final sender in quietly) {
      await placement.keepQuiet(sender);
      expect((await forwards.deliver(item, sender: sender)).quiet, isTrue);
    }
    for (final sender in usually) {
      expect((await forwards.deliver(item, sender: sender)).quiet, isFalse);
    }
  }

  Future<void> block(String person, {required String as}) async {
    final answer = await app.app.data(
      as,
      r'mutation($id: String!) { userBlock(objectId: $id) }',
      {'id': person},
    );
    expect(answer['userBlock'], isTrue);
  }

  group('An invitation by the author', () {
    /// A Request [quietSender] may forward and its author may invite to.
    Future<Forwarded> invitable({bool reused = false}) async {
      final item = await app.invitable(forwarded: false);
      await app.forward(
        beacon: item.beacon,
        sender: quietAuthor,
        viewer: quietSender,
      );
      if (reused) await forwards.deliver(item.beacon, sender: quietAuthor);
      return item;
    }

    Future<Object?> inviteOnCard(String beacon) async =>
        (await placement.activity()).pin(beacon)?['inviteId'];

    test('to a Request in Quiet shows it as the invitation card while it '
        'waits, and in Quiet again once it is withdrawn', () async {
      final item = await invitable();
      await deliver(item.beacon);
      await placement.expectQuiet(item.beacon);

      final invite = await app.invite(item);

      await placement.expectNormal(item.beacon, kind: kindRequest);
      expect(await inviteOnCard(item.beacon), invite);

      await app.answerInvite('Withdraw', invite);
      await placement.expectQuiet(item.beacon);
    });

    test('by an author the viewer keeps quiet is no quiet forward: the card '
        'is normal and nothing of it is ever in Quiet', () async {
      final item = await invitable();
      await placement.keepQuiet(quietAuthor);

      final invite = await app.invite(item);

      await placement.expectNormal(item.beacon, kind: kindRequest);
      expect(await inviteOnCard(item.beacon), invite);

      await app.answerInvite('Withdraw', invite);
      await placement.expectNotQuiet(item.beacon);
    });

    for (final quietAuthorToo in [true, false]) {
      test('on their own earlier '
          '${quietAuthorToo ? 'quiet' : 'usual'} forward turns that forward '
          "into the invitation: afterwards only the other person's quiet "
          'forward counts', () async {
        if (quietAuthorToo) await placement.keepQuiet(quietAuthor);
        final item = await invitable(reused: true);
        await deliver(item.beacon);
        if (quietAuthorToo) {
          await placement.expectQuiet(
            item.beacon,
            from: [quietSender, quietAuthor],
          );
        } else {
          await placement.expectNormal(item.beacon, kind: kindRequest);
        }

        final invite = await app.invite(item);
        await placement.expectNormal(item.beacon, kind: kindRequest);
        expect(await inviteOnCard(item.beacon), invite);

        await app.answerInvite('Withdraw', invite);
        await placement.expectQuiet(item.beacon);
      });
    }

    test('that the viewer declines leaves the Request answered, not in '
        'Quiet', () async {
      final item = await invitable();
      await deliver(item.beacon);

      await app.answerInvite('Decline', await app.invite(item));

      await placement.expectGone(item.beacon, normally: ['notInterested']);
    });
  });

  for (final MapEntry(key: name, value: kind) in _kinds.entries) {
    group('A $name in Quiet', () {
      test('from two people is from the other one alone when the viewer blocks '
          'one of them', () async {
        final item = await forwards.item(kind: kind);
        await deliver(item, quietly: [quietSender, quietSecondSender]);
        await placement.expectQuiet(
          item,
          from: [quietSender, quietSecondSender],
        );

        await block(quietSecondSender, as: quietViewer);

        await placement.expectQuiet(item, kind: kind);
        expect(await forwards.inbox(item), (0, false));
      });

      test('is where a normal one goes when the viewer blocks everybody who '
          'forwarded it as usual', () async {
        final item = await forwards.item(kind: kind);
        await deliver(item, usually: [quietSecondSender]);
        await placement.expectNormal(item, kind: kind);

        await block(quietSecondSender, as: quietViewer);

        await placement.expectQuiet(item, kind: kind);
        expect(await forwards.inbox(item), (0, false));
        expect((await placement.activity()).dot, isFalse);
      });
    });
  }

  group('Out of Quiet and out of its total goes', () {
    final guards =
        <String, (int kind, Future<void> Function(String item), Object? left)>{
          'a Request the viewer offers to help with': (
            kindRequest,
            (item) => app.offerHelp(named(item)),
            ['helping'],
          ),
          'a Request the viewer watches': (
            kindRequest,
            // The app writes this through Hasura.
            (item) => app.db.execute(
              'UPDATE public.inbox_item SET status = 1 '
              "WHERE user_id = '$quietViewer' AND beacon_id = '$item'",
            ),
            ['watching'],
          ),
          "a Request the viewer can't help with": (
            kindRequest,
            (item) => app.cantHelp(named(item)),
            ['notInterested'],
          ),
          'a Request closed before the viewer answered': (
            kindRequest,
            (item) => app.app.data(
              quietAuthor,
              r'mutation($b: String!) { beaconClose(beaconId: $b) }',
              {'b': item},
            ),
            contains('closedBeforeResponse'),
          ),
          'a Request the viewer may no longer read': (
            kindRequest,
            (_) => block(quietViewer, as: quietAuthor),
            // What an unreadable item leaves in normal Activity is not Quiet's.
            null,
          ),
          'a Post the viewer may no longer read': (
            kindPost,
            (_) => block(quietViewer, as: quietAuthor),
            null,
          ),
          'a Post whose time is over': (
            kindPost,
            (item) => app.db.execute(
              'UPDATE public.beacon '
              "SET expires_at = now() - interval '1 minute' "
              "WHERE id = '$item'",
            ),
            isEmpty,
          ),
          'a Post the viewer mutes': (
            kindPost,
            (item) => app.app.data(
              quietViewer,
              r'mutation($b: String!) { beaconMuteSet(beaconId: $b) }',
              {'b': item},
            ),
            isEmpty,
          ),
        };
    for (final MapEntry(key: name, value: (kind, act, left))
        in guards.entries) {
      test(name, () async {
        final item = await forwards.item(kind: kind);
        // By somebody else, so that losing access to one keeps the other.
        final other = await forwards.item(kind: kind, author: quietHelper);
        await deliver(item);
        await deliver(other);
        expect((await placement.page()).total, 2);
        await placement.expectQuiet(item, kind: kind);

        await act(item);

        final page = await placement.page();
        expect(page.beacons, [other]);
        expect(page.total, 1);
        if (left != null) {
          expect(await placement.normalRows(item), left);
        } else {
          final readable = await app.db.execute(
            "SELECT public.beacon_can_read_content('$item', '$quietViewer')",
          );
          expect(readable.single.single, isFalse, reason: 'access is lost');
        }
      });
    }

    test('a Post only for as long as it is muted', () async {
      final item = await forwards.item(kind: kindPost);
      await deliver(item);
      for (final (operation, quiet) in [
        ('beaconMuteSet', false),
        ('beaconMuteClear', true),
      ]) {
        await app.app.data(
          quietViewer,
          'mutation(\$b: String!) { $operation(beaconId: \$b) }',
          {'b': item},
        );
        final page = await placement.page();
        expect(page.beacons, quiet ? [item] : isEmpty, reason: operation);
        expect(page.total, quiet ? 1 : 0, reason: operation);
      }
    });
  });
}
