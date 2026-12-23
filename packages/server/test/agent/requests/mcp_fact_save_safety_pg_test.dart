@Tags(['pg', 'repo-files', 'multi-connection'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'mcp_fact_copy_save_fixture.dart';

Future<void> main() => lifecycleTests('fact_save_safety', (fixture) {
  for (final saving in [true, false]) {
    for (final exhausted in [false, true]) {
      test(
        '${saving ? 'save' : 'unsave'} is private and replayable under all-outward approval with ${exhausted ? 'zero' : 'full'} remaining budget',
        () async {
          final room = await FactRoom.create(fixture().api);
          final fact = await room.pin('Directions', files: true);
          final alternate = await room.pin('Spare directions');
          final caller = await FactSession.open(room, confirmAll: true);
          final who = caller.who;
          final other = await factReader(room.api, room.author);
          await other.appSave(room.id, fact);
          if (!saving) await who.appSave(room.id, fact);
          if (exhausted) await who.exhaustBudget();
          final shared = await caller.effects();
          final boundary = await who.privateBoundary();
          final others = await other.appSaved();
          const key = 'personal-pointer';
          final tool = saving ? saveFact : unsaveFact;
          JsonObject args(String id) => {
            if (saving) 'request_id': room.id,
            'fact_id': id,
            'operation_id': key,
          };
          final first = expectApplied(await who.call(tool, args(fact)));
          expect((await who.appSaved()).map((r) => r['factCardId']), [
            if (saving) fact,
          ]);
          expect(await other.appSaved(), others);
          expect(await caller.effects(), shared);
          expect(await who.privateBoundary(), boundary);
          // Reverse the preference through the app: re-executing the original
          // command, even idempotently, would now be observable.
          if (saving) {
            await who.appUnsave(fact);
          } else {
            await who.appSave(room.id, fact);
          }
          final rows = await who.rows('user_saved_fact');
          expect(expectApplied(await who.call(tool, args(fact))), first);
          expectMcpRefusal(
            await who.call(tool, args(alternate)),
            'operation_id_reused',
          );
          expect(await who.rows('user_saved_fact'), rows);
          expect(await caller.effects(), shared);
          expect(await who.privateBoundary(), boundary);
          expect(await who.usage(), exhausted ? 200 : 0);
        },
      );
    }
  }

  test(
    'concurrent saves of the same Fact both succeed but leave only one pointer',
    () async {
      final room = await FactRoom.create(fixture().api);
      final fact = await room.pin('One route');
      final caller = await FactSession.open(room);
      final results = await Future.wait([
        for (final key in ['one', 'two'])
          caller.attempt(saveFact, {'fact_id': fact}, operation: key),
      ]);
      for (final reply in results) {
        expect(
          expectApplied(reply)['structuredContent'],
          containsPair('fact_id', fact),
        );
      }
      expect((await caller.who.appSaved()).single['factCardId'], fact);
      expect(await caller.who.usage(), 0);
    },
  );

  test(
    'two saves competing for slot 200 admit one winner and allow re-saving it at the cap',
    () async {
      final room = await FactRoom.create(fixture().api);
      final caller = await FactSession.open(room);
      final who = caller.who;
      final ids = [
        await room.pin('First route'),
        await room.pin('Second route'),
      ];
      await room.api.oauth.query(
        '''
INSERT INTO public.user_saved_fact (user_id, fact_card_id)
SELECT @user, 'Fpad' || i FROM generate_series(1,199) i''',
        {'user': who.id},
      );
      expect(await who.appSaved(), hasLength(199));
      final replies = await Future.wait([
        for (final id in ids) caller.attempt(saveFact, {'fact_id': id}),
      ]);
      final winners = <String>[];
      for (final (i, reply) in replies.indexed) {
        if (jsonDecode(reply.body) case {'result': {'isError': true}}) {
          expectMcpRefusal(reply, 'saved_fact_limit_reached');
        } else {
          expect(
            expectApplied(reply)['structuredContent'],
            containsPair('fact_id', ids[i]),
          );
          winners.add(ids[i]);
        }
      }
      expect(winners, hasLength(1));
      final saved = await who.appSaved();
      expect(saved, hasLength(200));
      expect(saved.map((r) => r['factCardId']).where(ids.contains), winners);
      final again = await caller.apply(saveFact, {'fact_id': winners.single});
      expect(again['fact_id'], winners.single);
      expect(await who.appSaved(), saved);
      expect(await who.usage(), 0);
    },
  );
}, connections: 4);
