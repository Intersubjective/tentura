@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/env.dart';

import '../mcp/mcp_refusal_fixture.dart';
import 'mcp_fact_fixture.dart';

Future<List<Object?>> _app(KnowledgeViewer who, {String? exclude}) async {
  final rows = jsonRows(
    await who.graph(
      'BeaconFactCardSearch',
      'BeaconFactCardSearch(query:"orchard" ${exclude == null ? '' : ',excludeBeaconId:"$exclude"'}) { factCardId }',
    ),
  );
  return rows.map((r) => r['factCardId']).toList();
}

Future<List<Object?>> _search(KnowledgeViewer who, {String? exclude}) async {
  final result = await who.read(factSearch, {
    'query': 'orchard',
    'exclude_request_id': ?exclude,
  });
  return jsonRows(result['items']).map((r) => r['factCardId']).toList();
}

Future<void> main() => McpPgFixture.register('fact_search', (fixture) {
  test(
    'search preserves GraphQL order across Requests, Posts and own drafts with optional exclusion',
    () async {
      final api = fixture();
      final room = await FactRoom.create(api);
      final who = await factReader(api, room.author);
      final first = await room.pin('Orchard gate');
      final ids = [first];
      for (final post in [false, true]) {
        final draft = await FactRoom.create(
          api,
          owner: who.id,
          post: post,
          draft: true,
        );
        ids.add(await draft.copyIn(first));
      }
      final post = await FactRoom.create(api, owner: who.id, post: true);
      ids.add(await post.pin('Orchard hours'));
      final all = await _app(who);
      final rest = await _app(who, exclude: room.id);
      expect(all, unorderedEquals(ids));
      expect(rest, unorderedEquals(ids.skip(1)));
      expect(await _search(who), all);
      expect(await _search(who, exclude: room.id), rest);
    },
  );

  test('fact search caps results at the first 30 authorized matches', () async {
    final room = await FactRoom.create(fixture());
    final who = await factReader(fixture(), room.author);
    for (var i = 0; i < 32; i++) {
      await room.pin('Orchard plot $i');
    }
    final expected = await _app(who);
    expect(expected, hasLength(30));
    expect(await _search(who), expected);
  });

  test('short and private-only queries reveal no more than a miss', () async {
    final room = await FactRoom.create(fixture());
    final who = await factReader(fixture(), await room.invite(member: false));
    await room.pin('Open garden');
    final hidden = await room.pin('Private hothouse', visibility: 1);
    for (final query in ['O', 'hothouse', 'unmatched']) {
      final reply = await who.call(factSearch, {'query': query});
      final result = readToolOutput(reply);
      expect(jsonRows(result['items']), isEmpty);
      expect(result['nextCursor'], isNull);
      absent(reply.body, [hidden, 'Private hothouse', room.id]);
      expect(
        reply.body,
        isNot(
          matches(
            RegExp(
              'hidden|redacted|restricted|inaccessible|privateHits|omittedHits|filteredOut',
              caseSensitive: false,
            ),
          ),
        ),
        reason: 'A miss must not signal withheld hits, even in nested metadata',
      );
      for (final key in [
        'count',
        'total',
        'totalCount',
        'hitCount',
        'matchCount',
      ]) {
        expect(result[key], anyOf(isNull, 0), reason: key);
      }
      expect(result['hasMore'], anyOf(isNull, isFalse));
    }
  });

  test(
    'MCP accepts the full per-user search allowance and limits only the exhausted user',
    () async {
      final room = await FactRoom.create(fixture());
      final who = await factReader(fixture(), room.author);
      final fact = await room.pin('Orchard path');
      final limit = getIt<Env>().factSearchRateMax;
      expect(limit, isPositive);
      for (var i = 0; i < limit; i++) {
        expect(await _search(who), [fact]);
      }
      expectMcpRefusal(
        await who.call(factSearch, {'query': 'orchard'}),
        'rate_limited',
      );
      final other = await factReader(fixture(), await room.invite());
      expect(await _search(other), [fact]);
    },
  );
});
