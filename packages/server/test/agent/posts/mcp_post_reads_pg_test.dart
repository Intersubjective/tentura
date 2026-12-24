@Tags(['pg'])
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/main_db_pool.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../support/query_counter.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';
import '../requests/mcp_request_draft_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import 'mcp_post_pg_fixture.dart';

Future<void> main() async {
  await registerPostTests('post_views', (fixture) {
    late RequestPgFixture data;
    late PeopleReadPgFixture people;
    setUp(() async {
      data = fixture();
      people = PeopleReadPgFixture(data.mcp);
    });

    test(
      'only read grants advertise Post views and only write grants advertise the composer',
      () async {
        Future<Set<Object?>> tools(String token) async => {
          for (final tool in listedMcpTools(
            await listMcpTools(data.mcp.probe, token),
          ))
            tool['name'],
        };
        final read = await tools(await postReadToken(data, data.owner));
        final write = await tools(data.grant.token);
        for (final tool in [getTool, listTool, recipientsTool]) {
          expect(read, contains(tool));
          expect(write, isNot(contains(tool)));
        }
        for (final tool in [draftTool, publishTool]) {
          expect(write, contains(tool));
          expect(read, isNot(contains(tool)));
        }
      },
    );

    test(
      'a draft audience matches the delivery gate and excludes blocked, self and private people',
      () async {
        final id = await seedPost(data);
        final sam = await peer(data, 'Sam');
        final lee = await peer(data, 'Lee');
        final hidden = await peer(data, 'Hidden');
        await block(data, hidden);
        final phantom = await people.createPhantom(
          data.owner,
          'Private contact',
        );
        final token = await postReadToken(data, data.owner);
        final result = readToolOutput(
          await readTool(data, token, recipientsTool, {'post_id': id}),
        );
        final audience = jsonRows(result['items']);
        await expectPrivateDraft(data, id);

        // checkPostForward requires an open Post. Publish to nobody via the app
        // so the very same Post is open, with its audience still untouched.
        await appPublish(data, id);
        final expected = <String>[];
        for (final user in [sam, lee, hidden]) {
          try {
            await getIt<ForwardCase>().checkPostForward(
              senderId: data.owner,
              beaconId: id,
              recipientIds: [user],
            );
            expected.add(user);
          } on UnauthorizedException {
            // Not an eligible recipient for this principal.
          }
        }
        expect(expected, unorderedEquals([sam, lee]));
        expect(audience.map((item) => item['id']), unorderedEquals(expected));
        expect(
          {
            for (final item in audience)
              item['id']: readTextOf(item['displayName']),
          },
          {sam: 'Sam', lee: 'Lee'},
        );
        expect(
          result.toString(),
          allOf(isNot(contains(phantom)), isNot(contains(hidden))),
        );
      },
    );

    test('another author’s Post does not expose a recipient picker', () async {
      final id = await seedPost(
        data,
        author: await people.createUser('Author'),
      );
      await expectMissing(
        data,
        await postReadToken(data, data.owner),
        recipientsTool,
        id,
      );
    });

    test('the author sees the app summary for an unpublished draft', () async {
      final id = await seedPost(data);
      await expectPrivateDraft(data, id);
      await expectSummaryParity(data, data.owner, id);
    });

    for (final author in [true, false]) {
      final role = author ? 'author' : 'direct addressee';
      test('the $role sees the app summary for a text-only Post', () async {
        final id = await seedPost(data);
        final recipient = await peer(data, 'Reader');
        await appPublish(data, id, [recipient]);
        final viewer = author ? data.owner : recipient;
        final gql = (await expectSummaryParity(data, viewer, id)).gql;
        expect(gql['authorId'], data.owner);
        expect(gql['forwardedById'], isNull);
        expect(gql['rootImageCount'], 0);
        expect(gql['expiresAt'], isNotNull);
      });
    }

    test(
      'the viewer sees the app author, forwarder, image preview and expiry on a relayed Post',
      () async {
        final id = await seedPost(data);
        final sender = await peer(data, 'Relay');
        final reader = await people.createUser('Addressee');
        await people.voteFor(sender, reader);
        await people.voteFor(reader, sender);
        final published = await appPublish(data, id, [sender]);
        await getIt<ForwardCase>().forward(
          senderId: sender,
          beaconId: id,
          recipientIds: [reader],
        );
        // Existing app media can be read as a summary; no agent upload involved.
        await data.mcp.oauth.query(
          '''
WITH photo AS (
  INSERT INTO public.image (id, author_id) VALUES (gen_random_uuid(), @owner) RETURNING id
)
INSERT INTO public.beacon_room_message_attachment (id, message_id, kind, image_id, position)
SELECT @attachment, @root, 1, id, 0 FROM photo
''',
          {
            'owner': data.owner,
            'attachment': generateId('A'),
            'root': published['rootMessageId'],
          },
        );
        for (final viewer in [reader, data.owner]) {
          final gql = (await expectSummaryParity(data, viewer, id)).gql;
          expect(gql['authorId'], data.owner);
          expect(gql['forwardedById'], viewer == reader ? sender : isNull);
          expect(gql['rootImageCount'], 1);
          expect(gql['rootImageUrls'], hasLength(1));
          expect(gql['expiresAt'], isNotNull);
        }
      },
    );

    test(
      'a non-addressee cannot distinguish a published Post from a missing ID',
      () async {
        final id = await seedPost(data);
        final stranger = await people.createUser('Non-member');
        await appPublish(data, id, [await peer(data, 'Invited')]);
        expect(await summary(data, stranger, id), isNull);
        await expectMissing(
          data,
          await postReadToken(data, stranger),
          getTool,
          id,
        );
      },
    );

    test(
      'a single large page matches myPosts without other people’s private Posts',
      () async {
        final viewer = await peer(data, 'Member');
        final own = await seedPost(data, author: viewer);
        final received = await seedPost(data);
        await appPublish(data, received, [viewer]);
        await seedPost(data);
        await appPublish(data, await seedPost(data));
        final addressedElsewhere = await seedPost(data);
        await appPublish(data, addressedElsewhere, [
          await peer(data, 'Other reader'),
        ]);
        final ids = await myPosts(data, viewer);
        expect(ids, unorderedEquals([own, received]));

        final result = readToolOutput(
          await readTool(data, await postReadToken(data, viewer), listTool, {
            'limit': 50,
          }),
        );
        final rows = jsonRows(result['items']);
        final listed = rows.map((item) => item['post_id']);
        expect(listed, isNot(contains(addressedElsewhere)));
        expect(listed, unorderedEquals(ids));
        expect(result, containsPair('nextCursor', isNull));
      },
    );

    test(
      'one-item pages cover the app’s authored and received Posts exactly once',
      () async {
        final viewer = await peer(data, 'Member');
        final own = await seedPost(data, author: viewer);
        final received = await seedPost(data);
        await appPublish(data, received, [viewer]);
        await seedPost(data); // the other author's private draft
        final ids = await myPosts(data, viewer);
        expect(ids, unorderedEquals([own, received]));
        final token = await postReadToken(data, viewer);
        Future<JsonObject> page([String? cursor]) async => readToolOutput(
          await readTool(data, token, listTool, {
            'limit': 1,
            'cursor': ?cursor,
          }),
        );
        final first = await page();
        expect(first['nextCursor'], isNotEmpty);
        final second = await page(first['nextCursor']! as String);
        expect(second, containsPair('nextCursor', isNull));
        final seen = <Object?>[];
        for (final result in [first, second]) {
          final rows = jsonRows(result['items']);
          expect(rows, hasLength(1));
          seen.add(rows.single['post_id']);
        }
        expect(seen, unorderedEquals(ids));
      },
    );
  });

  final counter = QueryCounter();
  await McpPgFixture.register(
    'post_list_cost',
    beforeStart: () async {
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
    (fixture) {
      test(
        'listing fifty Posts costs the same number of SQL statements as one',
        () async {
          final api = fixture();
          final people = PeopleReadPgFixture(api);
          final author = await people.createUser('Book club');
          final token = await people.token(author);
          final ids = List.generate(50, (_) => generateId('B'));
          Future<void> seed(List<String> batch) => api.oauth.query(
            '''
INSERT INTO public.beacon (id, user_id, title, description, kind, status, forward_policy, is_discoverable)
SELECT id, @author, '', 'Reading circle', 1, 3, 1, false FROM unnest(@ids::text[]) AS posts(id)
''',
            {'author': author, 'ids': TypedValue(Type.textArray, batch)},
          );
          Future<int> measure(List<String> expected) async {
            counter.reset();
            final response = await callPeopleReadTool(api, token, listTool, {
              'limit': 50,
            });
            final count = counter.count;
            final items = jsonRows(readToolOutput(response)['items']);
            expect(items.map((r) => r['post_id']), unorderedEquals(expected));
            expect(count, greaterThan(0));
            return count;
          }

          final first = [ids.first];
          await seed(first);
          await measure(first); // warm the principal and connection
          final one = await measure(first);
          await seed(ids.sublist(1));
          expect(await measure(ids), one);
        },
      );
    },
  );
}
