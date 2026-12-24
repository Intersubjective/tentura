@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_cooperation_fixture.dart';
import '../mcp/mcp_knowledge_pg_fixture.dart';
import 'mcp_post_lifecycle_pg_fixture.dart';
import 'mcp_post_pg_fixture.dart' show peer;

Future<void> _check(
  Controls c,
  String post,
  bool pinned, {
  KnowledgeViewer? as,
}) async {
  final viewer = as ?? c.viewer;
  final app = requireJsonMap(
    await c.query('postSummary(id: "$post") { pinnedAt }', user: viewer.id),
  );
  final rows = await c.data.mcp.oauth.query(
    'SELECT pinned_at FROM public.beacon_pinned WHERE user_id=@user AND beacon_id=@id',
    {'user': viewer.id, 'id': post},
  );
  expect(rows, hasLength(pinned ? 1 : 0));
  // Compare the moment, not its text: offset and sub-millisecond formatting
  // may differ between the database driver and the two APIs.
  void shows(JsonObject output) {
    expect(output, contains('pinnedAt'));
    final shown = output['pinnedAt'];
    if (!pinned) return expect(shown, isNull);
    expect(shown, isA<String>());
    expect(
      DateTime.parse(shown! as String).millisecondsSinceEpoch,
      (rows.single.single! as DateTime).millisecondsSinceEpoch,
    );
  }

  shows(app);
  shows(await viewer.read('tentura_post_get', {'post_id': post}));
}

Future<void> main() async {
  final skip = await knowledgeHasuraSkipReason();
  await controlTests('personal_pins', (fixture) {
    test(
      'an addressee pins twice and unpins without changing Chat, mutes or the author’s pin',
      () async {
        final c = fixture();
        final member = await peer(c.data, 'Member');
        final stranger = await c.person('Outsider');
        final post = await publishedPost(c.data, [member]);
        final writer = await c.asUser(member, 'requests.write');
        final reader = await c.asUser(member, 'tentura.read');
        await c.seedPin(post, pinned: true);
        await appMuteSet(c.data, member, post);
        Future<JsonObject> effects() async => {
          'participants': await participants(c.data, post),
          'votes': await c.viewer.rows('vote_user'),
          'mutes': await c.viewer.rows('notification_beacon_mute'),
          'author': await c.query('postSummary(id: "$post") { pinnedAt }'),
          for (final user in [c.owner, member, stranger])
            user: await appChat(user, post),
        };
        final before = await effects();
        expect(before[member], isNotNull);
        expect(before[stranger], isNull);
        for (final tool in [pin, pin, unpin]) {
          expectApplied(
            await writer.call(tool, {
              'post_id': post,
              'operation_id': generateId('O'),
            }),
          );
          await _check(c, post, tool == pin, as: reader);
          await _check(c, post, true);
          expect(await effects(), before);
        }
      },
    );

    test('Post and routing mutes remain independent of pin changes', () async {
      final c = fixture();
      final post = await publishedPost(c.data, [
        await peer(c.data, 'Recipient'),
      ]);
      final args = {'post_id': post};
      for (final muted in [true, false]) {
        expectApplied(
          await c.write(
            muted ? 'tentura_post_mute' : 'tentura_post_unmute',
            args,
          ),
        );
        expectApplied(
          await c.write('tentura_routing_mute_set', {
            'slug': 'transport',
            'muted': muted,
          }),
        );
        expectApplied(await c.write(muted ? pin : unpin, args));
        expect(
          await muteRow(c.data, post, c.owner),
          muted ? isNotNull : isNull,
        );
        final tags = [if (muted) 'transport'];
        expect((await c.read('tentura_routing_mutes'))['slugs'], tags);
        expect(await c.query('myRoutingTags'), tags);
      }
    });

    test(
      'the Post menu and assistant see each other’s pins and unpins',
      () async {
        final c = fixture();
        final post = await publishedPost(c.data, [
          await peer(c.data, 'Recipient'),
        ]);
        final args = {'post_id': post};
        final saved = expectApplied(
          await c.write(pin, args, operation: 'save-post'),
        );
        await _check(c, post, true);
        final graph = await startKnowledgeHasura(c.data.mcp);
        final removed = await graph(c.viewer, '''
mutation {
        delete_beacon_pinned_by_pk(user_id:"${c.owner}",beacon_id:"$post") { beacon_id }
      }''');
        expect(
          removed['delete_beacon_pinned_by_pk'],
          containsPair('beacon_id', post),
        );
        await _check(c, post, false);
        expect(
          expectApplied(await c.write(pin, args, operation: 'save-post')),
          saved,
        );
        await _check(c, post, false);
        Future<JsonObject> add() => graph(c.viewer, '''
mutation {
        insert_beacon_pinned_one(object:{beacon_id:"$post"},on_conflict:{constraint:beacon_pinned_pkey}) { beacon_id }
      }''');
        final added = await add();
        expect(
          added['insert_beacon_pinned_one'],
          containsPair('beacon_id', post),
        );
        await _check(c, post, true);
        final cleared = expectApplied(
          await c.write(unpin, args, operation: 'clear-post'),
        );
        await _check(c, post, false);
        await add();
        expect(
          expectApplied(await c.write(unpin, args, operation: 'clear-post')),
          cleared,
        );
        await _check(c, post, true);
      },
      skip: skip,
      timeout: const Timeout(Duration(minutes: 3)),
    );

    test(
      'never addressed, removed and departed viewers get the unknown Post refusal',
      () async {
        final c = fixture();
        final stranger = await c.person('Stranger');
        final removed = await peer(c.data, 'Removed');
        final left = await peer(c.data, 'Left');
        final post = await publishedPost(c.data, [removed, left]);
        await appLeave(c.data, left, post);
        await c.data.mcp.oauth.query(
          'UPDATE public.beacon_participant SET room_access=5 WHERE beacon_id=@post AND user_id=@id',
          {'post': post, 'id': removed},
        );
        final before = await c.viewer.rows('beacon_pinned');
        for (final user in [stranger, removed, left]) {
          expect(await appChat(user, post), isNull);
          final actor = await c.asUser(user, 'requests.write');
          for (final tool in [pin, unpin]) {
            Future<JsonObject> refused(String id) async => expectMcpRefusal(
              await actor.call(tool, {
                'post_id': id,
                'operation_id': generateId('O'),
              }),
              'post_unavailable',
            );
            expect(await refused(post), await refused(generateId('B')));
            expect(await c.viewer.rows('beacon_pinned'), before);
          }
        }
      },
    );
  });
}
