@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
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

  setUpAll(() async => app = await QuietForwardsHarness.start(target));
  setUp(() => app.reset());
  tearDownAll(() => app.stop());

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
}
