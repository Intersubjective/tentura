@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import '../mcp/mcp_people_read_pg_fixture.dart' show callPeopleReadTool;
import '../mcp/mcp_refusal_fixture.dart';
import '../mcp/mcp_tool_error_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';
import 'mcp_forward_reads_fixture.dart';

Future<void> main() => forwardTests('forward_pages', (fixture) {
  test(
    'two-edge pages reconstruct the full chronological tree across tied times and descending ids',
    () async {
      final g = fixture();
      final full = await g.read(g.anna, treeTool);
      expect(jsonRows(full['items']).map((row) => row['id']), g.live);
      expect(full, containsPair('nextCursor', null));
      expect(await walk(g, g.anna, treeTool, size: 2, count: 6), full['items']);
    },
  );

  test(
    'newest-first source pages preserve the suggested author on the last page',
    () async {
      final g = fixture();
      final middle = await g.edge(g.raf, g.boris, 7, prefix: '1');
      final first = await g.edge(g.kim, g.boris, 8, prefix: 'e');
      final newest = await g.edge(g.vera, g.boris, 9, prefix: '4');
      final rows = await walk(g, g.boris, inboundTool, size: 1, count: 4);
      expect(rows.map((row) => row['edgeId']), [newest, first, middle, g.ab]);
      expect(rows.map((row) => row['isSuggestedSource']), [
        false,
        false,
        false,
        true,
      ]);
      expect(rows, (await g.read(g.boris, inboundTool))['items']);
    },
  );

  test('both reads default to fifty and accept up to one hundred', () async {
    final g = fixture();
    final extra = <String>[];
    for (var i = 0; i < 50; i++) {
      extra.add(await g.edge(await g.person('Source $i'), g.boris, 10 + i));
    }
    for (final tool in forwardReads) {
      final expected = tool == treeTool
          ? [...g.live, ...extra]
          : [...extra.reversed, g.ab];
      final key = tool == treeTool ? 'id' : 'edgeId';
      final first = await g.read(g.boris, tool);
      expect(
        jsonRows(first['items']).map((row) => row[key]),
        expected.take(50),
      );
      expect(first['nextCursor'], isNotEmpty);
      final all = await g.read(g.boris, tool, {'limit': 100});
      expect(jsonRows(all['items']).map((row) => row[key]), expected);
      expect(all, containsPair('nextCursor', null));
    }
  });

  for (final tool in forwardReads) {
    test(
      '$tool rejects invalid sizes, cross-request, cross-grant and cross-tool cursors and cancelled anchors',
      () async {
        final g = fixture();
        final otherTool = tool == treeTool ? inboundTool : treeTool;
        final recent = await g.edge(g.raf, g.boris, 7, parent: g.ar);
        const args = {'limit': 1};
        final first = await g.read(g.boris, tool, args);
        final anchor = tool == treeTool ? g.ab : recent;
        final key = tool == treeTool ? 'id' : 'edgeId';
        expect(jsonRows(first['items']).single[key], anchor);
        expect(first['nextCursor'], isNotEmpty);
        final next = {...args, 'cursor': first['nextCursor']};
        for (final limit in [0, 101]) {
          expectMcpError(await g.call(g.boris, tool, {'limit': limit}), -32602);
        }
        final other = await g.people.createRequest(g.anna, 'Another delivery');
        await g.edge(g.anna, g.boris, 0, request: other);
        final otherPage = await g.read(g.boris, tool, {'request_id': other});
        expect(otherPage['items'], isNotEmpty);
        expectMcpError(
          await g.call(g.boris, tool, {...next, 'request_id': other}),
          -32602,
        );
        expect((await g.read(g.boris, otherTool))['items'], isNotEmpty);
        final foreign = await g.call(g.boris, otherTool, next);
        expectMcpError(foreign, -32602);
        final second = await g.freshToken(g.boris);
        final grants = await g.api.oauth.query(
          'SELECT id FROM public.agent_grant WHERE user_id = @viewer',
          {'viewer': g.boris},
        );
        expect(grants, hasLength(2));
        final allowed = readToolOutput(
          await callPeopleReadTool(g.api, second, tool, {
            'request_id': g.id,
            ...args,
          }),
        );
        expect(allowed['items'], first['items']);
        expectMcpError(
          await callPeopleReadTool(g.api, second, tool, {
            'request_id': g.id,
            ...next,
          }),
          -32602,
        );
        expect((await g.read(g.boris, tool, next))['items'], isNotEmpty);
        await g.cancel(anchor);
        // The other live source still grants access. Only the cursor is stale.
        expect((await g.read(g.boris, tool))['items'], isNotEmpty);
        final stale = await g.call(g.boris, tool, next);
        final body = jsonDecode(stale.body) as JsonObject;
        final staleReason = matches(RegExp('stale', caseSensitive: false));
        if (body['error'] case final JsonObject error) {
          expectMcpError(stale, -32602);
          final invalid = (jsonDecode(foreign.body) as JsonObject)['error'];
          expect(error, isNot(equals(invalid)));
          expect(error['message'], staleReason);
        } else {
          // A documented tool refusal can also identify the stale cursor.
          final result = body['result']! as JsonObject;
          final details = toolErrorDetails(result);
          final code = details['code']! as String;
          expectMcpRefusal(stale, code);
          expect(code, staleReason);
        }
      },
    );

    test(
      '$tool rechecks Request access before serving a continuation',
      () async {
        final g = fixture();
        await g.edge(g.boris, g.lena, 7, parent: g.ab);
        final first = await g.read(g.lena, tool, {'limit': 1});
        expect(first['nextCursor'], isNotEmpty);
        await g.block(g.anna, g.lena);
        final denied = await g.call(g.lena, tool, {
          'limit': 1,
          'cursor': first['nextCursor'],
        });
        expectMcpRefusal(denied, 'request_unavailable');
        g.expectAbsent(denied, [g.anna, g.boris, g.raf]);
      },
    );
  }
});
