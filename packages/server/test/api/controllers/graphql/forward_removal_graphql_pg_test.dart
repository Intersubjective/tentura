@Tags(['pg', 'multi-connection'])
@Timeout(Duration(minutes: 3))
library;

// Public API contract of the removal operations: what the signed-in viewer
// gets back, how repeated, concurrent and stale calls behave, and who is
// refused.
import 'package:test/test.dart';

import '../../../support/disposable_pg_target.dart';
import '../../../support/forward_contact_probe.dart';
import '../../../../../client/test/support/forward_removal_contract.dart';
import '../../../support/forward_removal_harness.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_FORWARD_REMOVAL_GRAPHQL_TEST_DB',
    defaultNamePrefix: 'tentura_test_forward_removal_gql',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late ForwardRemovalHarness app;

  setUpAll(() async {
    app = await ForwardRemovalHarness.start(target, connections: 8);
  });
  setUp(() => app.reset());
  tearDownAll(() => app.stop());

  final decisions = <String, Future<RemovalAnswer> Function({String? as})>{
    'a removal': ({as = removalViewer}) => app.remove(as: as),
    '«Not for me»': ({as = removalViewer}) => app.notForMe(as: as),
  };

  for (final MapEntry(key: name, value: decide) in decisions.entries) {
    test('$name answers with an identity and the person who passed the '
        'Request on', () async {
      final answer = await decide();

      expect(answer.applied, isTrue, reason: '$answer');
      expect(answer.decisionId, isNotEmpty);
      expect(answer.forwarders, {removalSender: 'Sam Sender'});
    });

    test('$name answers everybody who passed the Request on, except a '
        'cancelled forward', () async {
      await app.forward(removalSecondEdge, sender: removalSecondSender);
      await app.forward('Fremovedge009', sender: removalStranger);
      await app.cancelForward('Fremovedge009');

      final answer = await decide();

      expect(answer.forwarders, {
        removalSender: 'Sam Sender',
        removalSecondSender: 'Sofia Second',
      });
      final outcome = name == 'a removal' ? outcomeRemoved : outcomeNotForMe;
      for (final edge in [removalEdge, removalSecondEdge]) {
        expect((await app.contact(edge)).outcome, outcome);
      }
      expect((await app.contact('Fremovedge009')).outcome, isNull);
      expect((await app.contact(removalOtherEdge)).outcome, isNull);
    });

    test('$name repeated, or sent by two sessions at once, is one '
        'decision', () async {
      final both = await Future.wait([decide(), decide()]);
      expect(both.map((a) => a.applied), [true, true], reason: '$both');
      expect(both.map((a) => a.decisionId).toSet(), hasLength(1));
      final after = await app.everything();

      final again = await decide();

      expect(again.applied, isTrue);
      expect(again.decisionId, both.first.decisionId);
      expect(again.forwarders, {removalSender: 'Sam Sender'});
      expect(await app.everything(), after);
      expect(
        (await app.undo(again.decisionId)).applied,
        isTrue,
        reason: 'the shared identity takes the one decision back',
      );
      expect((await app.inbox())['status'], 0);
      expect((await app.contact()).outcome, isNull);
    });
  }

  for (final second in decisions.keys) {
    test('after Undo, $second is a new decision that the first identity can '
        'neither change nor take back', () async {
      final first = await app.removed();
      expect((await app.undo(first)).applied, isTrue);
      final current = await decisions[second]!();
      expect(current.applied, isTrue, reason: '$current');
      expect(current.decisionId, isNot(first));
      final after = await app.everything();

      await app.upgrade(first);
      expect(await app.everything(), after);
      await app.undo(first);
      expect(await app.everything(), after);

      expect((await app.undo(current.decisionId)).applied, isTrue);
      expect((await app.inbox())['status'], 0);
      expect((await app.contact()).outcome, isNull);
    });
  }

  group('is refused and changes nothing:', () {
    final reasons = <String, Future<void> Function()>{
      'the Request never reached the viewer': () => app.writer
          .execute(
            'DELETE FROM public.beacon_forward_edge '
            "WHERE id = '$removalEdge'",
          )
          .then(
            (_) => app.writer.execute(
              "DELETE FROM public.inbox_item WHERE beacon_id = '$removalRequest'",
            ),
          ),
      'the only forward was cancelled': () => app.cancelForward(removalEdge),
      'the Request closed before an answer': () async {
        await app.closeRequest();
        expect((await app.inbox())['status'], 3);
      },
      'the Request was deleted before an answer': () async {
        await app.deleteRequest();
        expect((await app.inbox())['status'], 4);
      },
      'the viewer is helping': () => app.offerHelp(),
      'the forward is an author invitation': () async {
        await app.writer.execute(
          'DELETE FROM public.beacon_forward_edge '
          "WHERE id = '$removalEdge'",
        );
        await app.authorInvites();
        expect((await app.inbox())['status'], 0);
      },
    };
    for (final MapEntry(key: reason, value: arrange) in reasons.entries) {
      for (final MapEntry(key: name, value: decide) in decisions.entries) {
        test('$name when $reason', () async {
          await arrange();
          final before = await app.everything();

          final answer = await decide();

          expect(answer.applied, isFalse, reason: '$answer');
          expect(await app.everything(), before);
        });
      }
    }

    test('every operation of somebody who is not signed in', () async {
      final untouched = await app.everything();
      for (final answer in [
        await app.remove(as: null),
        await app.notForMe(as: null),
      ]) {
        expect(answer.body['errors'], isNotEmpty);
        expect(await app.everything(), untouched);
      }
      final id = await app.removed();
      final before = await app.everything();
      for (final answer in [
        await app.upgrade(id, as: null),
        await app.undo(id, as: null),
        await app.returnToInbox(as: null),
      ]) {
        expect(answer.body['errors'], isNotEmpty);
        expect(await app.everything(), before);
      }
    });

    test('a removal by the sender, the author or a stranger', () async {
      final before = await app.everything();
      for (final other in [removalSender, removalAuthor, removalStranger]) {
        for (final decide in decisions.values) {
          expect((await decide(as: other)).applied, isFalse);
          expect(await app.everything(), before);
        }
      }
    });

    test("somebody else's use of the viewer's identity, in the same words as "
        'an identity that does not exist', () async {
      final id = await app.removed();
      final unknown = unknownDecision(id);
      final before = await app.everything();
      for (final other in [removalSender, removalAuthor, removalStranger]) {
        for (final call in [app.upgrade, app.undo]) {
          final real = await call(id, as: other);
          final none = await call(unknown, as: other);
          expect(real.applied, isFalse);
          expect('$real'.replaceAll(id, '*'), '$none'.replaceAll(unknown, '*'));
          expect(await app.everything(), before);
        }
      }
      expect(
        (await app.undo(id)).applied,
        isTrue,
        reason: "still the viewer's",
      );
    });
  });

  group('A private note given with the removal', () {
    const earlier = 'Ask me in spring';
    const written = 'Too far away';

    for (final watching in [false, true]) {
      final placed = watching ? 'a watched Request' : 'an unanswered Request';

      test('of $placed is stored for the viewer alone, and Undo restores the '
          'note stored before it', () async {
        if (watching) await app.setStatus(1);
        await app.setNote(earlier);
        final before = await app.restorable();

        final answer = await app.remove(note: written);

        expect(answer.applied, isTrue, reason: '$answer');
        expect((await app.inbox())['private_note'], written);
        expect((await app.inbox())['status'], 2);
        // Nothing that belongs to the forward or its people carries it.
        expect((await app.inbox())['rejection_message'], isEmpty);
        expect('${await app.edges()}', isNot(contains(written)));
        expect(await app.receipts(), isEmpty);

        expect((await app.undo(answer.decisionId)).applied, isTrue);
        expect(await app.restorable(), before);
      });

      test('of $placed also goes back after «Not for me»', () async {
        if (watching) await app.setStatus(1);
        await app.setNote(earlier);
        final before = await app.restorable();
        final id = (await app.remove(note: written)).decisionId;

        expect((await app.upgrade(id)).applied, isTrue);
        expect((await app.inbox())['private_note'], written);

        expect((await app.undo(id)).applied, isTrue);
        expect(await app.restorable(), before);
      });
    }

    test('is absent from a plain removal, which keeps the stored '
        'one', () async {
      expect(
        (await app.mutationArguments())[RemovalWire.remove.operation]!.keys,
        contains(RemovalWire.note),
        reason: 'the removal takes no private note yet',
      );
      await app.setNote(earlier);

      expect((await app.remove()).applied, isTrue);

      expect((await app.inbox())['private_note'], earlier);
    });

    test('changes nothing for somebody who cannot remove the '
        'Request', () async {
      final before = await app.everything();
      for (final other in [removalSender, removalAuthor, removalStranger]) {
        expect((await app.remove(as: other, note: written)).applied, isFalse);
        expect(await app.everything(), before);
      }
    });
  });

  test('the operations take only the item or the decision, never who is '
      'asking or what to restore', () async {
    final arguments = await app.mutationArguments();
    for (final (operation: name, :argument) in RemovalWire.all) {
      expect(arguments, contains(name));
      final own = arguments[name]!;
      expect(own.keys, contains(argument), reason: name);
      // The viewer may write their own note with a removal, and only there;
      // no operation takes the note that an Undo restores.
      final others = name == RemovalWire.remove.operation
          ? own.keys.where((key) => key != RemovalWire.note)
          : own.keys;
      expect(
        others.where(
          RegExp(
            'user|account|viewer|recipient|status|outcome|contact|note|prior',
            caseSensitive: false,
          ).hasMatch,
        ),
        isEmpty,
        reason: name,
      );
    }
  });
}
