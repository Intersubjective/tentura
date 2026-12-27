@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../../../client/test/support/quiet_forwards_contract.dart';
import '../../support/disposable_pg_target.dart';
import '../../support/quiet_forwards_api.dart';
import '../../support/quiet_forwards_harness.dart';
import '../../support/quiet_forwards_probe.dart';

const _fortnight = Duration(days: 14);

/// Saving «quiet automatically» through `setNoisyWallEnabled` is also the
/// viewer's answer to every question still open. It touches nothing they have
/// already decided, nobody else's state, and never half of it.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_QUIET_FORWARDS_PREFERENCE_TEST_DB',
    defaultNamePrefix: 'tentura_test_quiet_pref',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late QuietForwardsHarness app;
  late QuietForwardsApi api;
  late QuietHints hints;

  setUpAll(() async {
    app = await QuietForwardsHarness.start(target);
    api = QuietForwardsApi(app.app);
    hints = await app.listen();
  });
  setUp(() => app.reset());
  tearDownAll(() async {
    await hints.stop();
    await app.stop();
  });

  Future<void> miss({
    int times = 3,
    int kind = kindRequest,
    String sender = quietSender,
    String viewer = quietViewer,
  }) async {
    for (var i = 0; i < times; i++) {
      await app.remove(
        await app.forward(kind: kind, sender: sender, viewer: viewer),
        as: viewer,
      );
    }
  }

  Future<bool> saved(String viewer) async =>
      (await app.app.data(viewer, '{ noisyWallEnabled }'))['noisyWallEnabled']!
          as bool;

  test('switching it on quiets every sender in question for the kind asked '
      'about, for 14 days from the switch, and closes the questions', () async {
    await miss();
    await miss(sender: quietSecondSender, kind: kindPost);
    final offers = (await app.state()).offers;
    expect(offers, hasLength(2));
    await app.passDays(3);
    final before = DateTime.now().toUtc();

    await app.quietAutomatically(enabled: true);

    final state = await app.state();
    expect(state.offers, isEmpty);
    expect(
      state.quieted,
      unorderedEquals(const [
        (quietSender, kindRequest, QuietSpelling.automatic),
        (quietSecondSender, kindPost, QuietSpelling.automatic),
      ]),
    );
    for (final quiet in state.quiets) {
      expect(quiet.endsAt!.difference(quiet.startedAt), _fortnight);
      expect(
        quiet.startedAt.difference(before).abs(),
        lessThan(const Duration(minutes: 1)),
        reason: 'it starts at the switch, not at the question',
      );
    }

    for (final offer in offers) {
      await QuietForwards.attempt(
        () => app.quiet.accept(quietViewer, offer.id),
      );
      await QuietForwards.attempt(
        () => app.quiet.decline(quietViewer, offer.id),
      );
    }
    expect(await app.state(), state);
  });

  test('saving it on again moves no end', () async {
    await miss();
    await app.quietAutomatically(enabled: true);
    await app.passDays(2);
    final before = await app.state();
    expect(before.quiets, hasLength(1));

    await app.quietAutomatically(enabled: true);

    expect(await app.state(), before);
  });

  test('switching it on leaves refused senders and active quiets as they '
      'are', () async {
    await miss();
    await app.quiet.decline(quietViewer, (await app.state()).offers.single.id);
    await miss(sender: quietSecondSender);
    await app.quiet.accept(quietViewer, (await app.state()).offers.single.id);
    await app.quiet.quietManually(quietViewer, quietStranger);
    await app.passDays(2);
    final before = await app.state();
    expect(before.quiets, hasLength(3));

    await app.quietAutomatically(enabled: true);
    expect(await app.state(), before);

    // Still refused: with the setting off again nobody asks.
    await app.quietAutomatically(enabled: false);
    await app.playAll([1, 4, 4, 4]);
    final after = await app.state();
    expect(after.offers, isEmpty);
    expect(after.quiets, hasLength(3));
  });

  test('switching it off keeps active quiets, and the next threshold asks '
      'again', () async {
    await app.quietAutomatically(enabled: true);
    await miss();
    final before = await app.state();
    expect(before.quieted, const [
      (quietSender, kindRequest, QuietSpelling.automatic),
    ]);

    await app.quietAutomatically(enabled: false);
    expect(await app.state(), before);

    await miss(sender: quietSecondSender);
    final state = await app.state();
    expect(state.quiets, before.quiets);
    expect(state.offered, const [(quietSecondSender, kindRequest)]);
  });

  test("one viewer's switch does not touch another's questions", () async {
    await miss();
    await miss(viewer: quietHelper);
    final theirs = await app.state(quietHelper);
    expect(theirs.offers, hasLength(1));

    await app.quietAutomatically(enabled: true);

    expect((await app.state()).quiets, hasLength(1));
    expect(await app.state(quietHelper), theirs);
    expect(await saved(quietHelper), isFalse);
  });

  test('when the quiets cannot be stored the setting is not saved '
      'either', () async {
    await miss();
    await app.quietAutomatically(enabled: false);
    final before = await storedQuietForwards(app.db);
    final setting = await app.rows('user_trust_preference');
    await breakQuietForwards(app.db);

    final answer = await app.app.post(
      quietViewer,
      'mutation { setNoisyWallEnabled(enabled: true) }',
    );

    expect(answer['errors'], isNotNull);
    await repairQuietForwards(app.db);
    expect(await app.rows('user_trust_preference'), setting);
    expect(await saved(quietViewer), isFalse);
    expect(await storedQuietForwards(app.db), before);
    expect((await app.state()).offers, hasLength(1));

    await app.quietAutomatically(enabled: true);
    expect((await app.state()).quiets, hasLength(1));
  });

  /// Checks the hints sent while the viewer's setting was saved.
  void expectViewerOnly(List<Map<String, dynamic>> sent) {
    expect(sent, isNotEmpty, reason: 'nothing tells the viewer to read again');
    expect(
      sent.map((hint) => hint['entity']),
      contains(QuietHintWire.preference),
    );
    for (final hint in sent) {
      expect(hintedAccounts(hint), [quietViewer]);
      expect(hint.keys.toSet().difference(QuietHintWire.fields), isEmpty);
    }
  }

  test("switching it on or off tells the viewer's sessions alone, and one "
      'that reads again gets the new setting, offers and quiets', () async {
    await miss();
    await miss(sender: quietSecondSender, kind: kindPost);

    expectViewerOnly(
      await hints.during(() => app.quietAutomatically(enabled: true)),
    );
    expect(await saved(quietViewer), isTrue);
    final told = await api.read();
    expect(told.offers, isEmpty);
    expect(
      told.quieted,
      unorderedEquals(const [
        (quietSender, kindRequest, QuietWire.automatic),
        (quietSecondSender, kindPost, QuietWire.automatic),
      ]),
    );

    expectViewerOnly(
      await hints.during(() => app.quietAutomatically(enabled: false)),
    );
    expect(await saved(quietViewer), isFalse);
    expect(await api.read(), told);
  });

  test("the hint reaches the viewer's second session and nobody "
      'else', () async {
    await miss();
    final sent = await hints.during(
      () => app.quietAutomatically(enabled: true),
    );
    final sessions = QuietSessions();
    addTearDown(sessions.close);
    final first = await sessions.open(quietViewer);
    final second = await sessions.open(quietViewer);
    final sender = await sessions.open(quietSender);
    for (final hint in sent) {
      await sessions.deliver(hint);
    }
    expect(second(), isNotEmpty);
    expect(second(), first());
    expect(sender(), isEmpty);
  });

  for (final atCommit in [false, true]) {
    test('when switching it on fails '
        '${atCommit ? 'at the commit' : 'while the quiets are stored'}, '
        'nobody is told; the next try that succeeds tells the '
        'viewer', () async {
      await miss();
      await app.quietAutomatically(enabled: false);
      final before = await storedQuietForwards(app.db);
      Future<Map<String, dynamic>> switchOn() => app.app.post(
        quietViewer,
        'mutation { setNoisyWallEnabled(enabled: true) }',
      );

      await breakQuietForwards(app.db, atCommit: atCommit);
      addTearDown(() => repairQuietForwards(app.db));
      expect(
        await hints.during(
          () async => expect((await switchOn())['errors'], isNotNull),
        ),
        isEmpty,
      );
      await repairQuietForwards(app.db);
      expect(await saved(quietViewer), isFalse);
      expect(await storedQuietForwards(app.db), before);

      expectViewerOnly(
        await hints.during(
          () async => expect((await switchOn())['errors'], isNull),
        ),
      );
    });
  }

  test('an offer answered after the switch is no longer open, and the answer '
      'leaves the automatic quiet as it is', () async {
    await miss();
    final offer = (await app.state()).offers.single.id;
    await app.quietAutomatically(enabled: true);
    final before = await storedQuietForwards(app.db);
    final quiet = await api.read();
    expect(quiet.quieted, const [
      (quietSender, kindRequest, QuietWire.automatic),
    ]);

    final accepted = await api.accept(offer);
    expect(accepted.refused, isTrue, reason: '$accepted');
    final declined = await api.decline(offer);
    expect(declined.refused, isTrue, reason: '$declined');

    expect(await storedQuietForwards(app.db), before);
    expect(await api.read(), quiet);
    expect(await saved(quietViewer), isTrue);
  });
}
