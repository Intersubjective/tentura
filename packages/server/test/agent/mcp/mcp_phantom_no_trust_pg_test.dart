@Tags(['pg', 'mr', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_phantom_lifecycle_fixture.dart';

final actor = LifecycleActors();

Future<void> main() => McpPgFixture.register('invitation_trust', (fixture) {
  setUpAll(
    () => fixture().oauth.query('CREATE EXTENSION IF NOT EXISTS pgmer2'),
  );

  test(
    'organizing and preparing introductions never creates interpersonal trust',
    () async {
      final owner = await actor(fixture(), 'Organizer');
      final neighbour = await actor(fixture(), 'Neighbour');
      final account = await owner.people.createUser('Account');
      // Start with one real relationship for Field eligibility. A changed
      // weight or a replacement of that relationship also fails the test.
      await owner.people.voteFor(owner.id, account);
      final person = await owner.people.createPhantom(
        owner.id,
        'Market helper',
      );
      final shared = await neighbour.people.createPhantom(
        neighbour.id,
        'Neighbour helper',
      );
      // The app may reuse an active copy of a source. Exercise the two
      // creation actions independently rather than demanding duplicates.
      final toInvite = await neighbour.people.createPhantom(
        neighbour.id,
        'Neighbour helper',
      );
      await owner.sees(account);
      await owner.personalCode(person);
      Future<JsonObject> trust() async => {
        ...await owner.snapshot([
          'vote_user',
          'user_trust_edge',
        ]),
        'published': await owner.sql(
          '''
SELECT src, dst, weight FROM public.mr_edgelist()
WHERE src IN (@owner, @account, @peer) OR dst IN (@owner, @account, @peer)
ORDER BY src, dst, weight
''',
          {'owner': owner.id, 'account': account, 'peer': neighbour.id},
        ),
      };
      final before = await trust();
      var step = 0;
      Future<JsonObject> perform(String tool, JsonObject args) async {
        final output = await owner.apply(tool, 'introduce-${step++}', args);
        expect(await trust(), before, reason: tool);
        return output;
      }

      final code =
          (await perform(invitationCreate, {
                'addressee_name': 'Garden helper',
              }))['id']!
              as String;
      await perform(invitationUpdate, {
        'id': code,
        'addressee_name': 'Seed collector',
      });
      await perform(invitationDelete, {'id': code});
      await perform(inviteRotate, {'phantom_id': person});
      final tie = await perform(tiesSet, {
        'from_id': owner.id,
        'to_id': person,
        'kind': 'know_each_other',
      });
      expect(
        await owner.sql(
          'SELECT id FROM public.phantom_tie WHERE author_id = @id',
          {'id': owner.id},
        ),
        [
          {'id': tie['tie_id']},
        ],
      );
      await perform(tiesSet, {'tie_id': tie['tie_id']});
      expect(await owner.rows('phantom_tie'), isEmpty);
      await perform(link, {'phantom_id': person, 'user_id': account});
      expect(
        await owner.sql(
          "SELECT user_id FROM public.phantom_link_proposal WHERE state = 'pending'",
        ),
        [
          {'user_id': account},
        ],
      );
      final extra = await owner.people.createPhantom(
        owner.id,
        'Private helper',
      );
      await perform(updatePerson, {
        'person_id': extra,
        'name': 'Renamed helper',
      });
      expect(
        (await owner.person(extra))['displayName'],
        readText('Renamed helper'),
      );
      await perform(removePerson, {'person_id': extra});
      expect(
        await owner.sql('SELECT id FROM public.phantom WHERE id = @id', {
          'id': extra,
        }),
        isEmpty,
      );
      await owner.sees(neighbour.id);
      for (final tool in [
        addToMap,
        inviteFromShared,
        hide,
        unhide,
        requestRemoval,
      ]) {
        await perform(tool, {
          'phantom_id': tool == inviteFromShared ? toInvite : shared,
        });
      }
      expect(
        await owner.sql(
          'SELECT id FROM public.phantom WHERE owner_id = @owner AND display_name = @name',
          {'owner': owner.id, 'name': 'Neighbour helper'},
        ),
        hasLength(2),
      );
      expect(await owner.rows('phantom_removal_request'), hasLength(1));
    },
  );
});
