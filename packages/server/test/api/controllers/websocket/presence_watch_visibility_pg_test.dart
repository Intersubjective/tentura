@Tags(['pg'])
library;

import 'dart:async';

import 'package:test/test.dart';

import '../../../support/disposable_pg_target.dart';
import '../../../support/presence_pg_fixture.dart';
import 'presence_watch_socket.dart';

Future<void> main() async {
  final pg = PresencePgFixture('presence_watch_visibility');
  final skip = await pgSkipReason(pg.target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }
  setUpAll(pg.start);
  final friend = peerId(1);
  final chat = peerId(2);
  final indirect = peerId(3);
  final author = peerId(4);
  final other = peerId(5);
  final both = peerId(6);
  final blocked = peerId(7);
  final oneWay = peerId(8);
  final pinned = peerId(9);
  final unknown = peerId(10);
  PresenceEvent online(String id) => (id, 'online', storedSeen);

  Future<void> block(String from, String to) => pg.writer.execute('''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES ('$from', '$to', '$from')
''');

  test(
    'an indirect Field peer sends a stored snapshot and a live transition',
    () async {
      await pg.people([indirect]);
      await pg.visible([indirect]);
      final socket = await watchFromPg(pg);
      final snapshot = await socket.watch([indirect]);
      final live = await socket.goOffline(indirect);
      expect(snapshot, [online(indirect)]);
      expect(live.map((e) => (e.$1, e.$2)), [(indirect, 'offline')]);
    },
  );

  test(
    'active Request bonds and temporary forwards independently grant presence',
    () async {
      final bond = peerId(11);
      final temporary = peerId(12);
      await pg.people([bond, temporary]);
      // Authors are not admitted participant rows. No pair qualifies by chat.
      await pg.writer.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status, kind, is_discoverable, published_at)
VALUES ('Bpresencebond', '$bond', 'Bond', '', 0, 0, false, now()),
       ('Bpresencefrwd', '$temporary', 'Forward', '', 0, 0, false, now())
''');
      await pg.writer.execute('''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, status, room_access)
VALUES ('Bpresencebond', '$viewer', 2, 0, 3)
''');
      await pg.writer.execute('''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
VALUES ('Bpresencefrwd', '$temporary', '$viewer')
''');
      await pg.writer.execute(
        "UPDATE public.user_presence SET status = 2 WHERE user_id = '$temporary'",
      );
      await pg.visible([]);
      final bonds = await pg.writer.execute(
        "SELECT peer_id FROM public.person_bond_peers('$viewer')",
      );
      final forwarded = await pg.writer.execute(
        "SELECT peer_id FROM public.person_temporary_forward_peers('$viewer')",
      );
      expect(bonds.map((r) => r.single), [bond]);
      expect(forwarded.map((r) => r.single), [temporary]);
      final socket = await watchFromPg(pg);
      expect(
        await socket.watch([bond, temporary]),
        unorderedEquals([
          online(bond),
          (temporary, 'offline', storedSeen),
        ]),
      );
    },
  );

  test(
    'friends and chat-only peers remain visible once across overlapping grants and repeated ids',
    () async {
      await pg.people([friend, chat, author, both, other]);
      await pg.friends([friend, both]);
      await pg.chat([chat, both], author: author);
      await pg.visible([both]);
      final bonds = await pg.writer.execute(
        "SELECT peer_id FROM public.person_bond_peers('$viewer')",
      );
      expect(bonds, isEmpty);
      final socket = await watchFromPg(pg);
      expect(
        await socket.watch([friend, chat, both, other, both, viewer]),
        unorderedEquals([online(friend), online(chat), online(both)]),
      );
    },
  );

  for (final outgoing in [true, false]) {
    test(
      '${outgoing ? 'Blocking a peer' : 'Being blocked'} revokes friend, chat and Field watches on resubscription',
      () async {
        final ids = [friend, chat, indirect];
        await pg.people([...ids, author]);
        await pg.friends([friend]);
        await pg.chat([chat], author: author);
        await pg.visible([indirect]);
        final socket = await watchFromPg(pg);
        final before = await socket.watch(ids);
        for (final id in ids) {
          await block(outgoing ? viewer : id, outgoing ? id : viewer);
        }
        // Even if the visible-set input still includes the blocked peer,
        // the block must override it, just as it overrides both older grants.
        await pg.visible([indirect]);
        final after = await socket.watch(ids);
        final fresh = await watchFromPg(pg);
        final initial = await fresh.watch(ids);
        final live = [for (final id in ids) ...await socket.goOffline(id)];
        expect(after, isEmpty);
        expect(initial, isEmpty);
        expect(live, isEmpty);
        expect(fresh.takeEvents(), isEmpty);
        expect(before, unorderedEquals(ids.map(online)));
      },
    );
  }

  for (final outgoing in [true, false]) {
    test(
      '${outgoing ? 'Blocking a peer' : 'Being blocked'} ends an existing watch without a resubscription',
      () async {
        final ids = [friend, indirect, other];
        await pg.people(ids);
        await pg.friends([friend, other]);
        await pg.visible([indirect]);
        final socket = await watchFromPg(pg);
        expect(await socket.watch(ids), unorderedEquals(ids.map(online)));
        for (final id in [friend, indirect]) {
          await block(outgoing ? viewer : id, outgoing ? id : viewer);
        }
        expect(await socket.goOffline(friend), isEmpty);
        await socket.worker.recoverLocalPresence();
        expect(socket.takeEvents(), [online(other)]);
        expect(await socket.goOffline(indirect), isEmpty);
        expect((await socket.goOffline(other)).map((e) => (e.$1, e.$2)), [
          (other, 'offline'),
        ]);
      },
    );
  }

  test(
    'snapshot and live events agree with the database presence hiding policy',
    () async {
      final ids = [friend, blocked, other, indirect];
      await pg.people(ids);
      await pg.friends([friend, blocked, other]);
      await block(viewer, blocked);
      await block(other, viewer);
      await pg.visible([indirect]);
      final rows = await pg.writer.execute('''
SELECT p.user_id, public.user_presence_hidden_for_viewer(p,
  '{"x-hasura-user-id":"$viewer"}'::json)
FROM public.user_presence p WHERE p.user_id <> '$viewer'
''');
      expect(rows, hasLength(ids.length));
      final allowed = [
        for (final row in rows)
          if (row[1] == false) row[0]! as String,
      ];
      expect(allowed, unorderedEquals([friend, indirect]));
      final socket = await watchFromPg(pg);
      final snapshot = await socket.watch(ids);
      final live = [for (final id in ids) ...await socket.goOffline(id)];
      expect(snapshot, unorderedEquals(allowed.map(online)));
      expect(
        live.map((e) => (e.$1, e.$2)),
        unorderedEquals(allowed.map((id) => (id, 'offline'))),
      );
    },
  );

  test(
    'unknown, invisible, blocked, one-way and pinned-only ids are indistinguishable alone and in mixed watches',
    () async {
      await pg.people([other, blocked, oneWay, pinned, indirect]);
      await pg.friends([blocked]);
      await block(blocked, viewer);
      await pg.writer.execute(
        "INSERT INTO public.vote_user (subject, object, amount) VALUES ('$viewer', '$oneWay', 1)",
      );
      await pg.writer.executeWithOwnerScopes(
        [viewer],
        "INSERT INTO public.constellation_anchor_cursor (viewer_id) VALUES ('$viewer') ON CONFLICT DO NOTHING",
      );
      await pg.writer.executeWithOwnerScopes(
        [viewer],
        '''
INSERT INTO public.constellation_anchor (id, viewer_id, person_id, x_units, y_units,
  coordinate_space_version, revision, placed_at)
VALUES ('CApresencepin', '$viewer', '$pinned', 1, 1, 1, 0, now())
''',
      );
      await pg.visible([indirect]);
      final socket = await watchFromPg(pg);
      final probes = [unknown, other, blocked, oneWay, pinned];
      final alone = [
        for (final id in probes) await socket.watch([id]),
      ];
      final mixed = [
        for (final id in probes) await socket.watch([id, indirect]),
      ];
      final live = <PresenceEvent>[];
      for (final id in probes.skip(1)) {
        await socket.watch([id, indirect]);
        live.addAll(await socket.goOffline(id));
      }
      expect(alone, everyElement(isEmpty));
      expect(mixed, everyElement(equals([online(indirect)])));
      expect(live, isEmpty);
    },
  );

  test(
    'a visible peer without stored presence gets unknown at the Unix epoch',
    () async {
      await pg.people([indirect]);
      await pg.writer.execute(
        "DELETE FROM public.user_presence WHERE user_id = '$indirect'",
      );
      await pg.visible([indirect]);
      final socket = await watchFromPg(pg);
      expect(await socket.watch([indirect]), [
        (indirect, 'unknown', DateTime.utc(1970)),
      ]);
    },
  );

  group('Presence delivery access', () {
    final peer = peerId(20);
    const forwardId = 'Bpresencefrwd';

    Future<PresenceSocket> subscribe(
      PresenceGrant grant, {
      bool controlFriend = false,
      bool alsoFriends = false,
    }) async {
      await pg.people([peer, friend, author]);
      final friends = [if (controlFriend) friend, if (alsoFriends) peer];
      if (friends.isNotEmpty) await pg.friends(friends);
      await pg.grant(grant, peer, roomAuthor: author);
      final socket = await watchFromPg(pg);
      final ids = [peer, if (controlFriend) friend];
      expect(await socket.watch(ids), unorderedEquals(ids.map(online)));
      return socket;
    }

    Future<void> revoke(PresenceGrant grant) => pg.revoke(grant, peer);

    void expectOffline(List<PresenceEvent> events, String id) {
      expect(events.map((e) => (e.$1, e.$2)), [(id, 'offline')]);
    }

    for (final grant in PresenceGrant.values) {
      test('no offline frame after ${grant.label} ends', () async {
        final socket = await subscribe(grant);
        await revoke(grant);
        expect(await socket.goOffline(peer), isEmpty);
      });

      test(
        'recovery sends only the friend after ${grant.label} ends',
        () async {
          final socket = await subscribe(grant, controlFriend: true);
          await revoke(grant);
          await socket.worker.recoverLocalPresence();
          expect(socket.takeEvents(), [online(friend)]);
        },
      );

      test(
        '${grant.label} alone keeps recovery and live updates until revoked',
        () async {
          final socket = await subscribe(grant);
          await socket.worker.recoverLocalPresence();
          expect(socket.takeEvents(), [online(peer)]);
          expectOffline(await socket.goOffline(peer), peer);
          await revoke(grant);
          await socket.worker.recoverLocalPresence();
          expect(socket.takeEvents(), isEmpty);
        },
      );
    }

    test('leaving the shared room also ends the viewer’s watch', () async {
      final socket = await subscribe(PresenceGrant.room);
      await pg.leaveRoom(viewer);
      expect(await socket.goOffline(peer), isEmpty);
    });

    test(
      'a remaining Request bond keeps updates after friendship ends',
      () async {
        final socket = await subscribe(PresenceGrant.bond, alsoFriends: true);
        await revoke(PresenceGrant.friendship);
        expectOffline(await socket.goOffline(peer), peer);
        await revoke(PresenceGrant.bond);
        await socket.worker.recoverLocalPresence();
        expect(socket.takeEvents(), isEmpty);
      },
    );

    for (final grant in PresenceGrant.values) {
      test(
        'restored ${grant.label} needs a new subscription for snapshot and live events',
        () async {
          final socket = await subscribe(grant);
          await revoke(grant);
          final revoked = await socket.goOffline(peer);
          switch (grant) {
            case PresenceGrant.friendship:
              await pg.friends([peer]);
              await pg.visible([]);
            case PresenceGrant.field:
              await pg.visible([peer]);
            case PresenceGrant.bond:
              // Join a new active Request rather than reopening a closed one.
              await pg.bond('Brenewedbond1', peer, [viewer]);
            case PresenceGrant.forward:
              await pg.forward('Brenewedfrwd1', peer);
            case PresenceGrant.room:
              await pg.writer.execute('''
UPDATE public.beacon_participant SET room_access = 3
WHERE beacon_id = 'Bpresencechat' AND user_id = '$peer'
''');
          }
          await pg.restoreOnline(peer);
          await socket.worker.fanOutPresenceLocally(peer);
          final beforeSubscription = socket.takeEvents();
          expect(await socket.watch([peer]), [online(peer)]);
          expectOffline(await socket.goOffline(peer), peer);
          expect(revoked, isEmpty);
          expect(beforeSubscription, isEmpty);
        },
      );
    }

    test('losing a friendship affects only that viewer and peer', () async {
      await pg.people([peer, other, friend]);
      await pg.friends([peer, friend]);
      await pg.friends([peer], viewerId: other);
      await pg.visible([]);
      await pg.visible([], viewerId: other);
      final a = await watchFromPg(pg);
      final b = await a.connectViewer(other);
      expect(
        await a.watch([peer, friend]),
        unorderedEquals([online(peer), online(friend)]),
      );
      expect(await b.watch([peer]), [online(peer)]);

      await revoke(PresenceGrant.friendship);
      await pg.visible([], viewerId: other);
      final forA = await a.goOffline(peer);
      expectOffline(b.takeEvents(), peer);
      expect(forA, isEmpty);
      expectOffline(await a.goOffline(friend), friend);
      expect(b.takeEvents(), isEmpty);
    });

    test(
      'live updates match a new subscription after one-sided trust withdrawals, decline and closure',
      () async {
        final withdrew = peerId(21);
        final withdrawnBy = peerId(22);
        final declined = peerId(23);
        final closed = peerId(24);
        final ids = [friend, chat, withdrew, withdrawnBy, declined, closed];
        await pg.people([...ids, author]);
        await pg.friends([friend, withdrew, withdrawnBy]);
        await pg.chat([chat], author: author);
        await pg.forward(forwardId, declined);
        // The forward trigger normally creates the pending inbox item.
        await pg.writer.execute('''
INSERT INTO public.inbox_item (user_id, beacon_id, status, forward_count, latest_forward_at)
VALUES ('$viewer', '$forwardId', 0, 1, now())
ON CONFLICT (user_id, beacon_id) DO NOTHING
''');
        const closedId = 'Bpresenceends';
        await pg.forward(closedId, closed);
        await pg.visible([]);
        final socket = await watchFromPg(pg);
        expect(await socket.watch(ids), unorderedEquals(ids.map(online)));

        await pg.writer.execute('''
DELETE FROM public.vote_user WHERE (subject = '$viewer' AND object = '$withdrew')
                               OR (subject = '$withdrawnBy' AND object = '$viewer')
''');
        await pg.visible([]);
        final decision = await pg.writer.execute('''
UPDATE public.inbox_item SET status = 2
WHERE user_id = '$viewer' AND beacon_id = '$forwardId' AND status = 0
''');
        expect(decision.affectedRows, 1, reason: 'Decline one pending forward');
        await pg.closeRequest(closedId);
        final live = [for (final id in ids) ...await socket.goOffline(id)];
        final snapshot = await socket.watch(ids);
        expect(
          snapshot.map((e) => (e.$1, e.$2)),
          unorderedEquals([
            (friend, 'offline'),
            (chat, 'offline'),
          ]),
        );
        expect(live, unorderedEquals(snapshot));
      },
    );

    for (final holdPresence in [false, true]) {
      final heldQuery = holdPresence ? 'stored presence read' : 'first query';
      test(
        'overlapping deliveries stay ordered when the $heldQuery is held',
        () async {
          await pg.people([peer, other]);
          await pg.friends([peer]);
          await pg.visible([]);
          await pg.visible([peer], viewerId: other);
          final socket = await watchFromPg(pg);
          final former = await socket.connectViewer(other);
          expect(await socket.watch([peer]), [online(peer)]);
          expect(await former.watch([peer]), [online(peer)]);
          await pg.visible([], viewerId: other);

          // Exercise both an in-flight access check and an already-read online
          // row. Neither may let an older status overtake a newer one.
          final held = Completer<void>();
          final release = Completer<void>();
          Future<void> pause() {
            held.complete();
            return release.future;
          }

          void intercept(Future<void> Function() callback) {
            if (holdPresence) {
              pg.sql.afterNextPresenceRead = callback;
            } else {
              pg.sql.afterNextSelect = callback;
            }
          }

          intercept(pause);
          final first = socket.worker.fanOutPresenceLocally(peer);
          late final Future<void> second;
          try {
            await held.future.timeout(const Duration(seconds: 5));
            await pg.writer.execute(
              "UPDATE public.user_presence SET status = 2 WHERE user_id = '$peer'",
            );
            // Prove both calls reached the same read before releasing the
            // older result. Do not require the second frame to be sent yet.
            final secondRead = Completer<void>();
            intercept(() async => secondRead.complete());
            second = socket.worker.fanOutPresenceLocally(peer);
            await secondRead.future.timeout(const Duration(seconds: 5));
            await pumpEventQueue();
          } finally {
            release.complete();
          }
          await Future.wait([first, second]);
          final events = socket.takeAllEvents();
          expect(events, isNotEmpty);
          expect(events.map((e) => e.$1), everyElement(peer));
          final statuses = events.map((e) => e.$2).toList();
          expect(statuses.last, 'offline');
          expect(
            statuses.skipWhile((s) => s != 'offline'),
            everyElement('offline'),
          );
          expect(former.takeAllEvents(), isEmpty);
        },
      );
    }

    test(
      'access loss is silent and costs no SQL before the next delivery',
      () async {
        final socket = await subscribe(PresenceGrant.friendship);
        await revoke(PresenceGrant.friendship);
        pg.sql.reset();
        await pumpEventQueue();
        expect(socket.takeEvents(), isEmpty);
        expect(pg.sql.count, 0);
        expect(await socket.goOffline(peer), isEmpty);
      },
    );
  });
}
