@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/forward_contact_probe.dart';
import '../../support/forward_removal_harness.dart';

const _live = 'Nremovlive001';
const _clearedEvent = 'Nremovclear01';
const _arrival = 'Nremovarriv01';
const _mention = 'Nremovmentn01';

/// What a removed forward does to Activity: the item is gone after a complete
/// reload, with no row saying that it was removed, while everything the viewer
/// did not remove stays. Undo puts it back where it was. Every reading is a
/// fresh authenticated read, the one a reloaded app makes.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_ATTENTION_FORWARD_REMOVAL_TEST_DB',
    defaultNamePrefix: 'tentura_test_attn_removal',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late ForwardRemovalHarness app;

  setUpAll(() async => app = await ForwardRemovalHarness.start(target));
  setUp(() => app.reset());
  tearDownAll(() => app.stop());

  const reasons = {
    'a removal': outcomeRemoved,
    '«Not for me»': outcomeNotForMe,
    'a removal turned into «Not for me»': outcomeNotForMe,
  };

  Future<String> decide(String how, {String beacon = removalRequest}) async {
    if (how == '«Not for me»') return app.markedNotForMe(beacon: beacon);
    final id = await app.removed(beacon: beacon);
    if (how == 'a removal turned into «Not for me»') {
      expect((await app.upgrade(id)).applied, isTrue);
    }
    return id;
  }

  for (final how in reasons.keys) {
    for (final watching in [false, true]) {
      final placed = watching ? 'the Watching row' : 'the pinned card';

      test('$how takes $placed out of Activity without leaving a row, and '
          'Undo brings it back', () async {
        if (watching) await app.setStatus(1);
        final before = await app.activity();
        if (watching) {
          expect(before.outcome(removalRequest)?['forwardOutcome'], 'watching');
          expect(before.openForwards, 1);
        } else {
          expect(before.pin(removalRequest), isNotNull);
          expect(before.openForwards, 2);
        }

        final id = await decide(how);

        final after = await app.activity();
        expect(after.pin(removalRequest), isNull);
        expect(after.outcome(removalRequest), isNull);
        expect(after.events(removalRequest), isNull);
        expect(after.openForwards, 1, reason: 'only the other Request waits');
        expect(after.without(removalRequest), before.without(removalRequest));

        expect((await app.undo(id)).applied, isTrue);
        expect((await app.activity()).placement, before.placement);
      });

      test('$how of $placed leaves a live event of the same Request '
          'active', () async {
        if (watching) await app.setStatus(1);
        await app.receipt(_live);
        final before = await app.activity();
        final history = await app.history();

        final id = await decide(how);

        final after = await app.activity();
        expect(after.pin(removalRequest), isNull);
        expect(after.outcome(removalRequest), isNull);
        final row = after.events(removalRequest);
        expect(ActivityReading.eventIds(row), [_live]);
        expect(row!['eventTotal'], 1);
        expect(row['eventUnseenCount'], 1);
        expect(after.dot, isTrue);
        expect(await app.history(), history);

        expect((await app.undo(id)).applied, isTrue);
        expect((await app.activity()).placement, before.placement);
        expect(await app.history(), history);
      });
    }
  }

  test('a removed forward no longer lights the For You dot; Undo lights it '
      'again', () async {
    // Nothing else may ask for attention.
    await app.writer.execute(
      'DELETE FROM public.beacon_forward_edge '
      "WHERE id = '$removalOtherEdge'",
    );
    await app.writer.execute(
      'DELETE FROM public.inbox_item '
      "WHERE beacon_id = '$removalOtherRequest'",
    );
    expect((await app.activity()).dot, isTrue);

    final id = await app.removed();
    final after = await app.activity();
    expect(after.dot, isFalse);
    expect(after.openForwards, 0);

    await app.undo(id);
    expect((await app.activity()).dot, isTrue);
  });

  test('an obligation and an invitation on other Requests stay exactly as '
      'they were', () async {
    await app.receipt(
      'Nremovoblig01',
      beacon: removalOtherRequest,
      obligation: true,
    );
    // The invitation is for the Request beside it; remove a third one.
    final invite = await app.authorInvites();
    const third = 'Bremovreq0003';
    await app.writer.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status, published_at)
VALUES ('$third', '$removalAuthor', 'Third', 'desc', 0, now())
''');
    await app.forward('Fremovedge007', beacon: third);
    final before = await app.activity();
    expect(before.pin(removalRequest)?['inviteId'], invite);
    expect(before.summary['myDeskCount'], 1);

    final id = await app.removed(beacon: third);

    final after = await app.activity();
    expect(after.pin(third), isNull);
    expect(after.without(third), before.without(third));
    expect(after.summary, before.summary);

    await app.undo(id);
    expect((await app.activity()).placement, before.placement);
  });

  test('receipts of the removed Request stay in History, and one the viewer '
      'had cleared before stays cleared after Undo', () async {
    await app.receipt(
      _arrival,
      presentation: 'relay_received',
      kind: 'newRelay',
    );
    await app.receipt(_clearedEvent, seen: true, cleared: true);
    await app.receipt(_live);
    final before = await app.history();
    expect(before.keys, unorderedEquals([_arrival, _clearedEvent, _live]));
    expect(before[_clearedEvent]!.$2, isNotNull);

    final id = await app.removed();
    final removed = await app.history();
    expect(removed.keys, unorderedEquals(before.keys));
    expect(removed[_live], before[_live]);
    expect(removed[_clearedEvent], before[_clearedEvent]);

    await app.undo(id);
    expect(await app.history(), before);
  });

  test(
    "«Can't help» answered after a removal still gets its own Activity row",
    () async {
      await app.removed();
      expect((await app.activity()).outcome(removalRequest), isNull);

      await app.cantHelp('Away that weekend');

      expect(
        (await app.activity()).outcome(removalRequest)?['forwardOutcome'],
        'notInterested',
      );
    },
  );

  test('a removed Request stays out of Activity when somebody forwards it '
      'again to another person', () async {
    await app.removed();
    await app.forward(removalSecondEdge, recipient: removalStranger);

    final after = await app.activity();
    expect(after.pin(removalRequest), isNull);
    expect(after.outcome(removalRequest), isNull);
    expect(
      (await app.activity(as: removalStranger)).pin(removalRequest),
      isNotNull,
    );
  });

  group('A forwarded Post', () {
    /// Room access of the viewer in the Post.
    Future<Object?> access() async => (await app.writer.execute(
      'SELECT room_access FROM public.beacon_participant '
      "WHERE beacon_id = '$removalPost' AND user_id = '$removalViewer'",
    )).single.single;

    for (final MapEntry(key: how, value: outcome) in reasons.entries) {
      for (final seen in [false, true]) {
        for (final earlier in [null, outcomePassedOver]) {
          test('$how takes only its ${seen ? 'read' : 'unread'} arrival out '
              '(contact ${earlier ?? 'open'} before); the viewer stays in the '
              'Post and Undo brings the arrival back', () async {
            await seedContactOutcome(app.writer, removalPostEdge, earlier);
            await app.receipt(
              _arrival,
              beacon: removalPost,
              presentation: 'relay_received',
              kind: 'newRelay',
              seen: seen,
            );
            await app.receipt(
              _mention,
              beacon: removalPost,
              kind: 'roomMention',
            );
            final before = await app.activity();
            expect(before.events(removalPost)?['eventTotal'], 2);
            final history = await app.history(removalPost);
            final inbox = await app.inbox(beacon: removalPost);
            final contact = await app.contact(removalPostEdge);
            final admitted = await access();
            expect(admitted, 3);

            final id = await decide(how, beacon: removalPost);

            final row = (await app.activity()).events(removalPost);
            expect(row?['eventTotal'], 1);
            expect(ActivityReading.eventIds(row), [_mention]);
            expect((await app.contact(removalPostEdge)).outcome, outcome);
            expect((await app.contact(removalPostEdge)).resolvedAt, isNotNull);
            expect(await app.inbox(beacon: removalPost), inbox);
            expect(await access(), admitted);
            final removed = await app.history(removalPost);
            expect(removed.keys, containsAll([_arrival, _mention]));
            expect(removed[_mention], history[_mention]);

            final undone = await app.undo(id);

            expect(undone.applied, isTrue, reason: '$undone');
            final restored = (await app.activity()).events(removalPost);
            expect(restored, before.events(removalPost));
            final after = await app.history(removalPost);
            expect(after[_arrival], history[_arrival]);
            expect(after[_mention], history[_mention]);
            expect(await app.contact(removalPostEdge), contact);
            expect(await app.inbox(beacon: removalPost), inbox);
            expect(await access(), admitted);
          });
        }
      }
    }

    for (final how in reasons.keys) {
      test('can still be written in after $how', () async {
        await decide(how, beacon: removalPost);
        expect(await access(), 3);
        await app.writeInPost('Still here');
      });
    }

    final newer = <String, Future<void> Function()>{
      'writing in it': () => app.writeInPost('Count me in'),
      'leaving it': () => app.data(
        removalViewer,
        r'mutation($b: String!) { postLeave(id: $b) }',
        {'b': removalPost},
      ),
    };
    for (final MapEntry(key: name, value: act) in newer.entries) {
      test('is not brought back over $name', () async {
        final id = await app.removed(beacon: removalPost);
        await act();
        final after = await app.everything();

        expect((await app.upgrade(id)).noLongerApplies, isTrue);
        expect((await app.undo(id)).noLongerApplies, isTrue);

        expect(await app.everything(), after);
      });
    }

    test('with nothing but its arrival leaves Activity completely', () async {
      await app.receipt(
        _arrival,
        beacon: removalPost,
        presentation: 'relay_received',
        kind: 'newRelay',
      );
      expect((await app.activity()).events(removalPost), isNotNull);

      final id = await app.removed(beacon: removalPost);
      final after = await app.activity();
      expect(after.events(removalPost), isNull);
      expect(after.outcome(removalPost), isNull);

      await app.undo(id);
      expect((await app.activity()).events(removalPost), isNotNull);
    });
  });
}
