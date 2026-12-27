@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/forward_contact_probe.dart';
import '../../support/forward_removal_harness.dart';
import '../../support/quiet_forwards_probe.dart';

const _needsMe = 0;
const _watching = 1;
const _rejected = 2;

/// Taking a forwarded Request out of Activity, saying it is «Not for me» and
/// taking either back. Undo reverses one particular removal: it restores what
/// that removal changed and gives way to anything the viewer, the sender or
/// the author has done since. Everything runs through the production GraphQL
/// operations against a real Postgres.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_FORWARD_REMOVAL_TEST_DB',
    defaultNamePrefix: 'tentura_test_forward_removal',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late ForwardRemovalHarness app;

  setUpAll(() async {
    app = await ForwardRemovalHarness.start(target);
    await installContactOutcomeAudit(app.writer);
  });
  setUp(() async {
    await app.reset();
    await clearContactOutcomeAudit(app.writer);
  });
  tearDownAll(() => app.stop());

  /// Seeds the state before a removal and returns it.
  Future<List<Object?>> before({
    int status = _needsMe,
    String note = '',
    int? outcome,
  }) async {
    await app.setStatus(status);
    await app.setNote(note);
    await seedContactOutcome(app.writer, removalEdge, outcome);
    return app.restorable();
  }

  for (final status in [_needsMe, _watching]) {
    for (final note in ['', 'Ask me in spring']) {
      final from =
          'a Request ${status == _watching ? 'being watched' : 'not answered'} '
          '${note.isEmpty ? 'without' : 'with'} a private note';

      test('removing $from puts it aside without an explanation', () async {
        await before(status: status, note: note);

        final answer = await app.remove();

        expect(answer.applied, isTrue, reason: '$answer');
        final row = await app.inbox();
        expect(row['status'], _rejected);
        expect(row['rejection_message'], isEmpty);
        expect(row['private_note'], note);
        final contact = await app.contact();
        expect(contact.outcome, outcomeRemoved);
        expect(contact.resolvedAt, isNotNull);
      });

      test('«Not for me» on $from is one step', () async {
        await before(status: status, note: note);

        final answer = await app.notForMe();

        expect(answer.applied, isTrue, reason: '$answer');
        final row = await app.inbox();
        expect(row['status'], _rejected);
        expect(row['rejection_message'], isEmpty);
        expect(row['private_note'], note);
        final contact = await app.contact();
        expect(contact.outcome, outcomeNotForMe);
        expect(contact.resolvedAt, isNotNull);
      });
    }
  }

  test('«Not for me» after a removal changes its reason once and keeps its '
      'identity', () async {
    final id = await app.removed();

    for (var call = 0; call < 2; call++) {
      final answer = await app.upgrade(id);
      expect(answer.applied, isTrue, reason: '$answer');
      expect(answer.decisionId, id);
      expect(await auditedOutcomes(app.writer, removalEdge), [
        outcomeRemoved,
        outcomeNotForMe,
      ], reason: 'one contact, counted once');
    }
    final after = await app.everything();
    await app.upgrade(id);
    expect(await app.everything(), after);
    expect((await app.inbox())['status'], _rejected);
    expect((await app.inbox())['rejection_message'], isEmpty);
  });

  test('«Not for me» sent twice directly is one decision', () async {
    final id = await app.markedNotForMe();
    final after = await app.everything();

    final again = await app.notForMe();

    expect(again.applied, isTrue, reason: '$again');
    expect(again.decisionId, id);
    expect(await app.everything(), after);
  });

  test("neither a removal nor «Not for me» tells anybody, while «Can't help» "
      'still tells the author', () async {
    final none = await app.receipts();
    final id = await app.removed();
    expect(await app.receipts(), none);
    await app.upgrade(id);
    expect(await app.receipts(), none);
    await app.undo(id);
    await app.markedNotForMe();
    expect(await app.receipts(), none);

    await app.cantHelp('Away that weekend');

    expect(await app.receipts(), [
      ...none,
      (removalAuthor, 'forward_declined'),
    ]);
  });

  for (final way in ['a removal', 'a direct «Not for me»', 'an upgrade']) {
    Future<String> decide() async {
      if (way == 'a direct «Not for me»') return app.markedNotForMe();
      final id = await app.removed();
      if (way == 'an upgrade') {
        expect((await app.upgrade(id)).applied, isTrue);
      }
      return id;
    }

    final recorded = way == 'a removal' ? outcomeRemoved : outcomeNotForMe;

    group('Undo of $way', () {
      for (final status in [_needsMe, _watching]) {
        for (final note in ['', 'Ask me in spring']) {
          test('brings back status $status, '
              '${note.isEmpty ? 'an empty' : 'the written'} note and an '
              'unanswered contact', () async {
            final original = await before(status: status, note: note);
            final id = await decide();
            expect((await app.contact()).outcome, recorded);

            final undone = await app.undo(id);

            expect(undone.applied, isTrue, reason: '$undone');
            expect(await app.restorable(), original);
            final contact = await app.contact();
            expect(contact.outcome, isNull);
            expect(contact.resolvedAt, isNull);
          });
        }
      }

      for (final earlier in [
        outcomeIgnored,
        outcomeOpenedSilent,
        outcomePassedOver,
        outcomeNoEvidence,
      ]) {
        test('brings back what the deadline had recorded ($earlier), with its '
            'time', () async {
          final original = await before(outcome: earlier);
          final id = await decide();
          expect((await app.contact()).outcome, recorded);

          expect((await app.undo(id)).applied, isTrue);

          expect(await app.restorable(), original);
          expect((await app.contact()).outcome, earlier);
        });
      }

      for (final kept in [outcomeEngaged, outcomeCantHelp]) {
        test('and the decision itself never touch an answer already given '
            '($kept)', () async {
          final original = await before(outcome: kept);
          final contact = await app.contact();
          expect(contact.outcome, kept);

          final id = await decide();
          expect(await app.contact(), contact);

          expect((await app.undo(id)).applied, isTrue);
          expect(await app.restorable(), original);
        });
      }

      test('restores two forwards that ended differently, each to its own '
          'state', () async {
        await app.forward(removalSecondEdge, sender: removalSecondSender);
        await seedContactOutcome(
          app.writer,
          removalSecondEdge,
          outcomePassedOver,
        );
        final original = await app.restorable();
        final id = await decide();
        for (final edge in [removalEdge, removalSecondEdge]) {
          expect((await app.contact(edge)).outcome, recorded);
        }

        expect((await app.undo(id)).applied, isTrue);

        expect(await app.restorable(), original);
      });

      test('is final: a second Undo succeeds without effect and a late '
          '«Not for me» changes nothing', () async {
        final original = await before(note: 'Ask me in spring');
        final id = await decide();
        await app.undo(id);
        expect(await app.restorable(), original);
        final after = await app.everything();

        final again = await app.undo(id);
        expect(again.applied, isTrue, reason: '$again');
        expect(await app.everything(), after);

        await app.upgrade(id);
        expect(await app.everything(), after);
      });
    });
  }

  test('a forward from somebody else after the removal keeps its own '
      'unanswered contact through «Not for me» and Undo', () async {
    final id = await app.removed();
    await app.forward(removalSecondEdge, sender: removalSecondSender);
    final arrived = await app.inbox();
    expect(arrived['forward_count'], 2);

    expect((await app.upgrade(id)).applied, isTrue);
    expect((await app.contact()).outcome, outcomeNotForMe);
    expect((await app.contact(removalSecondEdge)).outcome, isNull);
    expect((await app.contact(removalSecondEdge)).resolvedAt, isNull);

    expect((await app.undo(id)).applied, isTrue);
    expect((await app.contact()).outcome, isNull);
    expect((await app.contact(removalSecondEdge)).outcome, isNull);
    final row = await app.inbox();
    expect(row['status'], _needsMe);
    expect(row['forward_count'], 2);
    expect(row['latest_forward_at'], arrived['latest_forward_at']);
  });

  test('a note edited after the removal is not a new decision, and Undo keeps '
      'the edited text', () async {
    await before(note: 'First thought');
    final id = await app.removed();
    // Editing the note of a removed Request is the app's own dismiss write.
    await dismissPlainly(
      app.writer,
      userId: removalViewer,
      beaconId: removalRequest,
      privateNote: 'Second thought',
    );
    expect(await auditedOutcomes(app.writer, removalEdge), [outcomeRemoved]);
    final repeated = await app.remove();
    expect(repeated.decisionId, id, reason: 'still the same decision');
    expect((await app.inbox())['private_note'], 'Second thought');

    expect((await app.undo(id)).applied, isTrue);

    final row = await app.inbox();
    expect(row['status'], _needsMe);
    expect(row['private_note'], 'Second thought');
    expect((await app.contact()).outcome, isNull);
  });

  group('A removal overtaken by something newer can no longer be undone or '
      'changed:', () {
    final newer = <String, (Future<void> Function(), int? contact)>{
      'the viewer watches the Request': (
        () => app.setStatus(_watching),
        outcomeRemoved,
      ),
      "the viewer answers «Can't help»": (
        () => app.cantHelp('Away that weekend'),
        outcomeCantHelp,
      ),
      'the viewer offers help': (() => app.offerHelp(), outcomeEngaged),
      'the only sender cancels the forward': (
        () => app.cancelForward(removalEdge),
        outcomeRemoved,
      ),
      'the author closes the Request': (
        () => app.closeRequest(),
        outcomeRemoved,
      ),
      'the author deletes the Request': (
        () => app.deleteRequest(),
        outcomeRemoved,
      ),
      'the author invites the viewer': (
        () async => app.authorInvites(),
        outcomeRemoved,
      ),
    };
    for (final MapEntry(key: name, value: (act, contact)) in newer.entries) {
      test(name, () async {
        final id = await app.removed();
        await act();
        expect((await app.contact()).outcome, contact);
        final after = await app.everything();

        final undone = await app.undo(id);
        expect(undone.noLongerApplies, isTrue, reason: '$undone');
        expect(await app.everything(), after);

        final upgraded = await app.upgrade(id);
        expect(upgraded.noLongerApplies, isTrue, reason: '$upgraded');
        expect(await app.everything(), after);
      });

      for (final automatic in [false, true]) {
        test('$name, after a second «Not for me» that led to '
            '${automatic ? 'an automatic quiet' : 'a question'}', () async {
          const quiet = QuietForwards();
          await app.data(
            removalViewer,
            r'mutation($on: Boolean!) { setNoisyWallEnabled(enabled: $on) }',
            {'on': automatic},
          );
          await app.markedNotForMe(beacon: removalOtherRequest);
          final id = await app.markedNotForMe();
          final reached = await quiet.state(removalViewer);
          expect(reached.offers, hasLength(automatic ? 0 : 1));
          expect(reached.quiets, hasLength(automatic ? 1 : 0));
          await act();
          final kept = await quiet.state(removalViewer);
          final after = await app.everything();

          final undone = await app.undo(id);

          expect(undone.noLongerApplies, isTrue, reason: '$undone');
          expect(await quiet.state(removalViewer), kept);
          expect(await app.everything(), after);
        });
      }
    }
  });

  group('«Return to inbox» in the list of removed items', () {
    for (final status in [_needsMe, _watching]) {
      for (final notForMe in [false, true]) {
        test('makes ${notForMe ? 'a «Not for me»' : 'a removed'} Request '
            '(status $status before) wait for an answer again', () async {
          await before(status: status, note: 'Ask me in spring');
          final id = await app.removed();
          if (notForMe) await app.upgrade(id);
          expect((await app.inbox())['status'], _rejected);

          final returned = await app.returnToInbox();

          expect(returned.applied, isTrue, reason: '$returned');
          final row = await app.inbox();
          expect(row['status'], _needsMe);
          expect(row['private_note'], 'Ask me in spring');
          final contact = await app.contact();
          expect(contact.outcome, isNull);
          expect(contact.resolvedAt, isNull);
          expect((await app.activity()).pin(removalRequest), isNotNull);
        });
      }
    }

    test("keeps the answer «Can't help» and only brings the Request "
        'back', () async {
      await app.cantHelp();
      final answered = await app.contact();
      expect(
        (await app.activity()).outcome(removalRequest)?['forwardOutcome'],
        'notInterested',
        reason: "«Can't help» keeps its Activity row",
      );

      expect((await app.returnToInbox()).applied, isTrue);

      expect((await app.inbox())['status'], _needsMe);
      expect(await app.contact(), answered);
      expect(answered.outcome, outcomeCantHelp);
    });

    test('leaves a newer decision from another session alone', () async {
      await app.removed();
      await app.setStatus(_watching);
      final after = await app.everything();

      expect((await app.returnToInbox()).applied, isFalse);

      expect(await app.everything(), after);
    });

    test('does not guess the contact of a Request an older app '
        'dismissed', () async {
      await dismissPlainly(
        app.writer,
        userId: removalViewer,
        beaconId: removalRequest,
      );
      final contact = await app.contact();
      expect(contact.outcome, outcomeRemoved);

      expect((await app.returnToInbox()).applied, isTrue);

      expect((await app.inbox())['status'], _needsMe);
      expect(await app.contact(), contact);
    });
  });
}
