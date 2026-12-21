@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_field_tags_fixture.dart';

final actor = LifecycleActors();

Future<void> main() => fieldTests('field_search', actor, (owner) {
  test(
    'search finds the same people and Requests as the app without signalling invisible matches',
    () async {
      final me = owner();
      final peer = await me.mutual('Willow helper');
      final request = await me.people.createRequest(me.id, 'Willow planting');
      await me.people.createRequest(me.id, 'Painting');
      Future<JsonObject> search() async {
        final app = appResult<JsonObject>(
          await me.graph(
            'fieldSearch',
            'fieldSearch(query: "Willow", context: "") { people { id } requests { id } posts { id } }',
          ),
        );
        expect(ids(app['people']), [peer]);
        expect(ids(app['requests']), [request]);
        final page = await me.read(fieldSearch, {'query': 'Willow'});
        for (final kind in ['people', 'requests', 'posts']) {
          expect(ids(page[kind]), ids(app[kind]));
        }
        return page;
      }

      final baseline = await search();
      final matching = await me.mutual('Willow helper');
      final card = await me.people.createRequest(matching, 'Willow planting');
      await me.mcp.oauth.query(
        'UPDATE public.beacon SET is_discoverable = true WHERE id = @card',
        {'card': card},
      );
      await me.sees(matching);
      final visible = await me.read(fieldSearch, {'query': 'Willow'});
      expect(ids(visible['people']), unorderedEquals([peer, matching]));
      expect(ids(visible['requests']), unorderedEquals([request, card]));
      await me.blockedBy(matching);
      expect(await search(), baseline);
      final other = await me.people.createUser('Willow helper');
      await me.people.createRequest(other, 'Willow planting');
      expect(await search(), baseline);
    },
  );

  test(
    'targeted Field refresh only returns requested cards visible to this viewer',
    () async {
      final me = owner();
      // Targeted refresh is for discoverable cards by visible peers, not
      // the viewer's own Requests.
      final author = await me.mutual('Garden organizer');
      final request = await me.people.createRequest(author, 'Planting');
      await me.people.createRequest(author, 'Not selected');
      await me.mcp.oauth.query(
        'UPDATE public.beacon SET is_discoverable = true WHERE user_id = @id',
        {'id': author},
      );
      await me.sees(author);
      final other = await me.people.createUser('Other');
      final private = await me.people.createRequest(other, 'Planting');
      final app = await me.graph(
        'constellationFieldRequests',
        'constellationFieldRequests(ids: ["$request", "$private"]) { id }',
      );
      expect(ids(app), [request]);
      final result = await me.read(fieldRequests, {
        'ids': [request, private],
      });
      expect(ids(result['requests']), ids(app));
      expect(
        result,
        await me.read(fieldRequests, {
          'ids': [request, 'B000000000000'],
        }),
      );
    },
  );
});
