@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/forward_contact_probe.dart';
import '../../support/quiet_forwards_harness.dart';
import '../../support/quiet_forwards_probe.dart';

/// Only the viewer's own decision about an ordinary forward says something
/// about its sender's forwards. An author's invitation, and leaving or
/// returning to a Post, end as the same stored outcomes but are neither a miss
/// nor an answer.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_QUIET_FORWARDS_PROVENANCE_TEST_DB',
    defaultNamePrefix: 'tentura_test_quiet_prov',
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

  // Whoever invites is the Request's author, so the author is the sender here.
  const byAuthor = [(quietAuthor, kindRequest)];
  Future<void> miss(int times) async {
    for (var i = 0; i < times; i++) {
      await app.remove(await app.forward(sender: quietAuthor));
    }
  }

  Future<int?> outcomeOf(String beacon) async =>
      (await app.db.execute(
            'SELECT contact_outcome FROM public.beacon_forward_edge '
            "WHERE beacon_id = '$beacon' AND sender_id = '$quietAuthor' "
            "AND recipient_id = '$quietViewer'",
          )).single.single
          as int?;

  for (final warm in [true, false]) {
    for (final reused in [false, true]) {
      final invitation =
          'An invitation of a ${warm ? 'warm' : 'cold'} candidate on '
          '${reused ? 'a reused forward' : 'a new edge'}';

      Future<({String beacon, String invite})> invited() async {
        final item = await app.invitable(warm: warm, forwarded: reused);
        return (beacon: item.beacon, invite: await app.invite(item));
      }

      group(invitation, () {
        test('that is accepted is no answer', () async {
          await miss(2);
          final (:beacon, :invite) = await invited();
          await app.answerInvite('Accept', invite);
          expect(await outcomeOf(beacon), outcomeEngaged);
          await miss(1);
          expect((await app.state()).offered, byAuthor);
        });

        test('that is declined is neither an answer nor a miss', () async {
          await miss(1);
          final (:beacon, :invite) = await invited();
          await app.answerInvite('Decline', invite);
          expect(await outcomeOf(beacon), outcomeCantHelp);
          await miss(1);
          expect((await app.state()).offers, isEmpty);
          await miss(1);
          expect((await app.state()).offered, byAuthor);
        });

        test('accepted during a quiet does not end it', () async {
          await miss(3);
          await app.quiet.accept(
            quietViewer,
            (await app.state()).offers.single.id,
          );
          final before = await app.state();
          expect(before.quiets, hasLength(1));
          final (:beacon, :invite) = await invited();
          await app.answerInvite('Accept', invite);
          expect(await outcomeOf(beacon), outcomeEngaged);
          expect(await app.state(), before);
        });

        test('whose deadline passes is no miss, opened or not', () async {
          await miss(2);
          for (final opened in [false, true]) {
            final (:beacon, invite: _) = await invited();
            if (opened) {
              await app.db.execute('''
INSERT INTO public.beacon_field_seen (user_id, beacon_id)
VALUES ('$quietViewer', '$beacon') ON CONFLICT DO NOTHING
''');
            }
            await app.db.execute('''
UPDATE public.beacon_forward_edge
SET contact_deadline_at = now() WHERE beacon_id = '$beacon'
''');
            await app.sweep();
            expect(await outcomeOf(beacon), isNull);
          }
          expect((await app.state()).offers, isEmpty);
          await miss(1);
          expect((await app.state()).offered, byAuthor);
        });
      });
    }

    test('Inviting a ${warm ? 'warm' : 'cold'} candidate on a forward already '
        'counted as a miss drops that miss and the offer it led to', () async {
      final counted = await app.invitable(warm: warm);
      await app.remove(counted);
      await miss(2);
      expect((await app.state()).offered, byAuthor);

      await app.invite(counted);

      expect((await app.state()).offers, isEmpty);
      await miss(1);
      expect((await app.state()).offered, byAuthor);
    });
  }

  test('Leaving a Post and coming back is neither a miss nor an '
      'answer', () async {
    Future<void> leaveAndReturn() async {
      final post = await app.forward(kind: kindPost);
      for (final operation in ['postLeave', 'postReturn']) {
        await app.app.data(
          quietViewer,
          'mutation(\$id: String!) { $operation(id: \$id) }',
          {'id': post.beacon},
        );
        expect(await app.outcome(post), outcomeCantHelp, reason: operation);
      }
    }

    await app.play(4, kind: kindPost);
    await leaveAndReturn();
    await app.play(4, kind: kindPost);
    await leaveAndReturn();
    expect((await app.state()).offers, isEmpty, reason: 'two misses');
    await app.play(4, kind: kindPost);
    expect((await app.state()).offered, const [(quietSender, kindPost)]);
  });

  test('Leaving a Request made from a Post is no answer either', () async {
    await app.playAll([4, 4]);
    final converted = await app.forward();
    await app.db.execute('''
INSERT INTO public.beacon_participant
  (id, beacon_id, user_id, role, status, room_access)
VALUES ('Pquietconv001', '${converted.beacon}', '$quietViewer', 6, 0, 3)
''');
    await app.app.data(
      quietViewer,
      r'mutation($id: String!) { postLeave(id: $id) }',
      {'id': converted.beacon},
    );
    expect(await app.outcome(converted), outcomeCantHelp);
    expect((await app.state()).offers, isEmpty);
    await app.play(4);
    expect(
      (await app.state()).offered,
      const [(quietSender, kindRequest)],
    );
  });

  test('Leaving a Post does not end a quiet', () async {
    await app.playAll([4, 4, 4], kind: kindPost);
    await app.quiet.accept(quietViewer, (await app.state()).offers.single.id);
    final before = await app.state();
    expect(before.quiets, hasLength(1));
    final post = await app.forward(kind: kindPost);
    await app.app.data(
      quietViewer,
      r'mutation($id: String!) { postLeave(id: $id) }',
      {'id': post.beacon},
    );
    expect(await app.outcome(post), outcomeCantHelp);
    expect(await app.state(), before);
  });

  group("A «Can't help» is what the viewer did, not what is written:", () {
    test("help offered on a Request already answered «Can't help» is no "
        'second answer', () async {
      final answered = await app.forward();
      await app.cantHelp(answered);
      await app.passDays(1);
      await app.playAll([4, 4]);

      await app.offerHelp(answered);

      expect(await app.outcome(answered), outcomeCantHelp);
      await app.play(4);
      expect(
        (await app.state()).offered,
        const [(quietSender, kindRequest)],
      );
    });

    test('a dismissal with a message or a private note stays a miss', () async {
      for (final text in ["Can't help", 'I cannot', 'cantHelp']) {
        final item = await app.forward();
        await dismissPlainly(
          app.db,
          userId: quietViewer,
          beaconId: item.beacon,
          rejectionMessage: text,
          privateNote: text,
        );
        expect(await app.outcome(item), outcomeRemoved);
      }
      expect(
        (await app.state()).offered,
        const [(quietSender, kindRequest)],
      );
    });
  });
}
