@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../grants/agent_grants_pg_fixture.dart';
import 'mcp_forward_reads_fixture.dart';

Future<void> main() => forwardTests('forward_tree', (fixture) {
  test(
    'author, sender and leaf see the live app graph in creation and id order',
    () async {
      final g = fixture();
      final ends = [
        (g.anna, g.boris, null, 0),
        (g.boris, g.vera, g.ab, 1),
        (g.anna, g.raf, null, 1),
        (g.boris, g.kim, g.ab, 3),
        (g.boris, g.dima, g.ab, 4),
        (g.raf, g.lena, g.ar, 5),
      ];
      for (final viewer in [g.anna, g.boris, g.lena]) {
        final response = await g.call(viewer, treeTool);
        final page = readToolOutput(response);
        expect(page.keys, unorderedEquals(['items', 'nextCursor', 'path']));
        expect(page['nextCursor'], isNull);
        expect(page['path'], isNull);
        g.expectAbsent(response, [g.chris]);
        expect(response.body, isNot(contains(g.cancelled)));
        final rows = jsonRows(page['items']);
        final ids = rows.map((row) => row['id']);
        expect(ids, g.live);
        final app = await g.api.graphqlSuccess(
          await g.api.humanJwt(user: viewer),
          '{ beaconForwardGraph(id: "${g.id}") { edges { id } } }',
          'beaconForwardGraph',
        );
        if (app is! JsonObject) fail('Expected a GraphQL forward graph: $app');
        expect(ids, jsonRows(app['edges']).map((edge) => edge['id']));
        for (final (index, row) in rows.indexed) {
          final (sender, recipient, parent, second) = ends[index];
          expect(row, containsPair('sender', g.node(sender)));
          expect(row, containsPair('recipient', g.node(recipient)));
          expect(row, containsPair('parentEdgeId', parent));
          expect(
            instant(row['createdAt']),
            g.epoch.add(Duration(seconds: second)),
          );
          expect(row['forwardedOn'], [g.ab, g.ar].contains(row['id']));
          expect(row['offerStatus'], recipient == g.vera ? 'accepted' : 'none');
        }
      }
    },
  );

  test(
    'visible dead ends exclude onward forwards and active offers; only author and sender see receipts',
    () async {
      final g = fixture();
      for (final viewer in [g.anna, g.boris, g.lena, g.dima]) {
        final page = await g.read(viewer, treeTool);
        for (final id in g.live) {
          expect(item(page, id)['deadEnd'], [g.bk, g.bd, g.rl].contains(id));
        }
        final declined = item(page, g.bd);
        if (viewer == g.anna || viewer == g.boris) {
          expect(instant(declined['readAt']), g.readAt);
          expect(declined['declinedInvite'], isTrue);
        } else {
          expect(declined, containsPair('readAt', null));
          expect(declined, containsPair('declinedInvite', null));
        }
      }
      await g.offer(g.kim);
      final pending = item(await g.read(g.anna, treeTool), g.bk);
      expect(pending['offerStatus'], 'offered');
      expect(pending['deadEnd'], isFalse);
    },
  );

  test(
    'a return delivery closes a circle without dropping or duplicating edges',
    () async {
      final g = fixture();
      final id = await g.people.createRequest(g.anna, 'Round trip');
      final first = await g.edge(g.anna, g.boris, 0, request: id);
      final second = await g.edge(
        g.boris,
        g.raf,
        1,
        request: id,
        parent: first,
      );
      final last = await g.edge(g.raf, g.boris, 2, request: id, parent: second);
      final rows = await walk(
        g,
        g.boris,
        treeTool,
        size: 1,
        count: 3,
        request: id,
      );
      expect(rows.map((e) => e['id']), [first, second, last]);
    },
  );

  test(
    'a parent cycle terminates for participants, helper-chain readers and the helper path',
    () async {
      final g = fixture();
      final back = await g.edge(g.vera, g.boris, 7, parent: g.bv);
      await g.api.oauth.query(
        'UPDATE public.beacon_forward_edge SET parent_edge_id = @back WHERE id = @edge',
        {'back': back, 'edge': g.bv},
      );
      for (final viewer in [g.boris, g.olga]) {
        // A broken parent chain need not have a unique repair. Follow the
        // server's cursors, bounding the walk by the possible live edges.
        final eligible = viewer == g.olga
            ? {g.ab, g.bv, back}
            : {...g.live, back};
        final seen = <String>{};
        String? cursor;
        do {
          final page = await g.read(viewer, treeTool, {
            'limit': 1,
            'cursor': ?cursor,
          });
          final id = jsonRows(page['items']).single['id']! as String;
          expect(eligible, contains(id));
          expect(seen.add(id), isTrue, reason: 'duplicate delivery $id');
          expect(page, contains('nextCursor'));
          cursor = page['nextCursor'] as String?;
          if (cursor != null) expect(cursor, isNotEmpty);
        } while (cursor != null);
        expect(seen, contains(g.bv), reason: 'delivery to the active helper');
      }
      final page = await g.read(g.anna, treeTool, {'helper_id': g.vera});
      expect(page['items'], isEmpty);
      expect(page, containsPair('nextCursor', null));
      expect(page['path'], [g.node(g.anna), g.node(g.boris), g.node(g.vera)]);
    },
  );
});
