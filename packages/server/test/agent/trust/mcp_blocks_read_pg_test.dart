@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_cooperation_fixture.dart';
import '../requests/mcp_request_draft_pg_fixture.dart' show refusalOf;

Future<void> main() => controlTests('blocks_read', (fixture) {
  test(
    'direct and inherited pages match the app and never cross accounts',
    () async {
      final c = fixture();
      final own = await c.cascade();
      final other = await c.person('Other blocker');
      final foreign = await c.cascade(user: other);
      final extra = await c.person('Another direct block');
      await c.appBlock(extra);
      await c.appBlock(await c.person('Their second block'), user: other);
      final direct = await c.appBlocks();
      final indirect = await c.appInherited(own.origin);
      expect(direct.map((r) => r['id']), unorderedEquals([own.origin, extra]));
      expect(
        indirect.map((r) => r['id']),
        unorderedEquals([own.keep, own.release]),
      );
      final reader = await c.asUser(other, 'tentura.read');
      final before = await c.blockState();
      for (final tool in [blocks, inherited]) {
        JsonObject args(String origin) => {
          'limit': 1,
          if (tool == inherited) 'origin_id': origin,
        };
        final expected = tool == blocks ? direct : indirect;
        String? cursor;
        final seen = <JsonObject>[];
        for (var i = 0; i < expected.length; i++) {
          final page = await c.read(tool, {
            ...args(own.origin),
            'cursor': ?cursor,
          });
          final item = jsonRows(page['items']).single;
          seen.add({...item, 'displayName': readTextOf(item['displayName'])});
          cursor = page['nextCursor'] as String?;
          expect(cursor, i == 0 ? isNotEmpty : isNull);
        }
        expect(seen, unorderedEquals(expected));
        final theirs = await reader.read(tool, args(foreign.origin));
        expect(jsonRows(theirs['items']), hasLength(1));
        expect(theirs['nextCursor'], isNotEmpty);
        refusalOf(
          await c.viewer.call(tool, {
            ...args(own.origin),
            'cursor': theirs['nextCursor'],
          }),
        );
      }
      for (final id in [foreign.origin, generateId('U')]) {
        expect((await c.read(inherited, {'origin_id': id}))['items'], isEmpty);
      }
      expect(await c.blockState(), before);
      await c.appUnblock(extra);
      expect(await c.blockItems(blocks), await c.appBlocks());
      expect((await c.blockItems(blocks)).single['id'], own.origin);
      await c.appBlock(extra);
      expect(await c.blockItems(blocks), unorderedEquals(await c.appBlocks()));
      expect(await c.blockItems(blocks), hasLength(2));
    },
  );
});
