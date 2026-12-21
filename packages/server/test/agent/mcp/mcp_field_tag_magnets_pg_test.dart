@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_field_tags_fixture.dart';

final actor = LifecycleActors();

Future<void> main() => fieldTests('field_magnets', actor, (owner) {
  test(
    'moving a tag magnet replaces its position in both lists and removal clears it',
    () async {
      final me = owner();
      final tag = await me.people.createTag(me.id, 'Crew');
      Future<void> check(List<Object> expected) async {
        expect(jsonRows((await me.read(magnets))['magnets']), expected);
        expect(
          await me.appRows(
            'constellationTagMagnets',
            '{ tagId xUnits yUnits }',
          ),
          expected,
        );
      }

      for (final x in [4.5, 12.5]) {
        await me.apply(magnetUpsert, 'move-${x.toInt()}', {
          'tag_id': tag,
          'x_units': x,
          'y_units': -x,
        });
        await check([
          allOf(
            containsPair('tagId', tag),
            containsPair('xUnits', x),
            containsPair('yUnits', -x),
          ),
        ]);
      }
      await me.apply(magnetRemove, 'remove', {'tag_id': tag});
      await check([]);
    },
  );

  test('a foreign tag cannot be moved on either map', () async {
    final me = owner();
    final other = await me.people.createUser('Other');
    final tag = await me.people.createTag(other, 'Private');
    final before = await me.rows('constellation_tag_magnet');
    await me.denied(magnetUpsert, 'foreign', {
      'tag_id': tag,
      'x_units': 1,
      'y_units': 2,
    });
    expect(await me.rows('constellation_tag_magnet'), before);
  });
});
