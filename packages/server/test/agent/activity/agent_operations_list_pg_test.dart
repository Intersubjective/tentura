@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import 'agent_activity_pg_fixture.dart';

Future<void> main() => registerGrantTests('activity_list', (fixture) {
  test(
    'the owner pages through one grant newest first without gaps or repeats',
    () async {
      final api = fixture();
      final jwt = await api.humanJwt();
      final grant = await api.seedGrant();
      final other = await api.seedGrant();
      const count = 201;
      // Distinct timestamps; lexical replay-key order is not time order.
      for (final id in [grant, other]) {
        await api.oauth.query(
          '''
INSERT INTO public.agent_operation
  (grant_id, tool, operation_id, args_hash, state, result, fence, created_at, updated_at)
SELECT @grant::uuid, 'tentura_profile_update', @prefix || i, repeat('a',64),
       'done', '{}', 1, now() - i * interval '1 second', now() - i * interval '1 second'
FROM generate_series(1, @count::int) i
''',
          {
            'grant': id,
            'prefix': id == grant ? 'edit-' : 'other-',
            'count': id == grant ? count : 1,
          },
        );
      }
      final keys = <Object?>[];
      final ids = <String>{};
      final cursors = <String>{};
      String? cursor;
      do {
        final page = await api.activity(jwt, grant, cursor: cursor);
        final items = jsonRows(page['items']);
        expect(items, isNotEmpty);
        for (final row in items) {
          final id = row['id']! as String;
          expect(id, isNotEmpty);
          expect(ids.add(id), isTrue, reason: 'duplicate activity id $id');
          keys.add(row['operationId']);
        }
        expect(keys.length, lessThanOrEqualTo(count));
        expect(page, contains('nextCursor'));
        cursor = page['nextCursor'] as String?;
        if (keys.length == count) expect(cursor, isNull);
        if (cursor != null) {
          expect(cursor, isNotEmpty);
          expect(cursors.add(cursor), isTrue, reason: 'cursor repeated');
        }
      } while (cursor != null);
      expect(cursors, isNotEmpty, reason: 'the history must span pages');
      expect(keys, [for (var i = 1; i <= count; i++) 'edit-$i']);
    },
  );

  test('draft creations identify their own Request and title', () async {
    final api = fixture();
    final writer = await api.writerFor(requestScopes);
    final jwt = await api.humanJwt();
    final expected = <String, JsonObject>{};
    for (final (key, title) in [
      ('prepare-books', 'Library books'),
      ('prepare-bike', 'Bike repair'),
    ]) {
      final result = expectApplied(
        await writer.call(draftTool, key, {'title': title}),
      );
      final output = result['structuredContent']! as JsonObject;
      final id = output['request_id']! as String;
      expect((await writer.row(id))['title'], title);
      expected[key] = {'entityId': id, 'name': title};
    }
    final page = await api.activity(jwt, writer.grant.id, names: true);
    await api.captureActivity('drafts', jwt, writer.grant.id);
    final items = jsonRows(page['items']);
    expect(
      items.map((item) => item['operationId']),
      unorderedEquals(expected.keys),
    );
    for (final item in items) {
      expect(item['tool'], draftTool);
      expect(item['undoable'], isTrue);
      expect(item['effects'], [expected[item['operationId']]]);
    }
  });

  test('draft history follows the current title after publication', () async {
    final api = fixture();
    final writer = await api.writerFor(requestScopes);
    final id = await writer.createDraft();
    expectApplied(
      await writer.call('tentura_request_publish', 'publish-books', {
        'request_id': id,
      }),
    );
    const title = 'Return library books';
    await api.oauth.query(
      'UPDATE public.beacon SET title = @title WHERE id = @id',
      {'id': id, 'title': title},
    );
    final page = await api.activity(
      await api.humanJwt(),
      writer.grant.id,
      names: true,
    );
    final draft = jsonRows(page['items']).singleWhere(
      (item) => item['tool'] == draftTool,
    );
    expect(draft['effects'], [
      {'entityId': id, 'name': title},
    ]);
  });

  test(
    'the cursor after 50 newer operations returns only the named oldest draft',
    () async {
      final api = fixture();
      final jwt = await api.humanJwt();
      final writer = await api.writerFor(requestScopes);
      final grant = writer.grant.id;
      final request = await writer.createDraft();
      final oldest = await api.onlyOperation(jwt, grant, draftTool);
      await PeopleReadPgFixture(api).ownerWrite(
        grantOwner,
        '''
WITH contacts AS (
  INSERT INTO public.phantom (id, owner_id, display_name)
  SELECT 'PH' || lpad(i::text, 12, '0'), @owner, 'Contact ' || (i + 1)
  FROM generate_series(1, 50) i
  RETURNING id
), edits AS (
  SELECT id, right(id, 2)::int AS i FROM contacts
)
INSERT INTO public.agent_operation
  (grant_id, tool, operation_id, args_hash, state, result, fence, created_at, updated_at)
SELECT @grant::uuid, 'tentura_person_update', 'edit-' || i, repeat('a',64),
       'done', jsonb_build_object('person_id', id), 1,
       now() + i * interval '1 second', now() + i * interval '1 second'
FROM edits
''',
        {'grant': grant, 'owner': grantOwner},
      );
      final first = await api.activity(jwt, grant);
      expect(jsonRows(first['items']).map((item) => item['operationId']), [
        for (var i = 50; i > 0; i--) 'edit-$i',
      ]);
      final cursor = first['nextCursor'] as String?;
      expect(cursor, allOf(isA<String>(), isNotEmpty));
      final last = await api.activity(
        jwt,
        grant,
        cursor: cursor,
        names: true,
      );
      await api.captureActivity('history', jwt, grant, nextCursor: cursor);
      expect(last, containsPair('nextCursor', isNull));
      final items = jsonRows(last['items']);
      expect(items, [containsPair('id', oldest['id'])]);
      expect(items.single['effects'], [
        {'entityId': request, 'name': 'Move the donated books'},
      ]);
    },
  );

  test('revoking a grant preserves the owner’s activity history', () async {
    final api = fixture();
    final writer = await api.writerFor(requestScopes);
    await writer.createDraft();
    final jwt = await api.humanJwt();
    final grant = writer.grant.id;
    await api.expectMutationSuccess(
      jwt,
      revokeGrant(grant),
      'agentGrantRevoke',
    );
    expect((await api.grantFor(jwt, grant))['revoked'], isTrue);
    final item = await api.onlyOperation(jwt, grant, draftTool);
    expect(item['operationId'], 'prepare-books');
  });

  group('person names in activity', () {
    const tool = 'tentura_person_update';
    const oldName = 'Juniper Winter';
    const newName = 'Juniper Summer';
    late String jwt;
    late String person;
    late String grant;

    setUp(() async {
      final api = fixture();
      jwt = await api.humanJwt();
      person = await PeopleReadPgFixture(api).createPhantom(grantOwner, 'June');
      final writer = await api.writerFor(['people.write']);
      grant = writer.grant.id;
      expectApplied(
        await writer.call(tool, 'edit-contact', {
          'person_id': person,
          'name': oldName,
        }),
      );
    });

    Future<void> expectName(String name) async {
      final item = await fixture().onlyOperation(jwt, grant, tool, names: true);
      expect(item['operationId'], 'edit-contact');
      expect(jsonRows(item['effects']), [
        allOf(containsPair('entityId', person), containsPair('name', name)),
      ]);
    }

    test(
      'a rename is reflected at read time without storing names in operations or effects',
      () async {
        final api = fixture();
        Future<void> checkStorage() async {
          final rows = await api.storedActivity(grant);
          expect(rows, hasLength(2));
          expect(rows.join(), contains(person));
          for (final name in ['June', oldName, newName]) {
            expect(rows.join(), isNot(contains(name)));
          }
        }

        await checkStorage();
        await api.expectMutationSuccess(
          jwt,
          'mutation { phantomUpdate(id: "$person", name: "$newName") }',
          'phantomUpdate',
        );
        await expectName(newName);
        await checkStorage();
      },
    );

    test(
      'phantom effects distinguish live people from deletions without fallback copy',
      () async {
        Future<void> expectEffect({required bool removed}) async {
          final result = await fixture().graphqlSuccess(jwt, '''
{
  agentOperations(grantId: "$grant") {
    items { operationId effects { entityId name removed } }
  }
}
''', 'agentOperations');
          final item = jsonRows((result! as JsonObject)['items']).single;
          expect(item['operationId'], 'edit-contact');
          expect(item['effects'], [
            {
              'entityId': person,
              'name': removed ? null : oldName,
              'removed': removed,
            },
          ]);
        }

        await expectEffect(removed: false);
        await fixture().expectMutationSuccess(
          jwt,
          'mutation { phantomDelete(id: "$person") }',
          'phantomDelete',
        );
        await expectEffect(removed: true);
      },
    );
  });
});
