@Tags(['pg', 'mr'])
@Timeout(Duration(minutes: 2))
library;

import 'package:clock/clock.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/use_case/task_worker_case.dart';

import '../support/statement_visibility_fixture.dart';
import 'review_delivery_fixture.dart';

void main() {
  late ReviewDeliveryFixture f;
  setUpAll(() async {
    f = await ReviewDeliveryFixture.provision(scores: true);
  });

  // Only the shared score graph and its publication stamp change. There is
  // no vote, block or relationship event for a pair handler to consume.
  Future<void> publish({required bool visible}) async {
    const context = kConstellationContext;
    final operation = visible
        ? "mr_put_edge(src, dst, 0.75::double precision, '$context', 0)"
        : "mr_delete_edge(src, dst, '$context'::text)";
    await f.pg.execute('''
SELECT $operation FROM (VALUES ('$a','$b'),('$b','$a')) e(src,dst)
''');
    await f.pg.execute('SELECT mr_sync(5000)');
    await f.pg.execute('SELECT public.mr_bump_publish_epoch()');
    expect(
      await f.people.mutuallyVisiblePeerIds(
        viewerId: b,
        peerIds: [a],
        context: context,
      ),
      visible ? equals({a}) : isEmpty,
      reason: 'Confirm the published graph before exercising the worker',
    );
    expect(await f.pg.execute('SELECT 1 FROM public.vote_user'), isEmpty);
    expect(await f.pg.execute('SELECT 1 FROM public.user_block'), isEmpty);
  }

  test(
    'a due graph sweep delivers, hides and restores one review without reads or repeated hints',
    () async {
      await f.reset();
      addTearDown(() => publish(visible: false));
      await publish(visible: false);
      final r = await f.send();
      expect(await f.jobs(), isEmpty);
      expect(await f.storedCards(), isEmpty);
      await f.drain();
      var now = DateTime.timestamp();
      Future<void> sweep() async {
        now = now.add(const Duration(hours: 6));
        // Restart the actual DI worker to make every pass due, including the
        // unchanged replay. A tick inside a cadence interval proves nothing.
        await withClock(Clock.fixed(now), () async {
          final worker = await getIt.getAsync<TaskWorkerCase>();
          await worker.tick();
          await getIt.resetLazySingleton<TaskWorkerCase>();
        });
      }

      await publish(visible: true);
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
      await publish(visible: false);
      expect(await f.events(), isEmpty);
      await sweep();
      await f.expectInvalidation(r, hidden: true);
      expect(await f.storedCards(), isEmpty);
      await unchanged(visible: false);
      await publish(visible: true);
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
