@Tags(['pg'])
@Timeout(Duration(minutes: 3))
library;

import 'package:test/test.dart';

import '../../../../../client/test/support/quiet_forwards_contract.dart';
import '../../../support/disposable_pg_target.dart';
import '../../../support/quiet_forwards_api.dart';
import '../../../support/quiet_forwards_harness.dart';
import '../../../support/quiet_forwards_probe.dart';

const _fortnight = Duration(days: 14);
const _unknown = '00000000-0000-4000-8000-000000000000';

const _manual = [
  (quietSender, kindRequest, QuietWire.manual),
  (quietSender, kindPost, QuietWire.manual),
];

/// The public API of quiet forwards: what the signed-in viewer reads and may
/// change, what repeated and outdated calls answer, and that nobody can reach
/// another person's offers and quiets. Everything goes through the production
/// GraphQL endpoint on a real Postgres.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_QUIET_FORWARDS_GRAPHQL_TEST_DB',
    defaultNamePrefix: 'tentura_test_quiet_gql',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late QuietForwardsHarness app;
  late QuietForwardsApi api;

  setUpAll(() async {
    app = await QuietForwardsHarness.start(target);
    api = QuietForwardsApi(app.app);
  });
  setUp(() => app.reset());
  tearDownAll(() => app.stop());

  Future<void> miss({
    int times = 3,
    int kind = kindRequest,
    String sender = quietSender,
  }) async {
    for (var i = 0; i < times; i++) {
      await app.remove(await app.forward(kind: kind, sender: sender));
    }
  }

  Future<String> offered({
    int kind = kindRequest,
    String sender = quietSender,
  }) async {
    await miss(kind: kind, sender: sender);
    return (await api.read()).offers
        .singleWhere((o) => o.kind == kind && o.sender == sender)
        .id;
  }

  Future<void> quietByOffer({
    int kind = kindRequest,
    String sender = quietSender,
  }) async {
    final answer = await api.accept(await offered(kind: kind, sender: sender));
    expect(answer.applied, isTrue, reason: '$answer');
  }

  Future<void> quietAutomatically({
    int kind = kindRequest,
    String sender = quietSender,
  }) async {
    await app.quietAutomatically(enabled: true);
    await miss(kind: kind, sender: sender);
    await app.quietAutomatically(enabled: false);
  }

  Future<List<Object?>> stored() => storedQuietForwards(app.db);

  /// The quiet of [sender] ends exactly 14 days after it began.
  Future<void> expectFortnight(
    DateTime? endsAt, {
    String sender = quietSender,
  }) async {
    final began = (await app.state()).quiets
        .singleWhere((q) => q.sender == sender)
        .startedAt;
    expect(endsAt, isNotNull);
    expect(
      endsAt!.difference(began.add(_fortnight)).abs(),
      lessThan(const Duration(milliseconds: 1)),
    );
  }

  group('Reading', () {
    test('without anything pending or quiet answers two empty lists', () async {
      final told = await api.read();
      expect(told.offers, isEmpty);
      expect(told.quiets, isEmpty);
    });

    test('after three removals shows one question about that sender and kind, '
        'and the same one when read again', () async {
      await miss(times: 2);
      expect((await api.read()).offers, isEmpty);
      await miss(times: 1);

      final told = await api.read();
      expect(told.offered, [(quietSender, kindRequest)]);
      expect(told.offers.single.id, isNotEmpty);
      expect(told.quiets, isEmpty);
      expect(await api.read(), told);
    });

    test('tells offers about different kinds and senders apart', () async {
      await miss();
      await miss(kind: kindPost);
      await miss(sender: quietSecondSender);
      final told = await api.read();
      expect(
        told.offered,
        unorderedEquals([
          (quietSender, kindRequest),
          (quietSender, kindPost),
          (quietSecondSender, kindRequest),
        ]),
      );
      expect({for (final o in told.offers) o.id}, hasLength(3));
    });

    test('shows why each sender is quiet, for what and until when', () async {
      await quietByOffer();
      await quietAutomatically(kind: kindPost, sender: quietSecondSender);
      await api.quieted(quietStranger);

      final told = await api.read();

      expect(told.offers, isEmpty);
      expect(
        told.quieted,
        unorderedEquals([
          (quietSender, kindRequest, QuietWire.accepted),
          (quietSecondSender, kindPost, QuietWire.automatic),
          (quietStranger, kindRequest, QuietWire.manual),
          (quietStranger, kindPost, QuietWire.manual),
        ]),
      );
      for (final quiet in told.quiets) {
        if (quiet.source == QuietWire.manual) {
          expect(quiet.endsAt, isNull);
        } else {
          await expectFortnight(quiet.endsAt, sender: quiet.sender);
        }
      }
    });
  });

  group('Accepting an offer', () {
    test('answers with the quiet it began, for that sender and kind and for '
        '14 days, and closes the question', () async {
      final other = await offered(kind: kindPost);
      final answer = await api.accept(await offered());

      expect(answer.applied, isTrue, reason: '$answer');
      final quiet = answer.quiet!;
      expect(quiet.sender, quietSender);
      expect(quiet.kind, kindRequest);
      expect(quiet.source, QuietWire.accepted);
      await expectFortnight(quiet.endsAt);
      final told = await api.read();
      expect(told.quiets, [quiet]);
      expect(told.offers.map((o) => o.id), [other]);
    });

    test('again, at once or an hour later, answers with the same quiet and '
        'stores nothing', () async {
      final offer = await offered();
      final first = await api.accept(offer);
      expect(first.applied, isTrue, reason: '$first');

      var before = await stored();
      final second = await api.accept(offer);
      expect(second.applied, isTrue, reason: '$second');
      expect(second.quiet, first.quiet);
      expect(await stored(), before);

      await app.pass(const Duration(hours: 1));
      before = await stored();
      final later = await api.accept(offer);
      expect(later.applied, isTrue, reason: '$later');
      expect([later.quiet], (await api.read()).quiets);
      await expectFortnight(later.quiet!.endsAt);
      expect(await stored(), before);
    });

    test("again from the viewer's second session answers with the same quiet "
        'and stores nothing', () async {
      final offer = await offered();
      final phone = await app.app.signIn(quietViewer);
      final laptop = await app.app.signIn(quietViewer);
      expect(laptop, isNot(phone));
      final first = await api.callIn(phone, QuietWire.accept, offer);
      expect(first.applied, isTrue, reason: '$first');
      expect(first.quiet, isNotNull);
      final before = await stored();

      final second = await api.callIn(laptop, QuietWire.accept, offer);

      expect(second.applied, isTrue, reason: '$second');
      expect(second.quiet, first.quiet);
      expect(await stored(), before);
      final read = await api.callIn(laptop, QuietWire.read);
      expect(
        read.body,
        (await api.callIn(phone, QuietWire.read)).body,
        reason: 'both sessions read the same',
      );
      expect((await api.read()).quiets, [first.quiet]);
    });
  });

  group('Declining an offer', () {
    test("closes that sender's questions of both kinds and nobody else's, "
        'quiets nothing, and they are not asked again', () async {
      final requests = await offered();
      await offered(kind: kindPost);
      final other = await offered(sender: quietSecondSender);

      final answer = await api.decline(requests);

      expect(answer.applied, isTrue, reason: '$answer');
      var told = await api.read();
      expect(told.offers.map((o) => o.id), [other]);
      expect(told.quiets, isEmpty);

      await miss(times: 4);
      await miss(times: 4, kind: kindPost);
      told = await api.read();
      expect(told.offers.map((o) => o.id), [other]);
      expect(told.quiets, isEmpty);
    });

    test('again stores nothing and is no internal error', () async {
      final offer = await offered();
      expect((await api.decline(offer)).applied, isTrue);
      final before = await stored();

      final again = await api.decline(offer);

      expect(again.failed, isFalse, reason: '$again');
      expect(await stored(), before);
    });
  });

  group('An offer that is', () {
    final outdated = <String, Future<String> Function()>{
      'unknown': () async {
        await offered();
        return _unknown;
      },
      'withdrawn because the viewer answered the sender': () async {
        final offer = await offered();
        await app.offerHelp(await app.forward());
        return offer;
      },
      'withdrawn by a manual quiet': () async {
        final offer = await offered();
        await api.quieted(quietSender);
        return offer;
      },
      'answered by switching automatic quiet on': () async {
        final offer = await offered();
        await app.quietAutomatically(enabled: true);
        return offer;
      },
    };
    for (final MapEntry(key: name, value: prepare) in outdated.entries) {
      for (final (verb, call) in [
        ('accepted', QuietWire.accept),
        ('declined', QuietWire.decline),
      ]) {
        test('$name cannot be $verb: the answer says so and nothing '
            'changes', () async {
          final offer = await prepare();
          expect(
            (await api.read()).offers.map((o) => o.id),
            isNot(contains(offer)),
          );
          final before = await stored();

          final answer = await api.call(call, quietViewer, offer);

          expect(answer.refused, isTrue, reason: '$answer');
          expect(answer.quiet, isNull);
          expect(await stored(), before);
        });
      }
    }
  });

  group('A quiet by hand', () {
    test('covers Requests and Posts without an end, whatever was sent, and '
        'Undo leaves nothing quiet', () async {
      final change = await api.quieted(quietSender);
      final told = await api.read();
      expect(told.quieted, unorderedEquals(_manual));
      expect(told.quiets.map((q) => q.endsAt), everyElement(isNull));

      final answer = await api.undoManual(change);

      expect(answer.applied, isTrue, reason: '$answer');
      expect((await api.read()).quiets, isEmpty);
    });

    final earlier = <String, Future<void> Function({int kind, String sender})>{
      'an automatic quiet': quietAutomatically,
      'an accepted offer': quietByOffer,
    };
    for (final MapEntry(key: name, value: begin) in earlier.entries) {
      test('over $name: Undo brings that back with its kind, reason and '
          'end', () async {
        await begin(kind: kindPost);
        await app.passDays(3);
        final before = await api.read();
        expect(before.quiets, hasLength(1));
        final change = await api.quieted(quietSender);
        expect((await api.read()).quieted, unorderedEquals(_manual));
        await app.passDays(2);

        final answer = await api.undoManual(change);

        expect(answer.applied, isTrue, reason: '$answer');
        final after = (await api.read()).quiets.single;
        expect(after.sender, quietSender);
        expect(after.kind, kindPost);
        expect(after.source, before.quiets.single.source);
        expect(
          after.endsAt,
          before.quiets.single.endsAt!.subtract(const Duration(days: 2)),
          reason: 'the end did not move while two days passed',
        );
      });

      for (final swept in [false, true]) {
        test('over $name whose 14 days have passed since: Undo brings nothing '
            'back (${swept ? 'after' : 'before'} the scheduled '
            'clean-up)', () async {
          await begin();
          final change = await api.quieted(quietSender);
          await app.pass(_fortnight, itemsStayNew: true);
          if (swept) await app.runScheduledWork();
          expect((await api.read()).quieted, unorderedEquals(_manual));

          final answer = await api.undoManual(change);

          expect(answer.applied, isTrue, reason: '$answer');
          var told = await api.read();
          expect(told.quiets, isEmpty);
          expect(told.offers, isEmpty);
          await app.runScheduledWork();
          told = await api.read();
          expect(told.quiets, isEmpty);
          expect(told.offers, isEmpty);
        });
      }
    }

    test('undone twice answers the second time that nothing was undone and '
        'stores nothing', () async {
      await quietByOffer();
      final change = await api.quieted(quietSender);
      expect((await api.undoManual(change)).applied, isTrue);
      final before = await stored();

      final again = await api.undoManual(change);

      expect(again.refused, isTrue, reason: '$again');
      expect(await stored(), before);
    });

    test('repeated: undoing the repetition keeps the first quiet, which its '
        'own Undo still ends', () async {
      final first = await api.quieted(quietSender);
      final before = await api.read();
      final second = await api.quietManually(quietSender);
      expect(second.failed, isFalse, reason: '$second');

      if (second.changeId case final change?) {
        final undone = await api.undoManual(change);
        expect(undone.failed, isFalse, reason: '$undone');
      }
      expect(await api.read(), before);
      expect((await api.read()).quieted, unorderedEquals(_manual));

      final undone = await api.undoManual(first);
      expect(undone.applied, isTrue, reason: '$undone');
      expect((await api.read()).quiets, isEmpty);
    });

    test('ended and begun anew in another session is not ended by the Undo of '
        'the first', () async {
      final first = await api.quieted(quietSender);
      expect((await api.showAsUsual(quietSender)).applied, isTrue);
      final second = await api.quieted(quietSender);
      expect(second, isNot(first));
      final before = await stored();

      final answer = await api.undoManual(first);

      expect(answer.refused, isTrue, reason: '$answer');
      expect(await stored(), before);
      expect((await api.read()).quieted, unorderedEquals(_manual));
      expect((await api.undoManual(second)).applied, isTrue);
    });
  });

  group('Show as usual', () {
    final quiets = <String, Future<void> Function()>{
      'a manual quiet, with nothing ever received': () =>
          api.quieted(quietSender),
      'accepted quiets of both kinds': () async {
        await quietByOffer();
        await quietByOffer(kind: kindPost);
      },
      'automatic quiets of both kinds': () async {
        await quietAutomatically();
        await quietAutomatically(kind: kindPost);
      },
      'a manual quiet together with the accepted one under it': () async {
        await quietByOffer();
        await api.quieted(quietSender);
      },
      'a manual quiet together with the automatic one under it': () async {
        await quietAutomatically();
        await api.quieted(quietSender);
      },
    };
    for (final MapEntry(key: name, value: begin) in quiets.entries) {
      test("ends $name and keeps another sender's", () async {
        await api.quieted(quietSecondSender);
        final others = await api.read();
        await begin();
        expect(
          {for (final q in (await api.read()).quiets) q.sender},
          {quietSender, quietSecondSender},
        );

        final answer = await api.showAsUsual(quietSender);

        expect(answer.applied, isTrue, reason: '$answer');
        expect(await api.read(), others);
      });
    }

    test('succeeds for a viewer who has neither offers nor quiets, and leaves '
        'it so', () async {
      final before = await api.read();
      expect(before.offers, isEmpty);
      expect(before.quiets, isEmpty);

      final answer = await api.showAsUsual(quietSender);

      expect(answer.applied, isTrue, reason: '$answer');
      expect(await api.read(), before);
    });

    test('for a sender who is not quiet succeeds and changes neither offers '
        'nor quiets', () async {
      await offered();
      await api.quieted(quietSecondSender);
      final before = await api.read();

      final answer = await api.showAsUsual(quietSender);

      expect(answer.applied, isTrue, reason: '$answer');
      expect(await api.read(), before);
    });
  });

  group('The viewer is always the signed-in person:', () {
    for (final call in QuietWire.all) {
      test('${call.operation} takes nothing but its own subject and is '
          'refused without a session', () async {
        expect(
          await api.arguments(call),
          {?call.argument},
          reason: 'no argument may name whose quiets they are',
        );
        final offer = await offered();
        final change = await api.quieted(quietSecondSender);
        final before = await stored();

        final answer = await api.call(call, null, switch (call.argument) {
          null => null,
          _ when call == QuietWire.undoManual => change,
          _ when call.argument == QuietWire.accept.argument => offer,
          _ => quietSender,
        });

        final anonymous = QuietAnswer(
          await app.app.post(null, '{ noisyWallEnabled }'),
          call,
        );
        expect(anonymous.errorCode, isNotNull);
        expect(answer.errorCode, anonymous.errorCode, reason: '$answer');
        expect(await stored(), before);
      });
    }

    for (final (name, other) in [
      ('the sender', quietSender),
      ('the author', quietAuthor),
      ('a stranger', quietStranger),
    ]) {
      test('$name reads nothing of the viewer and gets for their offer, '
          'change and senders the answer for unknown ones', () async {
        final offer = await offered();
        await quietByOffer(sender: quietSecondSender);
        final change = await api.quieted(quietHelper);
        final mine = await api.read();
        expect(mine.offers, hasLength(1));
        expect(mine.quiets, hasLength(3));
        final before = await stored();

        final theirs = await api.read(other);
        expect(theirs.offers, isEmpty);
        expect(theirs.quiets, isEmpty);
        for (final (call, id) in [
          (QuietWire.accept, offer),
          (QuietWire.decline, offer),
          (QuietWire.undoManual, change),
        ]) {
          final answer = await api.call(call, other, id);
          expect(answer.refused, isTrue, reason: '$answer');
          expect(
            answer.body,
            (await api.call(call, other, _unknown)).body,
            reason: call.operation,
          );
        }
        final shown = await api.showAsUsual(quietSecondSender, as: other);
        expect(
          shown.body,
          (await api.showAsUsual(quietDecoySender, as: other)).body,
        );

        expect(await stored(), before);
        expect(await api.read(), mine);
      });
    }

    test("a quiet of another person's own is theirs alone", () async {
      await quietByOffer();
      final mine = await api.read();

      final answer = await api.quietManually(quietSender, as: quietStranger);

      expect(answer.failed, isFalse, reason: '$answer');
      expect(await api.read(), mine);
      expect(
        (await api.read(quietStranger)).quieted,
        unorderedEquals(_manual),
      );
      expect(
        (await api.showAsUsual(quietSender)).applied,
        isTrue,
      );
      expect(
        (await api.read(quietStranger)).quieted,
        unorderedEquals(_manual),
      );
    });
  });
}
