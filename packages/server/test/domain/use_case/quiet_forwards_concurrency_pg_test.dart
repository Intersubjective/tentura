@Tags(['pg', 'multi-connection'])
library;

import 'dart:async';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import '../../../../client/test/support/quiet_forwards_contract.dart';
import '../../support/disposable_pg_target.dart';
import '../../support/forward_contact_probe.dart';
import '../../support/quiet_forwards_api.dart';
import '../../support/quiet_forwards_harness.dart';
import '../../support/quiet_forwards_probe.dart';

/// A contact and what follows from it for questions and quiets are stored
/// together or not at all, whichever way the contact changes, and two
/// sessions of one viewer never leave more than one result.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_QUIET_FORWARDS_CONCURRENCY_TEST_DB',
    defaultNamePrefix: 'tentura_test_quiet_conc',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late QuietForwardsHarness app;

  setUpAll(
    () async => app = await QuietForwardsHarness.start(target, connections: 4),
  );
  setUp(() => app.reset());
  tearDownAll(() => app.stop());

  Future<void> removals(int times) async {
    for (var i = 0; i < times; i++) {
      await app.remove(await app.forward());
    }
  }

  group('When the question cannot be updated, the change of the contact is '
      'not stored either:', () {
    // Each route starts one step before it adds or withdraws an offer.
    final routes =
        <
          String,
          Future<({Future<void> Function() act, bool offered})> Function()
        >{
          'a plain dismissal through Hasura': () async {
            await removals(2);
            final item = await app.forward();
            return (
              act: () => dismissPlainly(
                app.db,
                userId: quietViewer,
                beaconId: item.beacon,
              ),
              offered: true,
            );
          },
          'a removal': () async {
            await removals(2);
            final item = await app.forward();
            return (act: () async => app.remove(item), offered: true);
          },
          '«Not for me» after a removal': () async {
            await app.notForMe(await app.forward());
            final id = await app.remove(await app.forward());
            return (act: () => app.upgrade(id), offered: true);
          },
          'Undo of a removal': () async {
            await removals(2);
            final id = await app.remove(await app.forward());
            return (act: () => app.undo(id), offered: false);
          },
          "«Can't help»": () async {
            await removals(3);
            final item = await app.forward();
            return (act: () => app.cantHelp(item), offered: false);
          },
          'offering help': () async {
            await removals(3);
            final item = await app.forward();
            return (act: () => app.offerHelp(item), offered: false);
          },
          'forwarding on': () async {
            await removals(3);
            final item = await app.forward();
            return (act: () => app.forwardOn(item), offered: false);
          },
          'the first message in a Post': () async {
            for (var i = 0; i < 3; i++) {
              await app.remove(await app.forward(kind: kindPost));
            }
            final item = await app.forward(kind: kindPost);
            return (act: () => app.writeInPost(item), offered: false);
          },
          'the sender cancelling a forward that was passed over': () async {
            final passed = await app.play(outcomePassedOver);
            await removals(2);
            return (act: () => app.cancel(passed), offered: false);
          },
          'the deadline sweep': () async {
            await app.playAll([4, 4]);
            final now = DateTime.now();
            await app.overdue(
              outcomeOpenedSilent,
              at: now.subtract(const Duration(hours: 6)),
              deadline: now.subtract(const Duration(hours: 1)),
            );
            return (act: app.sweep, offered: true);
          },
          'an author invitation on the same forward': () async {
            final invited = await app.invitable();
            await app.remove(invited);
            for (var i = 0; i < 2; i++) {
              await app.remove(await app.forward(sender: quietAuthor));
            }
            return (act: () => app.invite(invited), offered: false);
          },
        };
    for (final MapEntry(key: name, value: prepare) in routes.entries) {
      test(name, () async {
        final (:act, :offered) = await prepare();
        expect((await app.state()).offers, hasLength(offered ? 0 : 1));
        Future<List<Object?>> stored() async => [
          for (final table in [
            'beacon_forward_edge',
            'inbox_item',
            'forward_removal',
            'beacon_help_offer',
            'beacon_author_invite',
            'author_invite_edge',
            'beacon_room_message',
            'trust_evidence',
          ])
            await app.rows(table),
          await storedQuietForwards(app.db),
        ];
        final before = await stored();

        await breakQuietForwards(app.db);
        try {
          await act();
          // The sweep only logs a failed chunk; everybody else is told.
        } on Object catch (_) {}
        await repairQuietForwards(app.db);
        expect(await stored(), before);

        await act();
        expect((await app.state()).offers, hasLength(offered ? 1 : 0));
        expect(await stored(), isNot(before));
      });
    }

    test('and a failure after both leaves neither', () async {
      await removals(2);
      final item = await app.forward();
      final before = await storedQuietForwards(app.db);
      await expectLater(
        app.db.runTx((tx) async {
          await dismissPlainly(
            tx,
            userId: quietViewer,
            beaconId: item.beacon,
          );
          expect(await storedQuietForwards(tx), isNot(before));
          throw const FormatException('the caller failed later');
        }),
        throwsFormatException,
      );
      expect(await storedQuietForwards(app.db), before);
      expect(await app.outcome(item), isNull);
    });
  });

  group('Two sessions at once', () {
    // Both calls wait for the first item's or the offer's rows, so that they
    // really overlap; then they are let go together. With [inOrder] each call
    // starts only once the ones before it wait.
    Future<List<Object?>> race(
      List<Future<void> Function()> calls, {
      required Future<void> Function(Session) hold,
      bool inOrder = false,
    }) async {
      final env = target.databaseEnv;
      final gate = await Connection.open(
        env.pgEndpoint,
        settings: env.pgEndpointSettings,
      );
      final results = <Object?>[];
      try {
        await gate.execute('BEGIN');
        await hold(gate);
        final running = <Future<Object?>>[];
        for (final call in calls) {
          running.add(
            call().then<Object?>((_) => null, onError: (Object e) => e),
          );
          if (inOrder) await _waitForLockWaiters(app.db, running.length);
        }
        await _waitForLockWaiters(app.db, calls.length);
        await gate.execute('ROLLBACK');
        results.addAll(
          await Future.wait(running).timeout(const Duration(seconds: 12)),
        );
      } finally {
        await gate.close();
      }
      return results;
    }

    Future<void> holdInbox(Session gate) => gate.execute(
      'SELECT 1 FROM public.inbox_item ORDER BY user_id, beacon_id FOR UPDATE',
    );

    for (final automatic in [false, true]) {
      test('crossing the threshold leave one '
          '${automatic ? 'quiet' : 'offer'}', () async {
        await app.quietAutomatically(enabled: automatic);
        await removals(2);
        final items = [await app.forward(), await app.forward()];

        final results = await race([
          for (final item in items) () async => app.remove(item),
        ], hold: holdInbox);

        expect(results, everyElement(isNull));
        for (final item in items) {
          expect(await app.outcome(item), outcomeRemoved);
        }
        final state = await app.state();
        expect(state.offers, hasLength(automatic ? 0 : 1));
        expect(state.quiets, hasLength(automatic ? 1 : 0));
      });

      test('each with its second «Not for me», on items two people forwarded '
          'in opposite order, finish without deadlock and leave one '
          '${automatic ? 'quiet' : 'offer'} for each', () async {
        await app.quietAutomatically(enabled: automatic);
        Future<Forwarded> both(List<(String, String)> forwards) async {
          final beacon = await app.publish();
          late Forwarded item;
          for (final (edge, sender) in forwards) {
            item = await app.forward(
              beacon: beacon,
              edge: edge,
              sender: sender,
            );
          }
          return item;
        }

        for (var round = 0; round < 5; round++) {
          await app.db.execute('DELETE FROM public.beacon');
          for (final table in await quietForwardTables(app.db)) {
            await app.db.execute('DELETE FROM public."$table"');
          }
          final items = [
            await both([
              ('Fquietrace${round}1', quietSender),
              ('Fquietrace${round}2', quietSecondSender),
            ]),
            await both([
              ('Fquietrace${round}3', quietSecondSender),
              ('Fquietrace${round}4', quietSender),
            ]),
          ];

          final results = await race([
            for (final item in items) () async => app.notForMe(item),
          ], hold: holdInbox);

          expect(results, everyElement(isNull), reason: 'round $round');
          final state = await app.state();
          const each = [
            (quietSender, kindRequest),
            (quietSecondSender, kindRequest),
          ];
          expect(state.offered, automatic ? isEmpty : each);
          expect([
            for (final q in state.quiets) (q.sender, q.kind),
          ], automatic ? each : isEmpty);
        }
      });
    }

    Future<void> holdOffers(Session gate) async {
      for (final table in await quietForwardTables(gate)) {
        await gate.execute('LOCK TABLE public."$table" IN EXCLUSIVE MODE');
      }
    }

    test('accepting and declining one offer leave exactly one of the two '
        'results', () async {
      await removals(3);
      final offer = (await app.state()).offers.single;

      await race([
        () => app.quiet.accept(quietViewer, offer.id),
        () => app.quiet.decline(quietViewer, offer.id),
      ], hold: holdOffers);

      final accepted = await app.state();
      expect(accepted.offers, isEmpty);
      // Refused means never asked again; accepted means quiet now.
      if (accepted.quiets.isEmpty) {
        await app.playAll([1, 4, 4, 4]);
        expect((await app.state()).offers, isEmpty, reason: 'refused');
      } else {
        expect(accepted.quieted, const [
          (quietSender, kindRequest, QuietSpelling.acceptedOffer),
        ]);
        await app.playAll([1, 4, 4, 4]);
        final state = await app.state();
        expect(state.quiets, isEmpty);
        expect(state.offers, hasLength(1), reason: 'not refused');
      }
    });

    test('accepting one offer twice leave one quiet', () async {
      await removals(3);
      final offer = (await app.state()).offers.single;
      await race([
        for (var i = 0; i < 2; i++)
          () => app.quiet.accept(quietViewer, offer.id),
      ], hold: holdOffers);
      final state = await app.state();
      expect(state.offers, isEmpty);
      expect(state.quiets, hasLength(1));
    });

    for (final acceptFirst in [true, false]) {
      test('one accepting an offer, the other switching automatic quiet on '
          '(${acceptFirst ? 'the answer' : 'the switch'} first), both finish '
          'and leave one quiet of 14 days', () async {
        final api = QuietForwardsApi(app.app);
        await removals(3);
        final offer = (await app.state()).offers.single.id;
        // So that the missing operation is reported before the race.
        await api.arguments(QuietWire.accept);
        late QuietAnswer accepted;
        late Map<String, dynamic> switched;
        Future<void> accept() async => accepted = await api.accept(offer);
        Future<void> switchOn() async => switched = await app.app.post(
          quietViewer,
          'mutation { setNoisyWallEnabled(enabled: true) }',
        );

        final results = await race(
          acceptFirst ? [accept, switchOn] : [switchOn, accept],
          hold: holdOffers,
          inOrder: true,
        );

        expect(results, everyElement(isNull));
        expect(accepted.failed, isFalse, reason: '$accepted');
        expect(switched['errors'], isNull, reason: '$switched');
        expect(
          await app.app.data(quietViewer, '{ noisyWallEnabled }'),
          {'noisyWallEnabled': true},
        );
        final state = await app.state();
        expect(state.offers, isEmpty);
        // Whichever came first, the answer tells what became of the offer.
        expect(state.quieted, [
          (
            quietSender,
            kindRequest,
            accepted.applied
                ? QuietSpelling.acceptedOffer
                : QuietSpelling.automatic,
          ),
        ]);
        final quiet = state.quiets.single;
        expect(
          quiet.endsAt!.difference(quiet.startedAt),
          const Duration(days: 14),
        );
      });
    }

    test('answering a Request while another removal crosses the threshold '
        'never leaves an offer older than the answer', () async {
      await removals(2);
      final removed = await app.forward();
      final answered = await app.forward();

      final results = await race([
        () async => app.remove(removed),
        () => app.cantHelp(answered),
      ], hold: holdInbox);

      expect(results, everyElement(isNull));
      expect(await app.outcome(removed), outcomeRemoved);
      expect(await app.outcome(answered), outcomeCantHelp);
      // Whichever came first, at most one miss follows the answer.
      expect((await app.state()).offers, isEmpty);
    });
  });
}

Future<void> _waitForLockWaiters(Session db, int count) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (true) {
    final waiting =
        (await db.execute(
              'SELECT count(*)::int FROM pg_stat_activity '
              'WHERE datname = current_database() '
              "AND wait_event_type = 'Lock'",
            )).single.single!
            as int;
    if (waiting >= count) return;
    if (DateTime.now().isAfter(deadline)) {
      fail('only $waiting of $count sessions reached the held rows');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}
