@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'mcp_fact_fixture.dart';

Future<JsonObject> _app(KnowledgeViewer who, String room, String copy) async =>
    (await who.graph('BeaconFactCardOrigin', '''
BeaconFactCardOrigin(beaconId:"$room",factCardId:"$copy") {
  available beaconId factCardId beaconKind changedSinceCopy canSeeCopiedRevision copiedRevisionSeq
}'''))!
        as JsonObject;

Future<void> main() => McpPgFixture.register('fact_origins', (fixture) {
  for (final member in [true, false]) {
    test(
      'direct source for a ${member ? 'room member' : 'recipient'} tracks edits and respects revision access',
      () async {
        final api = fixture();
        final source = await FactRoom.create(api);
        final destination = await FactRoom.create(api, owner: source.author);
        final person = await source.invite(member: member);
        await destination.invite(user: person);
        final who = await factReader(api, person);
        final fact = await source.pin('Old map');
        await source.edit(fact, 'Signed map');
        final copy = await destination.copyIn(fact);
        for (final changed in [false, true]) {
          if (changed) await source.edit(fact, 'New map', base: 2);
          final app = await _app(who, destination.id, copy);
          expect(app, {
            'available': true,
            'beaconId': source.id,
            'factCardId': fact,
            'beaconKind': 0,
            'changedSinceCopy': changed,
            'canSeeCopiedRevision': member,
            'copiedRevisionSeq': member ? 2 : null,
          });
          expect(await who.read(factOrigin, target(destination.id, copy)), app);
        }
      },
    );
  }
  test('a second copy links to the intermediate Post only', () async {
    final api = fixture();
    final first = await FactRoom.create(api);
    final middle = await FactRoom.create(api, owner: first.author, post: true);
    final last = await FactRoom.create(api, owner: first.author);
    final original = await first.pin('Travel map');
    final direct = await middle.copyIn(original);
    final copy = await last.copyIn(direct);
    final who = await factReader(api, first.author);
    final app = await _app(who, last.id, copy);
    expect(app['beaconId'], middle.id);
    expect(app['beaconKind'], 1);
    expect(app['factCardId'], direct);
    final reply = await who.call(factOrigin, target(last.id, copy));
    expect(readToolOutput(reply), app);
    absent(reply.body, [first.id, original]);
  });

  test(
    'hidden, removed and deleted origins look identical; details keep only the original kind',
    () async {
      final api = fixture();
      final destination = await FactRoom.create(api);
      final who = await factReader(api, await destination.invite());
      final local = await destination.pin('Local');
      final cases = <({String copy, String room, String fact})>[];
      for (final reason in ['hidden', 'removed', 'deleted']) {
        final room = await FactRoom.create(api, owner: destination.author);
        if (reason != 'hidden') await room.invite(user: who.id);
        final fact = await room.pin('Original evidence');
        final copy = await destination.copyIn(fact);
        if (reason == 'removed') await room.remove(fact);
        if (reason == 'deleted') {
          await api.oauth.query(
            'UPDATE public.beacon SET status=@status WHERE id=@id',
            {'status': BeaconStatus.deleted.smallintValue, 'id': room.id},
          );
        }
        expect((await _app(who, destination.id, copy))['available'], isFalse);
        cases.add((copy: copy, room: room.id, fact: fact));
      }
      final replies = [
        for (final entry in cases)
          await who.call(factOrigin, target(destination.id, entry.copy)),
      ];
      for (final (i, reply) in replies.indexed) {
        expect(readToolOutput(reply), {'available': false});
        expect(reply.bodyBytes, replies.first.bodyBytes);
        absent(reply.body, [
          cases[i].room,
          cases[i].fact,
          'Orchard',
          'organizer',
          'beaconKind',
          'revisionSeq',
          'copiedRevisionSeq',
        ]);
        final detail = await who.read(
          factGet,
          target(destination.id, cases[i].copy),
        );
        expect(detail['originBeaconKind'], 0);
      }
      expect(await who.read(factOrigin, target(destination.id, local)), {
        'available': false,
      });
    },
  );
});
