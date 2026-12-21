@Tags(['pg', 'mr', 'repo-files'])
library;

import 'package:test/test.dart';
import 'package:tentura_server/consts/people_tag_consts.dart';

import 'mcp_field_tags_fixture.dart';

final actor = LifecycleActors();

Future<void> main() => fieldTests('tag_members', actor, (owner) {
  test(
    'legacy tag application returns ids visible in the new membership read without inventing evidence',
    () async {
      final me = owner();
      final peer = await me.mutual('Willow helper');
      final result = await me.apply('tentura_tags_apply', 'apply', {
        'tags': [
          {
            'name': 'Garden',
            'ops': [
              {'personId': peer, 'op': 'add', 'source': 0},
            ],
          },
        ],
      });
      expect(result['tag_ids'], [isA<String>()]);
      final evidence = await me.read('tentura_person_tag_evidence', {
        'person_id': peer,
        'tag': 'transport',
      });
      expect(evidence['events'], isEmpty);
      expect(evidence, containsPair('nextCursor', null));
      expect(
        (await me.read(tagsOf, {'person_id': peer}))['own'],
        result['tag_ids'],
      );
    },
  );

  test(
    'removing one overlapping membership preserves the other circle, sources, trust, invitations and admission',
    () async {
      final me = owner();
      final peer = await me.mutual('Willow helper');
      await me.mcp.oauth.query('CREATE EXTENSION IF NOT EXISTS pgmer2');
      final other = await me.people.createPhantom(me.id, 'Clara');
      await me.people.createRequest(me.id, 'Build a garden');
      final a = await me.people.createTag(me.id, 'Garden', order: 1);
      final b = await me.people.createTag(me.id, 'Crew', order: 2);
      await me.people.tagPhantom(me.id, a, other);
      Future<JsonObject> effects() async => {
        ...await me.snapshot([
          'vote_user',
          'user_trust_edge',
          'phantom_tie',
          'beacon_participant',
          'beacon_help_offer',
          'beacon_forward_edge',
          'invitation',
        ]),
        'edges': await me.sql(
          'SELECT src, dst, weight FROM public.mr_edgelist() ORDER BY src, dst, weight',
        ),
        'budget': await me.usage(),
      };
      final before = await effects();
      const source = kPersonTagSourceFromAutoTag;
      JsonObject op(String tag, String action) => {
        'tagId': tag,
        'personId': peer,
        'op': action,
        'source': source,
      };
      Future<void> check(List<String> expected) async {
        final app = appResult<JsonObject>(
          await me.graph(
            'personTagsOf',
            'personTagsOf(personId: "$peer") { own }',
          ),
        );
        expect(app['own'], unorderedEquals(expected));
        expect(
          (await me.read(tagsOf, {'person_id': peer}))['own'],
          unorderedEquals(expected),
        );
        for (final tag in [a, b]) {
          final page = await me.read(memberships, {'tag_id': tag});
          final members = jsonRows(page['members']);
          expect(
            ids(members, 'personId'),
            unorderedEquals([
              if (tag == a) other,
              if (expected.contains(tag)) peer,
            ]),
          );
          if (expected.contains(tag)) {
            expect(
              members.singleWhere((row) => row['personId'] == peer)['source'],
              source,
            );
          }
        }
        expect(
          await me.sql(
            'SELECT tag_id, source FROM public.person_tag_member WHERE person_id = @peer AND owner_id = @owner',
            {'peer': peer, 'owner': me.id},
          ),
          unorderedEquals([
            for (final tag in expected) {'tag_id': tag, 'source': source},
          ]),
        );
        expect(await effects(), before);
      }

      await me.apply(tagMembersApply, 'join', {
        'ops': [op(a, 'add'), op(b, 'add')],
      });
      await check([a, b]);
      await me.apply(tagMembersApply, 'leave', {
        'ops': [op(a, 'remove')],
      });
      await check([b]);
      expect(
        await me.appMemberships(),
        unorderedEquals([
          {
            'tagId': a,
            'personIds': [other],
          },
          {
            'tagId': b,
            'personIds': [peer],
          },
        ]),
      );
    },
  );
});
