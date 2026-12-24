@Tags(['pg', 'mr'])
@Timeout(Duration(minutes: 2))
library;

import 'package:test/test.dart';

import '../support/statement_visibility_fixture.dart';
import 'review_delivery_fixture.dart';

void main() {
  late ReviewDeliveryFixture f;
  setUpAll(() async {
    f = await ReviewDeliveryFixture.provision(scores: true);
  });

  test(
    'a due graph sweep delivers, hides and restores one review without reads or repeated hints',
    () async {
      await f.reset();
      addTearDown(() => f.publishScores(visible: false));
      await f.publishScores(visible: false);
      final r = await f.send();
      expect(await f.jobs(), isEmpty);
      expect(await f.storedCards(), isEmpty);
      await f.drain();
      var now = DateTime.timestamp();
      Future<void> sweep() async {
        now = now.add(const Duration(hours: 6));
        // Restart the actual DI worker to make every pass due, including the
        // unchanged replay. A tick inside a cadence interval proves nothing.
        await f.sweepAt(now);
      }

      await f.publishScores(visible: true);
      expect(await f.jobs(), isEmpty);
      expect(await f.events(), isEmpty);
      await sweep();
      final jobs = await f.jobs();
      expect(
        jobs,
        hasLength(1),
        reason: 'Score-only gain must deliver before the first list read',
      );
      final job = jobs.single;
      expect(job.recipient, b);
      expect(await f.storedCards(), [job.card]);
      await f.expectInvalidation(r);

      Future<void> unchanged({required bool visible}) async {
        await sweep();
        expect(await f.storedCards(), [if (visible) job.card]);
        expect((await f.jobs()).map((j) => j.id), [job.id]);
        expect(await f.events(), isEmpty);
        // The worker also runs the push queue on every pass. Whichever of
        // its two jobs comes first, the alert is out by the second visible
        // pass, and no later pass may add another.
        expect(f.devices.sent, hasLength(1));
        expect(f.devices.emails, 0);
      }

      await unchanged(visible: true);
      await f.publishScores(visible: false);
      expect(await f.events(), isEmpty);
      await sweep();
      await f.expectInvalidation(r, hidden: true);
      expect(await f.storedCards(), isEmpty);
      await unchanged(visible: false);
      await f.publishScores(visible: true);
      await sweep();
      await f.expectInvalidation(r);
      expect(await f.storedCards(), [job.card]);
      expect((await f.jobs()).map((j) => j.id), [job.id]);
      await unchanged(visible: true);
      // Only now consult the user-facing readers, which can reconcile on read.
      expect(await f.card(r), job.card);
      await f.expectUnread();
    },
  );
}
