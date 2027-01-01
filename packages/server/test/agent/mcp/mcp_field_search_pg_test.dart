@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../../support/field_content_fixture.dart';
import 'mcp_field_tags_fixture.dart';

final actor = LifecycleActors();

Future<void> main() => fieldTests('field_search', actor, (owner) {
  test(
    'Field quotes only the caller’s private note and marks its source',
    () async {
      final me = owner();
      final peer = await me.mutual('Garden helper');
      final other = await me.mutual('Other gardener');
      await me.sees(peer);
      Future<JsonObject> search() => me.read(fieldSearch, {'query': 'Orchard'});
      final before = await search();
      for (final writer in [other, me.id]) {
        await me.people.ownerWrite(
          writer,
          'INSERT INTO public.person_note (owner_id, subject_user_id, body) '
          "VALUES (@owner, @id, 'Orchard pruning')",
          {'owner': writer, 'id': peer},
        );
        if (writer == other) expect(await search(), before);
      }
      final response = await search();
      expect(ids(response['people']), [peer]);
      final person = (response['people']! as List).single as JsonObject;
      expect(person['quote'], containsPair('source', 'ownNote'));
    },
  );

  group('Field content paging', () {
    test('mixed literal and lexical hits page exactly once in app order', () async {
      final me = owner();
      final content = FieldContentFixture(me.mcp.oauth.writer, me.id);
      const term = 'Orchard';
      final expected = {'requests': <String>[], 'posts': <String>[]};
      for (final group in expected.keys) {
        final request = group == 'requests';
        for (final literal in [true, false]) {
          final tied = <String>[];
          for (var i = 0; i < (request ? 3 : 2); i++) {
            // Some direct hits also qualify lexically. They must not be repeated.
            final id = request
                ? await content.request(
                    term,
                    title: literal ? term : 'Planting',
                  )
                : await content.post(
                    literal ? term : FieldContentFixture.lateRoot(term),
                  );
            // Minutes after the same epoch: old literal hits (minute 1)
            // must precede newer lexical-only hits (minute 2).
            await content.activity(id, literal ? 1 : 2);
            tied.add(id);
          }
          expected[group]!.addAll(await content.tieOrder(tied));
        }
      }
      final app = appResult<JsonObject>(
        await me.graph(
          'fieldSearch',
          'fieldSearch(query: "$term", context: "") { requests { id } posts { id } }',
        ),
      );
      final full = await me.read(fieldSearch, {'query': term, 'limit': 20});
      expect(full['nextCursor'], isNull);
      final seen = {'requests': <String>[], 'posts': <String>[]};
      final cursors = <String>{};
      String? cursor;
      do {
        final page = await me.read(fieldSearch, {
          'query': term,
          'limit': 2,
          'cursor': ?cursor,
        });
        for (final group in expected.keys) {
          final items = ids(page[group]);
          expect(items.length, lessThanOrEqualTo(2));
          seen[group]!.addAll(items);
        }
        expect(page, contains('nextCursor'));
        cursor = page['nextCursor'] as String?;
        if (cursor != null) {
          expect(cursors.add(cursor), isTrue);
          expect(cursors.length, lessThan(6));
        }
      } while (cursor != null);
      for (final group in expected.keys) {
        expect(seen[group], ids(full[group]));
        expect(seen[group], ids(app[group]));
        expect(seen[group], expected[group], reason: group);
      }
    });

    test('unreadable matches change neither page nor cursor', () async {
      final me = owner();
      final peer = await me.mutual('Other gardener');
      await me.sees(peer);
      final content = FieldContentFixture(me.mcp.oauth.writer, me.id);
      const term = 'Lavender';
      const control = 'Basil';
      final requests = <String>[];
      final posts = <String>[];
      for (var i = 0; i < 3; i++) {
        // The same six records have a searchable literal control. Only the
        // oldest pair needs lexical matching for the actual query.
        requests.add(
          await content.request(
            term,
            title: i == 0 ? control : '$control $term',
          ),
        );
        posts.add(
          await content.post(
            i == 0
                ? '$control ${FieldContentFixture.lateRoot(term)}'
                : '$control $term',
          ),
        );
        await content.activity(requests.last, i);
        await content.activity(posts.last, i);
      }
      final literal = await me.read(fieldSearch, {
        'query': control,
        'limit': 20,
      });
      expect(ids(literal['requests']), requests.reversed.toList());
      expect(ids(literal['posts']), posts.reversed.toList());
      Future<JsonObject> page([Object? cursor]) =>
          me.read(fieldSearch, {'query': term, 'limit': 2, 'cursor': ?cursor});
      final first = await page();
      expect(ids(first['requests']), requests.reversed.take(2).toList());
      expect(ids(first['posts']), posts.reversed.take(2).toList());
      final full = await me.read(fieldSearch, {'query': term, 'limit': 20});
      expect(
        [ids(full['requests']), ids(full['posts'])],
        [ids(literal['requests']), ids(literal['posts'])],
        reason:
            'The readable description-only Request and late-root Post must also match',
      );
      expect(first['nextCursor'], isA<String>());
      final last = await page(first['nextCursor']);
      await content.checkExclusions(term, peer, (state) async {
        expect(await page(), first, reason: state);
        expect(await page(first['nextCursor']), last, reason: state);
      });
      expect(last['nextCursor'], isNull);
      expect([
        ...ids(first['requests']),
        ...ids(last['requests']),
      ], requests.reversed.toList());
      expect([
        ...ids(first['posts']),
        ...ids(last['posts']),
      ], posts.reversed.toList());
    });
  });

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
