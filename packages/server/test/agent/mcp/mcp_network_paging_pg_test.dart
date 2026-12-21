@Tags(['pg', 'mr', 'repo-files'])
library;

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/main_db_pool.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:test/test.dart';

import '../../support/query_counter.dart';
import 'mcp_network_fixture.dart';

final actor = LifecycleActors();
const _since = '2021-01-01T00:00:00Z';
const _until = '2025-01-01T00:00:00Z';

Future<void> main() async {
  await networkTests('network_pages', actor, _pages);
  final counter = QueryCounter();
  await networkTests(
    'invitee_queries',
    actor,
    beforeStart: () async {
      // Intercept the repositories the server builds, not a client-side scope.
      getIt
        ..skipDoubleRegistration = true
        ..registerFactory<TenturaDb>(
          () => TenturaDb.scoped(
            getIt<MainDbPool>(),
            scopeInterceptor: () => counter,
          ),
        );
      addTearDown(() => getIt.skipDoubleRegistration = false);
    },
    (viewer) => _statementCount(viewer, counter),
  );
}

void _pages(KnowledgeViewer Function() viewer) {
  for (final (tool, key) in [
    (genealogy, 'links'),
    (children, 'children'),
    (relationships, 'mutualFriends'),
    (relationships, 'trustChain'),
    (mutualTrust, 'personIds'),
    (memberWebs, 'members'),
    (changes, 'events'),
  ]) {
    test(
      '$tool pages $key once in order, enforcing size and binding cursors to viewer, tool and selection',
      () async {
        final me = viewer();
        final other = await actor(me.mcp, 'Other viewer');
        final first = await me.invitee('First', DateTime.utc(2022));
        final last = await me.invitee('Second', DateTime.utc(2023));
        final request = await me.people.createRequest(me.id, 'Shared work');
        final args = <String, Object?>{};
        late List<String> expected;
        switch (tool) {
          case genealogy:
            final root = await me.mutual('Root');
            final parent = await me.mutual('Parent');
            await me.born(root, DateTime.utc(2018));
            await me.joined(root, parent, DateTime.utc(2019));
            await me.joined(parent, me.id, DateTime.utc(2020));
            expected = [me.id, parent];
          case children:
            args['person_id'] = me.id;
            expected = [first, last];
          case relationships:
          case mutualTrust:
            // Visibility and a path to the endpoint do not imply trust marks.
            final target = await me.people.createUser('Selected');
            await me.visibleTo(me.id, target);
            args['person_id'] = target;
            for (final peer in [first, last]) {
              await me.visibleTo(me.id, peer);
              await me.visibleTo(target, peer);
              await me.people.voteFor(target, peer);
              await me.people.voteFor(peer, target);
            }
            await me.derived(me.id, target);
            expected = key == 'trustChain' ? [me.id, target] : [first, last];
          case memberWebs:
            args['request_id'] = request;
            await me.admit(request, first);
            await me.admit(request, last);
            await me.forward(request, other.id);
            expected = personIds(
              await me.graph(
                'beaconMemberWebs',
                'beaconMemberWebs(id: "$request") { personId }',
              ),
            );
            expect(expected, containsAll([first, last]));
          case changes:
            args.addAll({'since': _since, 'until': _until});
            expected = [last, first];
          default:
            fail('Missing paging fixture for $tool');
        }
        // Both principals can access the selected object. Denial must be due
        // to the cursor, not missing read rights.
        if (args['person_id'] case final String id) {
          await other.people.voteFor(other.id, id);
          await other.people.voteFor(id, other.id);
        }
        if (tool == mutualTrust) {
          final target = args['person_id'];
          final app = await me.graph(
            'constellationMutualTrust',
            'constellationMutualTrust(personId: "$target")',
          );
          expect(app, unorderedEquals([first, last]));
          expected = personIds(app);
        }
        // A valid request with exactly these arguments should be accepted
        // for the second viewer before trying the first viewer’s cursor.
        await other.network(tool, {...args, 'limit': 1});
        final full = await me.network(tool, {...args, 'limit': 100});
        expect(full, containsPair('nextCursor', null));
        final order = personIds(full[key]);
        expect(order, unorderedEquals(expected));
        if (tool == changes || tool == children || key == 'trustChain') {
          expect(order, expected);
        }
        final seen = <String>[];
        String? cursor;
        String? initial;
        do {
          final page = await me.network(tool, {
            ...args,
            'limit': 1,
            'cursor': ?cursor,
          });
          final rows = personIds(page[key]);
          expect(rows.length, lessThanOrEqualTo(1));
          seen.addAll(rows);
          expect(page, contains('nextCursor'));
          cursor = page['nextCursor'] as String?;
          initial ??= cursor;
          if (cursor != null) expect(cursor, isNotEmpty);
          expect(seen.length, lessThanOrEqualTo(order.length));
          if (rows.isEmpty) expect(cursor, isNull);
        } while (cursor != null);
        expect(seen, order);
        expect(initial, isNotNull);
        final token = initial!;
        final continued = {...args, 'limit': 1, 'cursor': token};
        for (final bad in [0, 101]) {
          await me.invalid(tool, {...args, 'limit': bad});
        }
        await me.invalid(tool, {
          ...continued,
          'cursor': '${token.startsWith('A') ? 'B' : 'A'}${token.substring(1)}',
        });
        await other.invalid(tool, continued);
        if (personReads.contains(tool)) {
          await me.invalid(tool, {...continued, 'person_id': first});
        }
        if (tool == changes) {
          await me.invalid(tool, {
            ...continued,
            'since': '2021-06-01T00:00:00Z',
          });
          await me.invalid(tool, {
            ...continued,
            'until': '2024-12-01T00:00:00Z',
          });
        }
        if (tool == memberWebs) {
          await me.invalid(tool, {
            ...continued,
            'request_id': await me.people.createRequest(me.id, 'Other work'),
          });
        }
        await me.invalid(tool == children ? changes : children, {
          'cursor': token,
          'limit': 1,
          if (tool == children) 'since': _since,
        });
      },
    );
  }
}

void _statementCount(KnowledgeViewer Function() viewer, QueryCounter counter) {
  test(
    'one and twenty visible invitees require the same positive SQL statement count',
    () async {
      final me = viewer();
      final guests = [
        for (var i = 1; i <= 20; i++)
          await me.invitee('Guest $i', DateTime.utc(2023, 1, i)),
      ];
      // Positive control: an existing HTTP read must hit the instrumented DB.
      counter.reset();
      await me.person(guests.first);
      expect(counter.count, greaterThan(0), reason: 'Observe real server SQL');
      Future<int> measure(int limit) async {
        counter.reset();
        final page = await me.network(children, {'limit': limit});
        final count = counter.count;
        expect(personIds(page['children']), orderedEquals(guests.take(limit)));
        expect(count, greaterThan(0));
        return count;
      }

      await me.network(children);
      expect(await measure(20), await measure(1));
    },
  );
}
