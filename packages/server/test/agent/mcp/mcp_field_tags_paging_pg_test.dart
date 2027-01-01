@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_field_tags_fixture.dart';

final actor = LifecycleActors();

Future<void> main() => fieldTests('field_pages', actor, (owner) {
  for (final (tool, collection, key) in [
    (fieldItems, 'items', 'id'),
    (fieldSearch, 'requests', 'id'),
    (fieldSearch, 'people', 'id'),
    (fieldHidden, 'items', 'targetId'),
    (memberships, 'members', 'personId'),
    (autoMembers, 'personIds', ''),
    (snapshots, 'snapshots', 'id'),
  ]) {
    test(
      '$tool returns each $collection row once at the advertised page boundary and rejects foreign cursors and oversized pages',
      () async {
        final me = owner();
        final tools = listedMcpTools(
          await listMcpTools(me.mcp.probe, me.token),
        );
        final listed = tools.where((t) => t['name'] == tool);
        expect(listed, hasLength(1), reason: 'Missing $tool');
        final schema = listed.single['inputSchema']! as JsonObject;
        final properties = schema['properties']! as JsonObject;
        expect(properties, contains('cursor'));
        final limit = (properties['limit']! as JsonObject)['maximum'];
        // A favourite plus twenty rolling history slots are all that survive.
        expect(limit, inInclusiveRange(1, tool == snapshots ? 20 : 100));
        final max = limit! as int;
        final args = <String, Object?>{'limit': max};
        final expected = <String>[];
        switch (tool) {
          case fieldSearch when collection == 'people':
            args['query'] = 'Festival';
            // Names sort in the opposite order to insertion. Blocked matches
            // sort ahead of the visible ones and must not consume any slots.
            for (var i = max; i >= 0; i--) {
              final suffix = i.toString().padLeft(3, '0');
              expected.insert(0, await me.mutual('Festival helper $suffix'));
              final blocked = await me.mutual('Festival guest $suffix');
              await me.blockedBy(blocked);
            }
            final app = appResult<JsonObject>(
              await me.graph(
                'fieldSearch',
                'fieldSearch(query: "Festival", context: "") { people { id } }',
              ),
            );
            expect(ids(app['people']), expected.take(20).toList());
          case fieldItems:
          case fieldSearch:
          case fieldHidden:
            if (tool == fieldItems) {
              args.addAll({'person_id': me.id, 'bucket': 'active'});
            }
            if (tool == fieldSearch) args['query'] = 'Festival';
            final author = tool == fieldHidden
                ? await me.mutual('Author')
                : me.id;
            for (var i = 0; i <= max; i++) {
              final id = tool == fieldHidden
                  ? await me.discoverableRequest(author, 'Festival')
                  : await me.people.createRequest(author, 'Festival');
              // Active items, search hits and hides are newest first.
              expected.insert(0, id);
              if (tool == fieldHidden) {
                expect(
                  await me.mutate(
                    'fieldHide',
                    'targetKind: 0, targetId: "$id", duration: "DAY"',
                  ),
                  isTrue,
                );
              }
            }
          case memberships:
            final tag = await me.people.createTag(me.id, 'Crew');
            args['tag_id'] = tag;
            for (var i = 0; i <= max; i++) {
              final person = await me.people.createPhantom(me.id, 'Helper $i');
              await me.people.tagPhantom(me.id, tag, person);
              expected.add(person);
            }
            final app = (await me.appMemberships()).single;
            expect(app['tagId'], tag);
            final order = (app['personIds']! as List).cast<String>();
            expect(order.toSet(), expected.toSet());
            expected
              ..clear()
              ..addAll(order);
          case autoMembers:
            args['kind'] = 0;
            for (var i = 0; i <= max; i++) {
              expected.add(await me.mutual('Helper $i'));
            }
            final app = appResult<List<Object?>>(
              await me.graph(
                'personAutoTagMembers',
                'personAutoTagMembers(kind: 0)',
              ),
            );
            expect(app.toSet(), expected.toSet());
            expected
              ..clear()
              ..addAll(app.cast<String>());
          case snapshots:
            final person = await me.people.createPhantom(me.id, 'Helper');
            await me.appPlace(person, 1, 2);
            for (var i = 0; i <= max; i++) {
              final row = appResult<JsonObject>(
                await me.mutate(
                  'constellationLayoutSnapshotSave',
                  'kind: ${i == 0 ? 0 : 1}, reason: 0, clientOpId: "save-$i"',
                  '{ id }',
                ),
              );
              // The favourite precedes history, which is newest first.
              expected.insert(i == 0 ? 0 : 1, row['id']! as String);
            }
        }
        expect(expected.toSet(), hasLength(max + 1));
        List<String> pageIds(JsonObject page) => key.isEmpty
            ? (page[collection]! as List<Object?>).cast<String>()
            : ids(page[collection], key);
        expectMcpError(
          await me.call(tool, {...args, 'limit': max + 1}),
          -32602,
        );
        final first = await me.read(tool, args);
        expect(pageIds(first), hasLength(max));
        final cursor = first['nextCursor'];
        expect(cursor, allOf(isA<String>(), isNotEmpty));
        final next = {...args, 'cursor': cursor};
        final last = await me.read(tool, next);
        expect(pageIds(last), hasLength(1));
        if (tool == fieldHidden) {
          for (final row in [
            ...jsonRows(first['items']),
            ...jsonRows(last['items']),
          ]) {
            expect(row['expiresAt'], isA<String>());
            expect(
              DateTime.parse(
                row['expiresAt']! as String,
              ).difference(DateTime.parse(row['hiddenAt']! as String)),
              const Duration(hours: 24),
            );
          }
        }
        expect(last, containsPair('nextCursor', null));
        expect([
          ...pageIds(first),
          ...pageIds(last),
        ], orderedEquals(expected));
        expect(pageIds(await me.read(tool, args)), pageIds(first));
        expect(pageIds(await me.read(tool, next)), pageIds(last));
        if (tool == fieldSearch && collection == 'people') {
          final requests = <String>[];
          for (var i = 0; i <= max; i++) {
            requests.insert(
              0,
              await me.people.createRequest(me.id, 'Festival'),
            );
          }
          await _checkMixedSearch(me, args, expected, requests);
        }
        final other = await actor(me.mcp, 'Other', allScopes: true);
        // Replay the unmodified request as well as a selector that is valid
        // for the new principal, so an unavailable tag cannot mask a leak.
        expectMcpError(await other.call(tool, next), -32602);
        final otherArgs = {...args};
        if (tool == memberships) {
          otherArgs['tag_id'] = await other.people.createTag(other.id, 'Crew');
        }
        if (tool == fieldItems) otherArgs['person_id'] = other.id;
        expect(pageIds(await other.read(tool, otherArgs)), isEmpty);
        if (tool == memberships || tool == fieldItems) {
          expectMcpError(
            await other.call(tool, {...otherArgs, 'cursor': cursor}),
            -32602,
          );
        }
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }
});

// A search may bound each section or the whole response. In either case
// a busy section must neither starve nor repeat rows from the other one.
Future<void> _checkMixedSearch(
  KnowledgeViewer me,
  JsonObject args,
  List<String> people,
  List<String> requests,
) async {
  final limit = args['limit']! as int;
  final seenPeople = <String>[];
  final seenRequests = <String>[];
  final cursors = <String>{};
  String? cursor;
  bool? perSection;
  do {
    final page = await me.read(fieldSearch, {...args, 'cursor': ?cursor});
    final peers = ids(page['people']);
    final cards = ids(page['requests']);
    expect(ids(page['posts']), isEmpty);
    perSection ??= peers.length + cards.length > limit;
    if (perSection) {
      expect(peers, people.skip(seenPeople.length).take(limit).toList());
      expect(cards, requests.skip(seenRequests.length).take(limit).toList());
    } else {
      final remaining =
          people.length +
          requests.length -
          seenPeople.length -
          seenRequests.length;
      expect(peers.length + cards.length, remaining.clamp(1, limit));
    }
    seenPeople.addAll(peers);
    seenRequests.addAll(cards);
    expect(seenPeople.length, lessThanOrEqualTo(people.length));
    expect(seenRequests.length, lessThanOrEqualTo(requests.length));
    expect(page, contains('nextCursor'));
    cursor = page['nextCursor'] as String?;
    if (cursor != null) {
      expect(cursor, isNotEmpty);
      expect(cursors.add(cursor), isTrue);
      expect(cursors.length, lessThan(people.length + requests.length));
    }
  } while (cursor != null);
  expect(seenPeople, orderedEquals(people));
  expect(seenRequests, orderedEquals(requests));
}
