@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_cooperation_fixture.dart';

Future<void> main() => controlTests('noisy_wall', (fixture) {
  test(
    'only the caller’s wall switch changes, never votes or blocks',
    () async {
      final c = fixture();
      final other = await c.person('Neighbour');
      await c.people.voteFor(c.owner, other);
      await c.appBlock(await c.person('Blocked'));
      await c.mutate('setNoisyWallEnabled(enabled: false)');
      final before = await c.blockState();
      Future<void> check({required bool enabled}) async {
        expect(await c.query('noisyWallEnabled'), enabled);
        expect((await c.personal())['noisyWallEnabled'], enabled);
        expect(await c.blockState(), before);
      }

      // The complete stored rows, timestamps included: a write that touched
      // the other account and put its value back would still differ.
      Future<List<Object?>> othersRow() async => (await c.data.mcp.oauth.query(
        'SELECT to_jsonb(t)::text, t.xmin::text FROM public.user_trust_preference t WHERE user_id=@id',
        {'id': other},
      )).single.toList();
      for (final theirs in [true, false]) {
        await c.mutate('setNoisyWallEnabled(enabled: $theirs)', user: other);
        final untouched = await othersRow();
        for (final enabled in [true, false]) {
          expectApplied(await c.write(wall, {'enabled': enabled}));
          await check(enabled: enabled);
          expect(await othersRow(), untouched);
          expect(await c.query('noisyWallEnabled', user: other), theirs);
        }
      }
      await c.mutate('setNoisyWallEnabled(enabled: true)');
      await check(enabled: true);
      expectInvalid(await c.write(wall, {'enabled': 'false'}));
      await check(enabled: true);
    },
  );

  test(
    'the app saves and reads the setting per user; no saved choice reads off',
    () async {
      final c = fixture();
      final other = await c.person('Neighbour');
      expect(await c.mutate('setNoisyWallEnabled(enabled: true)'), isTrue);
      expect(await c.query('noisyWallEnabled'), isTrue);
      expect(await c.query('noisyWallEnabled', user: other), isFalse);
      expect(await c.mutate('setNoisyWallEnabled(enabled: false)'), isFalse);
      expect(await c.query('noisyWallEnabled'), isFalse);
    },
  );

  test(
    'the V2 schema keeps one query and one mutation for the setting',
    () async {
      const ref = 'kind name ofType { kind name }';
      const fields =
          'fields { name args { name type { $ref } } type { $ref } }';
      final schema = requireJsonMap(
        await fixture().query(
          '__schema { queryType { $fields } mutationType { $fields } }',
        ),
      );
      List<JsonObject> setting(String root) => [
        for (final field in jsonRows(requireJsonMap(schema[root])['fields']))
          if (RegExp(
            'noisy|quiet',
            caseSensitive: false,
          ).hasMatch(field['name']! as String))
            field,
      ];
      final boolean = {
        'kind': 'NON_NULL',
        'name': null,
        'ofType': {'kind': 'SCALAR', 'name': 'Boolean'},
      };
      Map<String, Object?> scalar(String name) => {
        'kind': 'SCALAR',
        'name': name,
        'ofType': null,
      };
      expect(
        setting('queryType'),
        unorderedEquals([
          {'name': 'noisyWallEnabled', 'args': <Object>[], 'type': boolean},
          // Not the setting: the list of what it has kept quiet.
          {
            'name': 'activityQuietForwards',
            'args': [
              {'name': 'cursor', 'type': scalar('String')},
              {'name': 'limit', 'type': scalar('Int')},
            ],
            'type': {
              'kind': 'NON_NULL',
              'name': null,
              'ofType': {'kind': 'OBJECT', 'name': 'ActivityQuietForwardPage'},
            },
          },
        ]),
      );
      expect(setting('mutationType'), [
        {
          'name': 'setNoisyWallEnabled',
          'args': [
            {'name': 'enabled', 'type': boolean},
          ],
          'type': boolean,
        },
      ]);
    },
  );
});
