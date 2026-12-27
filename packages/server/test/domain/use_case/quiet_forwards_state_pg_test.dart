@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/forward_contact_probe.dart';
import '../../support/quiet_forwards_harness.dart';
import '../../support/quiet_forwards_probe.dart';

const _fortnight = Duration(days: 14);
const _offered = [(quietSender, kindRequest)];

List<(String, int, String)> _quiet(String source, [int kind = kindRequest]) => [
  (quietSender, kind, source),
];
const _manual = [
  (quietSender, kindRequest, QuietSpelling.manual),
  (quietSender, kindPost, QuietSpelling.manual),
];

/// What follows once somebody's forwards go unnoticed: the question whether to
/// deliver them quietly or, with the automatic setting on, a quiet at once; how
/// a quiet ends and what is needed for the next one. Everything runs through
/// the production graph on a real Postgres.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_QUIET_FORWARDS_STATE_TEST_DB',
    defaultNamePrefix: 'tentura_test_quiet_state',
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

  /// Three removals of [sender]'s items in a row.
  Future<void> miss({
    int times = 3,
    int kind = kindRequest,
    String sender = quietSender,
  }) async {
    for (var i = 0; i < times; i++) {
      await app.remove(await app.forward(kind: kind, sender: sender));
    }
  }

  Future<PendingOffer> offered({int kind = kindRequest}) async {
    await miss(kind: kind);
    return (await app.state()).offers.singleWhere((o) => o.kind == kind);
  }

  Future<void> quietByOffer({int kind = kindRequest}) async =>
      app.quiet.accept(quietViewer, (await offered(kind: kind)).id);

  Future<void> quietAutomatically({int kind = kindRequest}) async {
    await app.quietAutomatically(enabled: true);
    await miss(kind: kind);
  }

  /// Both kinds of quiet that end by themselves.
  final ending = <String, Future<void> Function({int kind})>{
    QuietSpelling.automatic: quietAutomatically,
    QuietSpelling.acceptedOffer: quietByOffer,
  };

  group('With automatic quiet off, a reached threshold', () {
    test('asks once; further misses neither repeat nor replace the '
        'question', () async {
      final offer = await offered();
      expect(offer.sender, quietSender);
      expect(offer.kind, kindRequest);
      expect(offer.id, isNotEmpty);
      expect((await app.state()).quiets, isEmpty);

      await miss();
      await app.notForMe(await app.forward());
      expect((await app.state()).offers, [offer]);
    });

    test('asks about each kind and each sender separately', () async {
      await miss();
      await miss(kind: kindPost);
      await miss(sender: quietSecondSender);
      final state = await app.state();
      expect(
        state.offered,
        unorderedEquals([
          (quietSender, kindRequest),
          (quietSender, kindPost),
          (quietSecondSender, kindRequest),
        ]),
      );
      expect({for (final o in state.offers) o.id}, hasLength(3));
    });
  });

  test('with automatic quiet on, a reached threshold quiets at once for '
      'exactly 14 days, without asking', () async {
    await app.quietAutomatically(enabled: true);
    await miss(times: 2);
    expect((await app.state()).quiets, isEmpty);
    await miss(times: 1);

    final state = await app.state();
    expect(state.offers, isEmpty);
    expect(state.quieted, _quiet(QuietSpelling.automatic));
    final quiet = state.quiets.single;
    expect(quiet.endsAt!.difference(quiet.startedAt), _fortnight);
    expect(
      DateTime.now().difference(quiet.startedAt).abs(),
      lessThan(const Duration(minutes: 1)),
    );

    await miss();
    expect(await app.state(), state, reason: 'more misses do not prolong it');
  });

  for (final (name, on) in [('asked about', false), ('quieted', true)]) {
    test("a sender in the viewer's contacts and trusted by them is $name like "
        'anybody else', () async {
      await app.db.execute('''
INSERT INTO public.user_contact (viewer_id, subject_id, contact_name)
VALUES ('$quietViewer', '$quietSender', 'Sam from work')
''');
      await app.db.execute('''
INSERT INTO public.vote_user (subject, object, amount)
VALUES ('$quietViewer', '$quietSender', 1)
''');
      await app.quietAutomatically(enabled: on);
      await miss();
      final state = await app.state();
      expect(state.offered, on ? isEmpty : _offered);
      expect(
        state.quieted,
        on ? _quiet(QuietSpelling.automatic) : isEmpty,
      );
    });
  }

  group('Answering the question', () {
    test('with yes quiets that kind for exactly 14 days; saying it again '
        'changes nothing', () async {
      final offer = await offered();
      await miss(kind: kindPost, times: 2);
      await app.quiet.accept(quietViewer, offer.id);

      final state = await app.state();
      expect(state.offers, isEmpty);
      expect(state.quieted, _quiet(QuietSpelling.acceptedOffer));
      final quiet = state.quiets.single;
      expect(quiet.endsAt!.difference(quiet.startedAt), _fortnight);

      await app.pass(const Duration(hours: 1));
      final later = await app.state();
      await app.quiet.accept(quietViewer, offer.id);
      expect(await app.state(), later);
    });

    test('with no is remembered for that sender in both kinds', () async {
      final requests = await offered();
      final posts = await offered(kind: kindPost);
      await app.quiet.decline(quietViewer, requests.id);

      expect(
        (await app.state()).offers,
        isEmpty,
        reason: 'the question about Posts is withdrawn too',
      );
      await QuietForwards.attempt(
        () => app.quiet.accept(quietViewer, posts.id),
      );
      expect((await app.state()).quiets, isEmpty);

      for (final kind in [kindRequest, kindPost]) {
        await app.playAll([1, 4, 4, 4, 5, 5], kind: kind);
      }
      final state = await app.state();
      expect(state.offers, isEmpty);
      expect(state.quiets, isEmpty);

      await miss(sender: quietSecondSender);
      expect((await app.state()).offered, [(quietSecondSender, kindRequest)]);
    });

    test('with no does not stop the automatic setting the viewer turns on '
        'later', () async {
      await app.quiet.decline(quietViewer, (await offered()).id);
      await app.quietAutomatically(enabled: true);
      expect((await app.state()).quiets, isEmpty);

      await app.playAll([1, 4, 4, 4]);

      final state = await app.state();
      expect(state.quieted, _quiet(QuietSpelling.automatic));
      expect(state.offers, isEmpty);
    });

    final settled = <String, Future<void> Function(PendingOffer)>{
      'accepted': (offer) => app.quiet.accept(quietViewer, offer.id),
      'declined': (offer) => app.quiet.decline(quietViewer, offer.id),
      'withdrawn by an answer': (_) async => app.offerHelp(await app.forward()),
      'withdrawn by a manual quiet': (_) async =>
          app.quiet.quietManually(quietViewer, quietSender),
    };
    for (final MapEntry(key: name, value: settle) in settled.entries) {
      test('that is already $name changes nothing', () async {
        final offer = await offered();
        await settle(offer);
        expect((await app.state()).offers, isEmpty);
        final before = await storedQuietForwards(app.db);

        await QuietForwards.attempt(
          () => app.quiet.accept(quietViewer, offer.id),
        );
        expect(await storedQuietForwards(app.db), before);
        await QuietForwards.attempt(
          () => app.quiet.decline(quietViewer, offer.id),
        );
        expect(await storedQuietForwards(app.db), before);
      });
    }

    for (final other in [quietSender, quietAuthor, quietStranger]) {
      test('is refused to $other, who cannot read it either', () async {
        final offer = await offered();
        final before = await storedQuietForwards(app.db);

        final reading = await app.state(other);
        expect(reading.offers, isEmpty);
        expect(reading.quiets, isEmpty);
        await QuietForwards.attempt(() => app.quiet.accept(other, offer.id));
        await QuietForwards.attempt(() => app.quiet.decline(other, offer.id));

        expect(await storedQuietForwards(app.db), before);
        expect((await app.state()).offers, [offer]);
      });
    }
  });

  test('a quiet is read by the viewer it belongs to and by nobody '
      'else', () async {
    await quietByOffer();
    expect((await app.state()).quiets, hasLength(1));
    for (final other in [quietSender, quietAuthor, quietStranger]) {
      final reading = await app.state(other);
      expect(reading.quiets, isEmpty, reason: other);
      expect(reading.offers, isEmpty, reason: other);
    }
  });

  group('After 14 days', () {
    for (final MapEntry(key: source, value: begin) in ending.entries) {
      test('scheduled work ends a quiet ($source) by itself and gives only '
          'the viewer one realtime hint', () async {
        await begin(kind: kindRequest);
        await app.pass(
          _fortnight - const Duration(minutes: 5),
          itemsStayNew: true,
        );
        await app.runScheduledWork();
        expect(
          (await app.state()).quieted,
          _quiet(source),
          reason: 'five minutes are left',
        );
        await app.pass(const Duration(minutes: 5), itemsStayNew: true);
        final outbox = await app.rows('notification_outbox');
        final occurrences = await app.rows('attention_occurrence');
        final hints = await app.listen();
        addTearDown(hints.stop);

        final sent = await hints.during(app.runScheduledWork);

        final state = await app.state();
        expect(state.quiets, isEmpty);
        expect(state.offers, isEmpty);
        expect(sent.map(hintedAccounts), [
          [quietViewer],
        ]);
        expect(await app.rows('notification_outbox'), outbox);
        expect(await app.rows('attention_occurrence'), occurrences);

        expect(await hints.during(app.runScheduledWork), isEmpty);
      });

      for (final (misses, step) in [(3, 4), (2, 5)]) {
        test('of a quiet ($source), what led to it no longer counts: $misses '
            'new contacts that end as $step are needed', () async {
          await begin(kind: kindRequest);
          await app.pass(_fortnight);
          await app.runScheduledWork();
          expect((await app.state()).quiets, isEmpty);

          await app.playAll(List.filled(misses - 1, step));
          var state = await app.state();
          expect(state.quiets, isEmpty);
          expect(state.offers, isEmpty);

          await app.play(step);
          state = await app.state();
          if (source == QuietSpelling.automatic) {
            expect(state.quieted, _quiet(source));
          } else {
            expect(state.offered, _offered);
          }
        });
      }
    }

    test('silence about a forward delivered during the quiet is no miss when '
        'its deadline passes later', () async {
      await quietByOffer();
      final late = [
        for (final days in [4, 3, 2])
          await app.forward(
            at: DateTime.now().add(Duration(days: 14 - days)),
          ),
      ];
      await app.pass(_fortnight);
      await app.runScheduledWork();
      await app.passDays(1);
      for (final item in late) {
        await app.db.execute('''
INSERT INTO public.beacon_field_seen (user_id, beacon_id)
VALUES ('$quietViewer', '${item.beacon}')
''');
        await app.pass(const Duration(minutes: 5));
        await app.setDeadline(
          item.edge,
          DateTime.now().subtract(const Duration(minutes: 1)),
        );
      }
      await app.sweep();
      for (final item in late) {
        expect(await app.outcome(item), outcomeOpenedSilent);
      }
      expect((await app.state()).offers, isEmpty);
    });
  });

  group('A manual quiet', () {
    test('covers Requests and Posts, has no end and withdraws the questions '
        'about that sender', () async {
      await miss();
      await miss(kind: kindPost);
      await miss(sender: quietSecondSender);

      await app.quiet.quietManually(quietViewer, quietSender);

      final state = await app.state();
      expect(state.quieted, unorderedEquals(_manual));
      expect(state.quiets.map((q) => q.endsAt), everyElement(isNull));
      expect(state.offered, [(quietSecondSender, kindRequest)]);
    });

    test('outlives 14 days and every scheduled run, without a hint', () async {
      await app.quiet.quietManually(quietViewer, quietSender);
      await app.runScheduledWork();
      await app.pass(const Duration(days: 15), itemsStayNew: true);
      final before = await app.state();
      expect(before.quieted, unorderedEquals(_manual));
      final hints = await app.listen();
      addTearDown(hints.stop);

      expect(await hints.during(app.runScheduledWork), isEmpty);

      expect(await app.state(), before);
    });

    test('is not ended by any answer', () async {
      await app.quiet.quietManually(quietViewer, quietSender);
      final before = await app.state();
      expect(before.quieted, unorderedEquals(_manual));

      await app.offerHelp(await app.forward());
      await app.forwardOn(await app.forward());
      await app.cantHelp(await app.forward());
      await app.writeInPost(await app.forward(kind: kindPost));
      await app.reactInPost(await app.forward(kind: kindPost));

      expect(await app.state(), before);
    });

    test('does not cover another sender', () async {
      await app.quiet.quietManually(quietViewer, quietSender);
      await miss(sender: quietSecondSender);
      expect((await app.state()).offered, [(quietSecondSender, kindRequest)]);
    });

    test('taken back leaves nothing when nothing was quiet before', () async {
      final change = await app.quiet.quietManually(quietViewer, quietSender);
      await app.quiet.undoManual(quietViewer, change);
      expect((await app.state()).quiets, isEmpty);
    });

    for (final MapEntry(key: source, value: begin) in ending.entries) {
      test('taken back brings back the quiet it replaced ($source) with its '
          'end', () async {
        await begin(kind: kindRequest);
        final before = await app.state();
        expect(before.quieted, _quiet(source));
        final change = await app.quiet.quietManually(quietViewer, quietSender);
        expect((await app.state()).quieted, unorderedEquals(_manual));

        await app.quiet.undoManual(quietViewer, change);

        expect(await app.state(), before);
      });
    }

    test('taken back by somebody else stays', () async {
      final change = await app.quiet.quietManually(quietViewer, quietSender);
      final before = await storedQuietForwards(app.db);
      await QuietForwards.attempt(
        () => app.quiet.undoManual(quietSender, change),
      );
      expect(await storedQuietForwards(app.db), before);
      expect((await app.state()).quieted, unorderedEquals(_manual));
    });
  });

  group('A quiet that ends by itself', () {
    final answers = <String, (int, Future<void> Function(Forwarded))>{
      'offering help': (kindRequest, (item) => app.offerHelp(item)),
      'forwarding a Request on': (kindRequest, (item) => app.forwardOn(item)),
      'forwarding a Post on': (kindPost, (item) => app.forwardOn(item)),
      'the first message in a Post': (
        kindPost,
        (item) => app.writeInPost(item),
      ),
      'the first reaction in a Post': (
        kindPost,
        (item) => app.reactInPost(item),
      ),
    };
    for (final MapEntry(key: source, value: begin) in ending.entries) {
      for (final MapEntry(key: name, value: (kind, answer))
          in answers.entries) {
        test('($source) ends early by $name, even about an item that came '
            'before it, and the other kind stays quiet', () async {
          final other = kind == kindPost ? kindRequest : kindPost;
          final earlier = await app.forward(kind: kind);
          await begin(kind: kind);
          await begin(kind: other);
          expect(
            (await app.state()).quieted,
            unorderedEquals([
              ..._quiet(source, kind),
              ..._quiet(source, other),
            ]),
          );

          await answer(earlier);

          final state = await app.state();
          expect(state.quieted, _quiet(source, other));
          expect(state.offers, isEmpty, reason: 'counting starts from zero');
          await miss(kind: kind, times: 2);
          expect((await app.state()).quieted, _quiet(source, other));
          expect((await app.state()).offers, isEmpty);
        });
      }

      test("($source) is ended neither by «Can't help» nor by opening an "
          'item', () async {
        final earlier = await app.forward();
        final post = await app.forward(kind: kindPost);
        await begin(kind: kindRequest);
        await begin(kind: kindPost);
        final before = await app.state();
        expect(before.quiets, hasLength(2));

        await app.open(earlier);
        await app.open(post);
        expect(await app.state(), before);

        await app.cantHelp(earlier);
        await app.cantHelp(await app.forward());
        expect(await app.state(), before);
      });
    }
  });

  group('«Show as usual»', () {
    final quiets = <String, (Future<void> Function(), List<int>)>{
      'a manual quiet': (
        () async => app.quiet.quietManually(quietViewer, quietSender),
        [kindRequest, kindPost],
      ),
      'accepted quiets of both kinds': (
        () async {
          await quietByOffer();
          await quietByOffer(kind: kindPost);
        },
        [kindRequest, kindPost],
      ),
      'an automatic quiet': (
        () async {
          await quietAutomatically();
          await app.quietAutomatically(enabled: false);
        },
        [kindRequest],
      ),
    };
    for (final MapEntry(key: name, value: (begin, kinds)) in quiets.entries) {
      for (final (misses, step) in [(3, 4), (2, 5)]) {
        test('ends $name; then $misses new contacts that end as $step are '
            'needed', () async {
          await begin();
          expect(
            {for (final q in (await app.state()).quiets) q.kind},
            kinds.toSet(),
          );
          await app.quiet.showAsUsual(quietViewer, quietSender);
          await app.passDays(1);
          expect((await app.state()).quiets, isEmpty);

          for (final kind in kinds) {
            await app.playAll(List.filled(misses - 1, step), kind: kind);
          }
          final state = await app.state();
          expect(state.offers, isEmpty);
          expect(state.quiets, isEmpty);
          for (final kind in kinds) {
            await app.play(step, kind: kind);
          }
          expect(
            (await app.state()).offered,
            unorderedEquals([for (final kind in kinds) (quietSender, kind)]),
          );
        });
      }
    }

    test('discards misses gathered during a manual quiet and before '
        'it', () async {
      await miss(times: 2);
      await app.quiet.quietManually(quietViewer, quietSender);
      await miss(times: 2);
      await app.quiet.showAsUsual(quietViewer, quietSender);
      await miss(times: 1);
      final state = await app.state();
      expect(state.quiets, isEmpty);
      expect(state.offers, isEmpty);
    });

    test('for one sender leaves another quiet, and another viewer cannot '
        'say it', () async {
      await app.quiet.quietManually(quietViewer, quietSender);
      await app.quiet.quietManually(quietViewer, quietSecondSender);
      await QuietForwards.attempt(
        () => app.quiet.showAsUsual(quietSender, quietSecondSender),
      );
      expect((await app.state()).quiets, hasLength(4));

      await app.quiet.showAsUsual(quietViewer, quietSender);

      expect(
        {for (final q in (await app.state()).quiets) q.sender},
        {quietSecondSender},
      );
    });
  });
}
