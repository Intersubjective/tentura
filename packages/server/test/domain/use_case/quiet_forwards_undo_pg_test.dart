@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/forward_contact_probe.dart';
import '../../support/quiet_forwards_harness.dart';
import '../../support/quiet_forwards_probe.dart';

const _watching = 1;

/// Undo of the removal that made somebody's forwards go unnoticed takes back
/// what only that removal caused: the question, or the automatic quiet. What
/// the viewer decided themselves stays, and an Undo that comes too late
/// changes nothing at all.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_QUIET_FORWARDS_UNDO_TEST_DB',
    defaultNamePrefix: 'tentura_test_quiet_undo',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late QuietForwardsHarness app;

  setUpAll(() async => app = await QuietForwardsHarness.start(target));
  setUp(() => app.reset());
  tearDownAll(() => app.stop());

  /// The viewer's inbox row and the item's forwards, as a removal finds them.
  Future<List<Object?>> restorable(Forwarded item) async => [
    for (final sql in [
      '''
SELECT jsonb_build_array(status, private_note, rejection_message,
  tombstone_dismissed_at) FROM public.inbox_item
WHERE user_id = '$quietViewer' AND beacon_id = '${item.beacon}'
''',
      '''
SELECT to_jsonb(e) FROM public.beacon_forward_edge e
WHERE beacon_id = '${item.beacon}' ORDER BY id
''',
    ])
      for (final row in await app.db.execute(sql)) row.single,
  ];

  Future<void> removals(int times, {int kind = kindRequest}) async {
    for (var i = 0; i < times; i++) {
      await app.remove(await app.forward(kind: kind));
    }
  }

  for (final automatic in [false, true]) {
    for (final (name, kind, watched) in [
      ('a Request', kindRequest, false),
      ('a watched Request', kindRequest, true),
      ('a Post', kindPost, false),
    ]) {
      for (final upgraded in [false, true]) {
        test('Undo of the ${upgraded ? '«Not for me»' : 'removal'} of $name '
            'takes the ${automatic ? 'automatic quiet' : 'question'} back '
            'with everything else, and another one reaches it '
            'again', () async {
          await app.quietAutomatically(enabled: automatic);
          // One step before the threshold, whichever of the two it is.
          if (upgraded) {
            await app.notForMe(await app.forward(kind: kind));
          } else {
            await removals(2, kind: kind);
          }
          Future<Forwarded> waiting() async {
            final item = await app.forward(kind: kind);
            await app.db.execute(
              "UPDATE public.inbox_item SET private_note = 'In spring' "
              '${watched ? ', status = $_watching' : ''} '
              "WHERE user_id = '$quietViewer' "
              "AND beacon_id = '${item.beacon}'",
            );
            return item;
          }

          Future<String> cross(Forwarded item) async {
            final decision = await app.remove(item);
            if (upgraded) {
              expect((await app.state()).offers, isEmpty);
              expect((await app.state()).quiets, isEmpty);
              await app.upgrade(decision);
            }
            return decision;
          }

          Future<void> expectReached() async {
            final state = await app.state();
            expect(state.offers, hasLength(automatic ? 0 : 1));
            expect(state.quiets, hasLength(automatic ? 1 : 0));
          }

          final item = await waiting();
          final original = await restorable(item);
          final decision = await cross(item);
          await expectReached();

          await app.undo(decision);

          expect(await restorable(item), original);
          expect(await app.outcome(item), isNull);
          var state = await app.state();
          expect(state.offers, isEmpty);
          expect(state.quiets, isEmpty);

          await app.undo(decision);
          state = await app.state();
          expect(state.offers, isEmpty, reason: 'a repeated Undo');

          await cross(await waiting());
          await expectReached();
        });
      }
    }
  }

  test('Undo brings back what the deadline had recorded and counts it '
      'again', () async {
    await app.playAll([4, 4]);
    // No evidence is no miss; removing the item made it one.
    final silent = await app.play(outcomeNoEvidence);
    expect((await app.state()).offers, isEmpty);
    var original = await restorable(silent);
    var decision = await app.remove(silent);
    expect((await app.state()).offers, hasLength(1));
    await app.undo(decision);
    expect(await restorable(silent), original);
    expect((await app.state()).offers, isEmpty);

    // Opened and silent was a miss before the removal and is one after it.
    final opened = await app.play(outcomeOpenedSilent);
    final offer = (await app.state()).offers.single;
    original = await restorable(opened);
    decision = await app.remove(opened);
    expect((await app.state()).offers, [offer]);
    await app.undo(decision);
    expect(await restorable(opened), original);
    expect((await app.state()).offers, [offer]);
  });

  test('«Return to inbox» of the item that led to the question withdraws it '
      'too', () async {
    await removals(2);
    final item = await app.forward();
    await app.remove(item);
    expect((await app.state()).offers, hasLength(1));
    final returned = await app.app.returnToInbox(
      as: quietViewer,
      beacon: item.beacon,
    );
    expect(returned.applied, isTrue, reason: '$returned');
    expect(await app.outcome(item), isNull);
    expect((await app.state()).offers, isEmpty);
  });

  group('Undo leaves what does not depend on the removal:', () {
    test('a question or an automatic quiet that enough other misses still '
        'support', () async {
      for (final automatic in [false, true]) {
        await app.reset();
        await app.quietAutomatically(enabled: automatic);
        await removals(2);
        final third = await app.remove(await app.forward());
        await removals(1);
        final before = await app.state();
        expect([...before.offers, ...before.quiets], hasLength(1));
        await app.undo(third);
        expect(await app.state(), before);
      }
    });

    test('a manual quiet', () async {
      await app.quietAutomatically(enabled: true);
      await removals(2);
      final third = await app.remove(await app.forward());
      await app.quiet.quietManually(quietViewer, quietSender);
      final before = await app.state();
      expect(before.quiets, hasLength(2));
      await app.undo(third);
      expect(await app.state(), before);
    });

    test('a quiet the viewer agreed to', () async {
      await removals(2);
      final third = await app.remove(await app.forward());
      await app.quiet.accept(quietViewer, (await app.state()).offers.single.id);
      final before = await app.state();
      expect(before.quieted, const [
        (quietSender, kindRequest, QuietSpelling.acceptedOffer),
      ]);
      await app.undo(third);
      expect(await app.state(), before);
    });

    test('a refusal', () async {
      await removals(2);
      final third = await app.remove(await app.forward());
      await app.quiet.decline(
        quietViewer,
        (await app.state()).offers.single.id,
      );
      await app.undo(third);
      await removals(4);
      expect((await app.state()).offers, isEmpty);
    });

    test('the question about another sender or kind', () async {
      await removals(3, kind: kindPost);
      await removals(2);
      final third = await app.remove(await app.forward());
      expect((await app.state()).offers, hasLength(2));
      await app.undo(third);
      expect((await app.state()).offered, const [(quietSender, kindPost)]);
    });
  });

  group('An Undo that comes after', () {
    final newer = <String, Future<void> Function(Forwarded)>{
      'the viewer watched the Request': (item) => app.db.execute(
        'UPDATE public.inbox_item SET status = $_watching '
        "WHERE user_id = '$quietViewer' AND beacon_id = '${item.beacon}'",
      ),
      "the viewer answered «Can't help»": (item) => app.cantHelp(item),
      'the viewer offered help': (item) => app.offerHelp(item),
      'the viewer forwarded it on': (item) => app.forwardOn(item),
      'the forward was cancelled': (item) => app.app.cancelForward(item.edge),
      'its author closed the Request': (item) => app.app.data(
        quietAuthor,
        r'mutation($b: String!) { beaconClose(beaconId: $b) }',
        {'b': item.beacon},
      ),
      'its author deleted the Request': (item) => app.app.data(
        quietAuthor,
        r'mutation($b: String!) { beaconDeleteById(id: $b) }',
        {'b': item.beacon},
      ),
      'its author invited the viewer': (item) async => app.invite(item),
    };
    for (final automatic in [false, true]) {
      for (final MapEntry(key: name, value: act) in newer.entries) {
        test('$name says so and changes neither contacts, questions nor quiets '
            '(automatic quiet ${automatic ? 'on' : 'off'})', () async {
          await app.quietAutomatically(enabled: automatic);
          for (var i = 0; i < 2; i++) {
            await app.remove(await app.forward(sender: quietAuthor));
          }
          final item = await app.invitable();
          final decision = await app.remove(item);
          final reached = await app.state();
          expect([...reached.offers, ...reached.quiets], hasLength(1));
          await act(item);
          final contacts = await app.rows('beacon_forward_edge');
          final kept = await storedQuietForwards(app.db);

          final undone = await app.app.undo(decision, as: quietViewer);

          expect(undone.noLongerApplies, isTrue, reason: '$undone');
          expect(await app.rows('beacon_forward_edge'), contacts);
          expect(await storedQuietForwards(app.db), kept);
        });
      }
    }
  });
}
