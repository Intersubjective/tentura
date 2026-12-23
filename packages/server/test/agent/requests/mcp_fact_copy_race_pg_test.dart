@Tags(['pg', 'repo-files', 'multi-connection'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/domain/util/image_object_key.dart';

import 'mcp_fact_copy_save_fixture.dart';

Future<void> main() => lifecycleTests('fact_copy_race', (fixture) {
  for (final separate in [false, true]) {
    test(
      'concurrent copies by ${separate ? 'two members' : 'one member'} create one live snapshot and one set of media',
      () async {
        final f = fixture();
        final source = await FactRoom.create(f.api);
        final room = await FactRoom.create(f.api);
        final fact = await source.pin('Travel documents', files: true);
        final a = await FactSession.open(room, asUser: await source.invite());
        await room.invite(user: a.who.id);
        final b = separate
            ? await FactSession.open(room, asUser: await source.invite())
            : a;
        if (separate) await room.invite(user: b.who.id);
        final before = f.storage.objects.keys.toSet();
        final images = await a.who.rows('image');
        final fields = {'fact_id': fact};
        final responses = await Future.wait([
          a.attempt(copyFact, fields, operation: 'bring-first'),
          b.attempt(copyFact, fields, operation: 'bring-second'),
        ]);
        final results = [
          for (final reply in responses)
            expectApplied(reply)['structuredContent']! as JsonObject,
        ];
        expect(
          results.map((r) => r['outcome']),
          unorderedEquals(['created', 'alreadyThere']),
        );
        final copy = results.first['fact_id']! as String;
        expect(results.last['fact_id'], copy);
        final row = (await room.appList(a.who)).single;
        expect(row['id'], copy);
        expect(
          row['pinnedBy'],
          results.first['outcome'] == 'created' ? a.who.id : b.who.id,
        );
        final files = appFiles(row);
        expect(files, hasLength(2));
        final image = files.singleWhere((r) => r['fileName'] == 'map.png');
        final pdf = files.singleWhere((r) => r['fileName'] == 'route.pdf');
        expect(
          f.storage.objects.keys,
          unorderedEquals([
            ...before,
            imageObjectKey(
              row['pinnedBy']! as String,
              image['imageId']! as String,
            ),
            pdf['fileKey'],
          ]),
        );
        expect(await a.who.rows('image'), hasLength(images.length + 1));
        final after = await a.content();
        final again = await a.apply(copyFact, fields);
        expect(again['outcome'], 'alreadyThere');
        expect(again['fact_id'], copy);
        expect(await a.content(), after);
      },
    );
  }

  test(
    'removing the live copy makes room for a fresh copy with a different id',
    () async {
      final source = await FactRoom.create(fixture().api);
      final room = await FactRoom.create(source.api, owner: source.author);
      final fact = await source.pin('Directions');
      final caller = await FactSession.open(room, asUser: room.author);
      final first = await caller.createCopy(fact);
      final again = await caller.apply(copyFact, {'fact_id': fact});
      expect(again['outcome'], 'alreadyThere');
      expect(again['fact_id'], first);
      await room.remove(first);
      final next = await caller.createCopy(fact);
      expect(next, isNot(first));
      expect((await room.appList(caller.who)).single['id'], next);
    },
  );
}, connections: 4);
