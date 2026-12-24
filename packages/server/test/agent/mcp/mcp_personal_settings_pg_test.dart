@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_cooperation_fixture.dart';
import 'mcp_knowledge_pg_fixture.dart';

Future<void> main() async {
  final skip = await knowledgeHasuraSkipReason();
  await controlTests('personal_settings', (fixture) {
    test(
      'an untouched account reads only its own profile and app defaults',
      () async {
        final c = fixture();
        final other = await c.person('Different owner');
        await c.mutate('emailDiscoverabilitySet(enabled: false)', user: other);
        await c.mutate(
          'userAvailabilitySetLimited(isLimited: true)',
          user: other,
        );
        final defaults = await c.preferences();
        expect(defaults, containsPair('accountId', c.owner));
        expect(defaults, containsPair('emailDigest', 'daily'));
        final row = (await c.data.mcp.oauth.query(
          'SELECT description, handle FROM public."user" WHERE id=@id',
          {'id': c.owner},
        )).single;
        expect(await c.personal(), {
          'displayName': 'Post author',
          'bio': row[0],
          'handle': row[1],
          'discoverability': true,
          'availability': {'isLimited': false, 'resumeOn': null},
          'noisyWallEnabled': await c.query('noisyWallEnabled'),
          'notifications': defaults,
        });
        final reader = await c.asUser(other, 'tentura.read');
        final theirs = await reader.read(settings);
        expect(readTextOf(theirs['displayName']), 'Different owner');
        expect(theirs['discoverability'], isFalse);
        expect(theirs['availability'], containsPair('isLimited', true));
        expect(theirs['notifications'], containsPair('accountId', other));
        expectInvalid(await reader.call(settings, {'user_id': c.owner}));
      },
    );

    test(
      'app privacy changes and partial profile edits agree in both directions',
      () async {
        final c = fixture();
        await c.data.mcp.oauth.query(
          '''
UPDATE public."user" SET handle='garden_host', description='Old bio' WHERE id=@id
''',
          {'id': c.owner},
        );
        await c.mutate('emailDiscoverabilitySet(enabled: false)');
        expect(await c.query('emailDiscoverability'), isFalse);
        final before = await c.personal();
        expect(before, containsPair('discoverability', false));
        final votes = await c.viewer.rows('vote_user');
        expectApplied(
          await c.write(profile, {
            'discoverability': true,
            'bio': 'Garden coordinator',
          }),
        );
        expect(await c.personal(), {
          ...before,
          'bio': 'Garden coordinator',
          'discoverability': true,
        });
        expect(await c.query('emailDiscoverability'), isTrue);
        expect(
          (await c.data.mcp.oauth.query(
            'SELECT display_name,description,handle FROM public."user" WHERE id=@id',
            {'id': c.owner},
          )).single.toList(),
          ['Post author', 'Garden coordinator', 'garden_host'],
        );
        expect(await c.viewer.rows('vote_user'), votes);
      },
    );

    test(
      'the app profile query sees the edited bio, unchanged identity and limited availability',
      () async {
        final c = fixture();
        expectApplied(
          await c.write(availability, {
            'action': 'set_limited',
            'is_limited': true,
          }),
        );
        final graph = await startKnowledgeHasura(c.data.mcp);
        Future<JsonObject> fetch() async => requireJsonMap(
          (await graph(
            c.viewer,
            '{ user_by_pk(id: "${c.owner}") { display_name handle description user_availability { is_limited resume_on } } }',
          ))['user_by_pk'],
        );
        final before = await fetch();
        expect(before['user_availability'], {
          'is_limited': true,
          'resume_on': null,
        });
        expectApplied(
          await c.write(profile, {
            'bio': 'Community garden',
            'discoverability': true,
          }),
        );
        expect(await fetch(), {...before, 'description': 'Community garden'});
      },
      skip: skip,
      timeout: const Timeout(Duration(minutes: 3)),
    );
  });
}
