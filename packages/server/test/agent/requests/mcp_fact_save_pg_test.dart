@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_fact_copy_save_fixture.dart';

Future<void> main() => lifecycleTests('fact_save', (fixture) {
  test(
    'saving and dropping a pointer updates both lists and the app card flag',
    () async {
      final room = await FactRoom.create(fixture().api);
      final fact = await room.pin('Meeting address');
      final caller = await FactSession.open(room);
      final who = caller.who;
      Future<void> check({required bool saved}) async {
        final expected = [if (saved) fact];
        expect((await who.saved()).map((r) => r['factCardId']), expected);
        expect((await who.appSaved()).map((r) => r['factCardId']), expected);
        final card = jsonRows(
          await who.graph(
            'BeaconFactCardList',
            'BeaconFactCardList(beaconId:"${room.id}") { id savedByMe }',
          ),
        ).single;
        expect(card, {'id': fact, 'savedByMe': saved});
      }

      expectApplied(await who.unsave(fact, 'never-saved'));
      await check(saved: false);
      final saved = await caller.apply(saveFact, {'fact_id': fact});
      expect(saved['fact_id'], fact);
      await check(saved: true);
      expectApplied(await who.unsave(fact, 'drop-pointer'));
      await check(saved: false);
    },
  );

  test('dropping a malformed ID is refused alike on every retry', () async {
    final room = await FactRoom.create(fixture().api);
    final who = await FactSession.open(room).then((s) => s.who);
    for (var i = 0; i < 2; i++) {
      expectMcpRefusal(
        await who.unsave('missing', 'drop-missing'),
        'request_unavailable',
      );
    }
  });

  test(
    'app saves and unsaves are visible on the next read-only MCP request',
    () async {
      final room = await FactRoom.create(fixture().api);
      final fact = await room.pin('Garden directions');
      final who = await factReader(room.api, room.author);
      await who.appSave(room.id, fact);
      expect((await who.saved()).single['factCardId'], fact);
      await who.appUnsave(fact);
      expect(await who.saved(), isEmpty);
    },
  );

  test(
    'saving hidden, removed, mismatched and unknown Facts gives the same opaque refusal',
    () async {
      final room = await FactRoom.create(fixture().api);
      final caller = await FactSession.open(
        room,
        asUser: await room.invite(member: false),
      );
      final hidden = await room.pin('Secret address', visibility: 1);
      final removed = await room.pin('Withdrawn address');
      await room.remove(removed);
      final other = await FactRoom.create(room.api, owner: caller.who.id);
      final foreign = await other.pin('Foreign address');
      final ids = [hidden, removed, foreign, missingFact(hidden)];
      final before = await caller.who.rows('user_saved_fact');
      final replies = [
        for (final id in ids) await caller.attempt(saveFact, {'fact_id': id}),
      ];
      for (final reply in replies) {
        expectUnavailable(reply, [...ids, room.id, other.id, 'address']);
        expect(reply.bodyBytes, replies.first.bodyBytes);
      }
      expect(await caller.who.rows('user_saved_fact'), before);
    },
  );
});
