@Tags(['pg'])
@Timeout(Duration(minutes: 3))
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';
import 'package:tentura_server/domain/use_case/quiet_forwards_case.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/quiet_delivery_probe.dart';
import '../../support/quiet_forwards_harness.dart';
import '../../support/quiet_forwards_probe.dart';

const _kinds = {'Request': kindRequest, 'Post': kindPost};

/// A forward from somebody the viewer keeps quiet is stored like any other,
/// but starts no push or email. Which it was is decided once, for one
/// recipient, when the forward is delivered. Everything is sent through the
/// production GraphQL endpoint and read back from a real Postgres.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_QUIET_DELIVERY_TEST_DB',
    defaultNamePrefix: 'tentura_test_quiet_dlv',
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

  /// Three forwards of [kind] the viewer removed: enough to be asked.
  Future<void> miss(int kind) => app.playAll([4, 4, 4], kind: kind);

  Future<void> acceptOffer(int kind) async {
    await miss(kind);
    await app.quiet.accept(quietViewer, (await app.state()).offers.single.id);
  }

  Future<void> automatic(int kind) async {
    await app.quietAutomatically(enabled: true);
    await miss(kind);
  }

  for (final MapEntry(key: name, value: kind) in _kinds.entries) {
    group('A $name', () {
      test('forwarded quietly is one stored receipt and no channel '
          'job', () async {
        final item = await forwards.item(kind: kind);
        await forwards.quietManually();

        await forwards.deliver(item, note: 'Have a look');

        await forwards.expectDelivery(item, quiet: true);
        expect(await forwards.receipts(quietViewer), hasLength(1));
        expect(await forwards.jobs(quietViewer), isEmpty);
        expect(await forwards.inbox(item), (0, false));
      });

      test('forwarded quietly and then as usual by somebody else keeps both '
          'receipts and one job, about the usual one', () async {
        final item = await forwards.item(kind: kind);
        await forwards.quietManually();

        await forwards.deliver(item, note: 'Have a look');
        await forwards.deliver(
          item,
          sender: quietSecondSender,
          note: 'Worth it',
        );

        await forwards.expectDelivery(item, quiet: true);
        await forwards.expectDelivery(
          item,
          sender: quietSecondSender,
          quiet: false,
        );
        expect(await forwards.receipts(quietViewer), hasLength(2));
        final job = (await forwards.jobs(quietViewer)).single;
        expect(job.status, 'pending');
        expect('$job', isNot(contains('Have a look')));
      });

      test('forwarded as usual and then quietly by somebody else keeps the '
          'waiting job exactly as it was', () async {
        final item = await forwards.item(kind: kind);
        await forwards.quietManually();
        await forwards.deliver(
          item,
          sender: quietSecondSender,
          note: 'Worth it',
        );
        final waiting = await forwards.jobs(quietViewer);
        expect(waiting.single.status, 'pending');

        await forwards.deliver(item, note: 'Have a look');

        await forwards.expectDelivery(item, quiet: true);
        await forwards.expectDelivery(
          item,
          sender: quietSecondSender,
          quiet: false,
        );
        expect(await forwards.receipts(quietViewer), hasLength(2));
        expect(
          [for (final job in await forwards.jobs(quietViewer)) job.row],
          [for (final job in waiting) job.row],
        );
      });

      test('forwarded quietly by two people is two receipts and no '
          'job', () async {
        final item = await forwards.item(kind: kind);
        for (final sender in [quietSender, quietSecondSender]) {
          await forwards.quietManually(sender);
          await forwards.deliver(item, sender: sender, note: 'From $sender');
        }

        for (final sender in [quietSender, quietSecondSender]) {
          await forwards.expectDelivery(item, sender: sender, quiet: true);
        }
        expect(await forwards.receipts(quietViewer), hasLength(2));
        expect(await forwards.jobs(quietViewer), isEmpty);
      });

      test('forwarded to several people at once is quiet only for the one who '
          'quieted the sender', () async {
        final item = await forwards.item(kind: kind);
        await forwards.quietManually();

        await forwards.deliver(
          item,
          to: [quietHelper, quietViewer],
          note: 'For both of you',
        );

        for (final (account, quiet) in [
          (quietViewer, true),
          (quietHelper, false),
        ]) {
          await forwards.expectDelivery(item, account: account, quiet: quiet);
          expect(await forwards.receipts(account), hasLength(1));
        }
        expect(await forwards.jobs(quietViewer), isEmpty);
        expect(
          (await forwards.jobs(quietHelper)).single.status,
          'pending',
        );
      });

      test('forwarded quietly again is reported as already forwarded and '
          'stores nothing, shown as usual in between or not', () async {
        final item = await forwards.item(kind: kind);
        await forwards.quietManually();
        final edge = await forwards.deliver(item, note: 'Have a look');
        expect(edge.quiet, isTrue);
        final stored = await forwards.deliveries();

        for (final shownAsUsual in [false, true]) {
          if (shownAsUsual) {
            await app.quiet.showAsUsual(quietViewer, quietSender);
          }
          final answer = await forwards.send(item, note: 'Have a look');
          expect(answer['alreadyForwardedRecipientIds'], [quietViewer]);
          expect(answer['deliveredRecipientIds'], isEmpty);
          expect(
            await forwards.deliveries(),
            stored,
            reason: 'shown as usual: $shownAsUsual',
          );
        }
        expect((await forwards.edge(item)).quiet, isTrue);
      });

      for (final quietStays in [true, false]) {
        test('stays with the viewer when the '
            '${quietStays ? 'usual' : 'quiet'} forward is cancelled and the '
            '${quietStays ? 'quiet' : 'usual'} one remains, and goes with the '
            'last one', () async {
          final item = await forwards.item(kind: kind);
          await forwards.quietManually();
          // Somebody else's copy of the item never keeps the viewer's.
          final quiet = await forwards.deliver(
            item,
            to: [quietViewer, quietHelper],
          );
          final usual = await forwards.deliver(
            item,
            sender: quietSecondSender,
          );
          expect((quiet.quiet, usual.quiet), (true, false));
          final sent = await forwards.sent();
          final (first, firstSender, last, lastSender) = quietStays
              ? (usual, quietSecondSender, quiet, quietSender)
              : (quiet, quietSender, usual, quietSecondSender);

          expect(
            await forwards.cancel(first.id, sender: firstSender),
            isTrue,
          );

          expect(await forwards.inbox(item), (0, false));
          expect(await forwards.edge(item, sender: lastSender), last);
          expect(await forwards.sent(), sent, reason: 'nothing is sent again');

          expect(await forwards.cancel(last.id, sender: lastSender), isTrue);

          expect(await forwards.inbox(item), (3, true));
          expect(await forwards.inbox(item, account: quietHelper), (0, false));
          expect(await forwards.sent(), sent, reason: 'nothing is sent again');
        });
      }
    });
  }

  test('a Request share taken back from its recipient leaves the item while '
      'another forward of it remains', () async {
    final item = await forwards.item();
    await forwards.quietManually();
    expect((await forwards.deliver(item)).quiet, isTrue);
    await forwards.deliver(item, sender: quietSecondSender);
    Future<bool> cancelShareOf(String sender) =>
        getIt<ForwardCase>().cancelRequestShare(
          beaconId: item,
          senderId: sender,
          recipientId: quietViewer,
        );

    expect(await cancelShareOf(quietSecondSender), isTrue);
    expect(await forwards.inbox(item), (0, false));

    expect(await cancelShareOf(quietSender), isTrue);
    expect(await forwards.inbox(item), (3, true));
  });

  test('an invitation by the author is not a forward that keeps a cancelled '
      'one', () async {
    final item = await app.invitable(forwarded: false);
    await app.forward(
      beacon: item.beacon,
      sender: quietAuthor,
      viewer: quietSender,
    );
    await forwards.quietManually();
    final edge = await forwards.deliver(item.beacon);
    expect(edge.quiet, isTrue);
    await app.invite(item);

    expect(await forwards.cancel(edge.id, sender: quietSender), isTrue);

    expect(await forwards.inbox(item.beacon), (3, true));
  });

  test('a forward of another item does not keep a cancelled one', () async {
    final cancelled = await forwards.item();
    final other = await forwards.item();
    await forwards.quietManually();
    final edge = await forwards.deliver(cancelled);
    expect(edge.quiet, isTrue);
    await forwards.deliver(other, sender: quietSecondSender);

    expect(await forwards.cancel(edge.id, sender: quietSender), isTrue);

    expect(await forwards.inbox(cancelled), (3, true));
    expect(await forwards.inbox(other), (0, false));
  });

  group('A new forward is quiet exactly when its sender is quieted for its '
      'kind at that moment:', () {
    final cases =
        <String, (Future<void> Function(), {bool request, bool post})>{
          'quieted by hand': (
            () async => forwards.quietManually(),
            request: true,
            post: true,
          ),
          'an accepted offer about Requests': (
            () => acceptOffer(kindRequest),
            request: true,
            post: false,
          ),
          'an accepted offer about Posts': (
            () => acceptOffer(kindPost),
            request: false,
            post: true,
          ),
          'quieted automatically for Requests': (
            () => automatic(kindRequest),
            request: true,
            post: false,
          ),
          'quieted automatically for Posts': (
            () => automatic(kindPost),
            request: false,
            post: true,
          ),
          'nothing was ever quieted': (
            () async {},
            request: false,
            post: false,
          ),
          'an offer still waiting for an answer': (
            () async {
              await miss(kindRequest);
              await miss(kindPost);
              expect((await app.state()).offers, hasLength(2));
            },
            request: false,
            post: false,
          ),
          'a refused offer': (
            () async {
              await miss(kindRequest);
              await app.quiet.decline(
                quietViewer,
                (await app.state()).offers.single.id,
              );
            },
            request: false,
            post: false,
          ),
          'quieted by hand and taken back': (
            () async => app.quiet.undoManual(
              quietViewer,
              await forwards.quietManually(),
            ),
            request: false,
            post: false,
          ),
          'shown as usual again': (
            () async {
              await acceptOffer(kindRequest);
              await acceptOffer(kindPost);
              await forwards.quietManually();
              await app.quiet.showAsUsual(quietViewer, quietSender);
            },
            request: false,
            post: false,
          ),
          'a quiet whose time is over but which the worker has not ended': (
            () async {
              await acceptOffer(kindRequest);
              await acceptOffer(kindPost);
              expect((await app.state()).quiets, hasLength(2));
              await app.passDays(15);
              expect(
                await app.rows('quiet_forward_timed'),
                hasLength(2),
                reason: 'nobody has ended it yet',
              );
            },
            request: false,
            post: false,
          ),
          'somebody else quieted the sender': (
            () => app.quiet.quietManually(quietHelper, quietSender),
            request: false,
            post: false,
          ),
          'the sender quieted the viewer': (
            () => app.quiet.quietManually(quietSender, quietViewer),
            request: false,
            post: false,
          ),
        };
    for (final MapEntry(key: name, value: (reach, :request, :post))
        in cases.entries) {
      test(name, () async {
        await reach();

        for (final (kind, quiet) in [
          (kindRequest, request),
          (kindPost, post),
        ]) {
          final item = await forwards.item(kind: kind);
          await forwards.deliver(item);
          await forwards.expectDelivery(item, quiet: quiet);
          await forwards.deliver(item, sender: quietSecondSender);
          await forwards.expectDelivery(
            item,
            sender: quietSecondSender,
            quiet: false,
          );
        }

        // Whatever came before, a quiet begun now covers what comes next.
        if (!(await app.state()).quieted.any((q) => q.$3 == 'manual')) {
          await forwards.quietManually();
        }
        for (final kind in _kinds.values) {
          expect(
            await forwards.quietForNew(kind: kind),
            isTrue,
            reason: 'kind $kind, now quieted by hand',
          );
        }
      });
    }
  });

  group('What was delivered stays as it was delivered, and the next forward '
      'follows the new setting, after', () {
    for (final MapEntry(key: name, value: kind) in _kinds.entries) {
      /// Delivers one item, makes [change] and delivers the next one.
      Future<void> around(
        Future<void> Function() change, {
        required bool quietBefore,
      }) async {
        final item = await forwards.item(kind: kind);
        final next = await forwards.item(kind: kind);
        await forwards.deliver(item, note: 'Have a look');
        await forwards.expectDelivery(item, quiet: quietBefore);
        final stored = await forwards.deliveries();

        await change();

        expect(await forwards.deliveries(), stored);
        await forwards.deliver(next);
        await forwards.expectDelivery(next, quiet: !quietBefore);
        await forwards.expectDelivery(item, quiet: quietBefore);
      }

      test('a manual quiet is taken back ($name)', () async {
        final change = await forwards.quietManually();
        await around(
          () => app.quiet.undoManual(quietViewer, change),
          quietBefore: true,
        );
      });

      test('the sender is shown as usual ($name)', () async {
        await acceptOffer(kind);
        await around(
          () => app.quiet.showAsUsual(quietViewer, quietSender),
          quietBefore: true,
        );
      });

      test('a quiet expires ($name)', () async {
        await acceptOffer(kind);
        await around(() async {
          await app.db.execute('''
UPDATE public.quiet_forward_timed
SET started_at = started_at - interval '15 days',
    ends_at = ends_at - interval '15 days'
''');
          await getIt<QuietForwardsCase>().expireDue();
          expect(await app.rows('quiet_forward_timed'), isEmpty);
        }, quietBefore: true);
      });

      test('the sender is quieted ($name)', () async {
        await around(
          () async => forwards.quietManually(),
          quietBefore: false,
        );
      });
    }
  });

  group(
    'Everything else a quieted person does reaches the viewer as before:',
    () {
      /// Everything but forwards the viewer was told: event, actor, whether push
      /// and email were allowed, and the jobs waiting for it.
      Future<List<String>> told() async {
        final jobs = await forwards.jobs(quietViewer);
        return [
          for (final receipt in await forwards.receipts(quietViewer))
            if (receipt.event != 'relayReceived')
              '$receipt, jobs: ${[
                for (final job in jobs)
                  if (job.receiptId == receipt.id) job.status,
              ]}',
        ];
      }

      /// Runs [scene] as usual and again with [sender] quieted, and expects
      /// [event] to be told in the same way both times. [scene] returns the item
      /// [sender] forwarded to the viewer, if it did.
      Future<void> sameWithQuiet(
        Future<String?> Function() scene, {
        required String sender,
        required String event,
      }) async {
        await scene();
        final usual = await told();
        expect(
          usual,
          contains(
            '$event by $sender, channel eligible: true, jobs: [pending]',
          ),
        );

        await app.reset();
        await forwards.quietManually(sender);
        final forwarded = await scene();
        expect(await told(), usual);

        if (forwarded != null) {
          await forwards.expectDelivery(forwarded, sender: sender, quiet: true);
        } else {
          expect(await forwards.quietForNew(sender: sender), isTrue);
        }
      }

      test(
        'a reply in a Post they forwarded',
        () => sameWithQuiet(
          () async {
            final post = await forwards.item(kind: kindPost);
            await forwards.deliver(post);
            final mine =
                ((await app.app.data(
                      quietViewer,
                      r'''
mutation($b: String!) { RoomMessageCreate(beaconId: $b, body: "Hello") { id } }
''',
                      {'b': post},
                    ))['RoomMessageCreate']
                    as Map)['id'];
            await app.app.data(
              quietSender,
              r'''
mutation($b: String!, $m: String) {
  RoomMessageCreate(beaconId: $b, body: "Hi back", replyToMessageId: $m) { id } }
''',
              {'b': post, 'm': mine},
            );
            return post;
          },
          sender: quietSender,
          event: 'roomMessagePosted',
        ),
      );

      test(
        "help offered on the viewer's own Request",
        () => sameWithQuiet(
          () async {
            final request = await forwards.item(author: quietViewer);
            await app.app.data(
              quietSender,
              r'''
mutation($id: String!) { beaconOfferHelp(id: $id, message: "I can") }
''',
              {'id': request},
            );
            return null;
          },
          sender: quietSender,
          event: 'helpOfferSubmitted',
        ),
      );

      for (final forwarded in [false, true]) {
        test('an invitation to their Request'
            '${forwarded ? ' they had forwarded before' : ''}', () async {
          await sameWithQuiet(
            () async {
              final item = await app.invitable(forwarded: false);
              if (forwarded) {
                await forwards.deliver(item.beacon, sender: quietAuthor);
                await forwards.expectDelivery(
                  item.beacon,
                  sender: quietAuthor,
                  quiet: (await app.state()).quiets.isNotEmpty,
                );
              }
              await app.invite(item);
              return null;
            },
            sender: quietAuthor,
            event: 'authorInviteReceived',
          );
        });
      }
    },
  );
}
