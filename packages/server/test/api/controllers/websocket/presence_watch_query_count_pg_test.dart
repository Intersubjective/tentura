@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../../support/disposable_pg_target.dart';
import '../../../support/presence_pg_fixture.dart';
import 'presence_watch_socket.dart';

Future<void> main() async {
  final pg = PresencePgFixture('presence_watch_count');
  final skip = await pgSkipReason(pg.target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }
  setUpAll(pg.start);

  test(
    'one and 200 mixed peers cost the same SQL statements and one presence read per snapshot',
    () async {
      final ids = List.generate(200, peerId);
      final author = peerId(201);
      await pg.people([...ids, author]);
      await pg.friends(ids.sublist(0, 70));
      await pg.chat(ids.sublist(70, 140), author: author);
      await pg.visible(ids.sublist(140));
      final socket = await watchFromPg(pg);
      pg.sql.reset();
      expect(await socket.watch([ids.first]), [
        (ids.first, 'online', storedSeen),
      ]);
      final single = pg.sql.count;
      expect(pg.sql.presenceReads, 1);
      pg.sql.reset();
      final indirect = await socket.watch([ids.last]);
      final indirectCount = pg.sql.count;
      final indirectReads = pg.sql.presenceReads;
      pg.sql.reset();
      final snapshot = await socket.watch(ids);
      expect(
        pg.sql.count,
        single,
        reason: 'SQL cost must not scale with the watch list',
      );
      expect(pg.sql.presenceReads, 1);
      expect(indirect, [(ids.last, 'online', storedSeen)]);
      expect(
        indirectCount,
        single,
        reason: 'a Field grant must cost the same as a friend grant',
      );
      expect(indirectReads, 1);
      expect(
        snapshot,
        unorderedEquals(ids.map((id) => (id, 'online', storedSeen))),
      );
    },
  );

  group('Presence delivery access', () {
    final peer = peerId(50);
    final author = peerId(51);
    final others = List.generate(49, peerId);
    final online = (peer, 'online', storedSeen);

    Future<List<PresenceSocket>> watchOnOneWorker(
      List<String> additional,
    ) async {
      final first = await watchFromPg(pg);
      final sockets = [
        first,
        for (final id in additional) await first.connectViewer(id),
      ];
      for (final socket in sockets) {
        expect(await socket.watch([peer]), [online]);
      }
      return sockets;
    }

    for (final recovery in [false, true]) {
      final delivery = recovery ? 'recovery' : 'offline transition';

      Future<({int count, List<List<PresenceEvent>> frames})> measure(
        List<PresenceSocket> sockets,
      ) async {
        final first = sockets.first;
        pg.sql.reset();
        final List<PresenceEvent> events;
        if (recovery) {
          await first.worker.recoverLocalPresence();
          events = first.takeEvents();
        } else {
          events = await first.goOffline(peer);
        }
        final count = pg.sql.count;
        final frames = [
          events,
          for (final socket in sockets.skip(1)) socket.takeEvents(),
        ];
        if (!recovery) await pg.restoreOnline(peer);
        return (count: count, frames: frames);
      }

      void expectDelivery(List<PresenceEvent> events) {
        if (recovery) {
          expect(events, [online]);
        } else {
          expect(events.map((e) => (e.$1, e.$2)), [(peer, 'offline')]);
        }
      }

      for (final grant in PresenceGrant.values) {
        test(
          '$delivery checks ${grant.label} at equal SQL cost for one and 50 viewers',
          () async {
            await pg.people([peer, author, ...others]);
            await pg.grant(grant, peer, roomAuthor: author, others: others);
            // Isolate the two batch sizes on separate workers so the very same
            // grant change can be measured with both sets of watches intact.
            final one = await watchOnOneWorker([]);
            final fifty = await watchOnOneWorker(others);
            final single = await measure(one);
            final batch = await measure(fifty);
            expect(
              batch.count,
              single.count,
              reason: 'SQL grew with active viewers',
            );
            for (final events in [...single.frames, ...batch.frames]) {
              expectDelivery(events);
            }

            await pg.revoke(grant, peer, others: others);
            final lostSingle = await measure(one);
            final lostBatch = await measure(fifty);
            expect(
              lostBatch.count,
              lostSingle.count,
              reason: 'SQL grew with revoked viewers',
            );
            expect(
              [...lostSingle.frames, ...lostBatch.frames],
              everyElement(isEmpty),
              reason:
                  'The measured check must enforce removal of ${grant.label}',
            );
          },
        );
      }

      test(
        '$delivery skips just the revoked viewer in small and large batches',
        () async {
          await pg.people([peer, ...others]);
          await pg.grant(
            PresenceGrant.field,
            peer,
            roomAuthor: author,
            others: others,
          );
          final two = await watchOnOneWorker([others.first]);
          final fifty = await watchOnOneWorker(others);
          await pg.visible([]);
          final small = await measure(two);
          final large = await measure(fifty);
          expect(
            large.count,
            small.count,
            reason: 'SQL grew with remaining viewers',
          );
          for (final result in [small, large]) {
            for (final events in result.frames.skip(1)) {
              expectDelivery(events);
            }
            expect(
              result.frames.first,
              isEmpty,
              reason: 'Revoked viewer received a frame',
            );
          }
        },
      );
    }
  });
}
