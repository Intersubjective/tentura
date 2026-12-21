@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';
import 'package:tentura_server/consts/people_tag_consts.dart';

import 'mcp_field_tags_fixture.dart';

final actor = LifecycleActors();
const _storage = [
  'person_tag',
  'person_tag_member',
  'phantom_tag_member',
  'person_tag_revision',
  'person_tag_op_log',
];

Future<void> main() => fieldTests('tag_lifecycle', actor, (owner) {
  test(
    'creating, renaming, deleting and restoring a tag round trip through both lists with the old membership',
    () async {
      final me = owner();
      final person = await me.people.createPhantom(me.id, 'Clara');
      final created = await me.apply(tagCreate, 'create', {'name': 'Garden'});
      final tag = created['tag_id']! as String;
      Future<void> check(String? name) async {
        final tags = jsonRows((await me.read(tagsList))['tags']);
        final app = await me.appRows('personTags', '{ id name }');
        if (name == null) {
          expect(tags, isEmpty);
          expect(app, isEmpty);
        } else {
          expect(tags, [
            allOf(
              containsPair('id', tag),
              containsPair('name', readText(name)),
            ),
          ]);
          expect(app, [
            {'id': tag, 'name': name},
          ]);
        }
      }

      await check('Garden');
      await me.apply(tagUpdate, 'rename', {
        'tag_id': tag,
        'name': 'Garden crew',
      });
      await check('Garden crew');
      await me.mutate(
        'personTagMembersApply',
        'ops: [{tagId: "$tag", personId: "$person", op: "add", source: 0}], clientOpId: "join"',
      );
      final members = await me.appMemberships();
      expect(members, [
        {
          'tagId': tag,
          'personIds': [person],
        },
      ]);
      await me.apply(tagDelete, 'delete', {'tag_id': tag});
      await check(null);
      expect(await me.appMemberships(), isEmpty);
      await me.apply(tagRestore, 'restore', {'tag_id': tag});
      await check('Garden crew');
      expect(await me.appMemberships(), members);
    },
  );

  test(
    'changing a tag colour and glyph preserves its name in both lists',
    () async {
      final me = owner();
      final tag = await me.people.createTag(me.id, 'Garden');
      final before = await me.appRows('personTags', '{ id name color glyph }');
      expect(before, [
        {'id': tag, 'name': 'Garden', 'color': 0, 'glyph': 'T'},
      ]);
      await me.apply(tagUpdate, 'recolour', {
        'tag_id': tag,
        'color': 4,
        'glyph': 'G',
      });
      expect(await me.appRows('personTags', '{ id name color glyph }'), [
        {'id': tag, 'name': 'Garden', 'color': 4, 'glyph': 'G'},
      ]);
      final updated = jsonRows((await me.read(tagsList))['tags']).single;
      expect(updated['id'], tag);
      expect(updated['name'], readText('Garden'));
      expect(updated['color'], 4);
      expect(updated['glyph'], readText('G'));
    },
  );

  test(
    'restore cannot resurrect another owner’s deletion, an unknown id or an active tag',
    () async {
      final me = owner();
      final active = await me.people.createTag(me.id, 'Active');
      final other = await actor(me.mcp, 'Other', allScopes: true);
      final foreign = await other.people.createTag(other.id, 'Private');
      await other.apply(tagDelete, 'delete', {'tag_id': foreign});
      final before = await me.snapshot(_storage);
      for (final tag in [foreign, active, 'PT000000000000']) {
        await me.denied(tagRestore, 'restore-$tag', {'tag_id': tag});
        expect(await me.snapshot(_storage), before);
      }
    },
  );

  test(
    'creation at the tag cap returns the existing tag limit reason without changing the list',
    () async {
      final me = owner();
      for (var i = 1; i <= kPersonTagMaxTags; i++) {
        await me.people.createTag(me.id, 'Circle $i', order: i);
      }
      final before = await me.snapshot(_storage);
      final error = await me.denied(tagCreate, 'extra', {'name': 'One more'});
      expect(error['code'], 'tagLimitReached');
      expect(await me.snapshot(_storage), before);
    },
  );
});
