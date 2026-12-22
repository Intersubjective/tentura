@Tags(['pg'])
library;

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
}
