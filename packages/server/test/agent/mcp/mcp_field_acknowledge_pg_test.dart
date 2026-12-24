@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_field_tags_fixture.dart';

final actor = LifecycleActors();

Future<void> main() => fieldTests('field_new', actor, (owner) {
  test(
    'acknowledging new people clears their app marks once and leaves later arrivals new',
    () async {
      final me = owner();
      // First sightings can be persisted asynchronously after a Field fetch.
      // Establish the same recent, unacknowledged state as the GraphQL suite.
      Future<String> arrival(String name) async {
        final peer = await me.mutual(name);
        await me.people.ownerWrite(
          me.id,
          '''
INSERT INTO public.person_field_first_seen (viewer_id, peer_id, first_seen_at)
VALUES (@viewer, @peer, now() - interval '1 day')
ON CONFLICT (viewer_id, peer_id) DO NOTHING
''',
          {'viewer': me.id, 'peer': peer},
        );
        return peer;
      }

      final first = await arrival('First');
      final second = await arrival('Second');
      Future<Map<Object?, Object?>> marks() async {
        final app = appResult<JsonObject>(
          await me.graph(
            'constellationField',
            'constellationField { peers { id isNew } }',
          ),
        );
        return {
          for (final peer in jsonRows(app['peers'])) peer['id']: peer['isNew'],
        };
      }

      expect(await marks(), {first: true, second: true});
      final input = {
        'peer_ids': [first, second],
      };
      final result = await me.apply(acknowledgeNew, 'seen', input);
      expect(await marks(), {first: false, second: false});
      final later = await arrival('Third');
      expect(await marks(), {first: false, second: false, later: true});
      await me.expectReplay(acknowledgeNew, 'seen', input, result, [
        'person_field_first_seen',
      ]);
      expect(await marks(), {first: false, second: false, later: true});
    },
  );
});
