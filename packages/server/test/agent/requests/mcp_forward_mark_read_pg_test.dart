@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'mcp_forward_controls_fixture.dart';
import 'mcp_forward_reads_fixture.dart'
    show forwardTests, inboundTool, treeTool;

Future<void> main() => forwardTests('forward_receipts', (fixture) {
  test(
    'only an explicit read stamps every live inbound edge for this viewer and Request once',
    () async {
      final graph = fixture();
      final api = graph.api;
      final first = await graph.edge(graph.anna, graph.olga, 7);
      final second = await graph.edge(
        graph.raf,
        graph.olga,
        8,
        parent: graph.ar,
      );
      final cancelled = await graph.edge(
        graph.boris,
        graph.olga,
        9,
        parent: graph.ab,
        cancelled: true,
      );
      final other = await graph.edge(
        graph.anna,
        graph.olga,
        10,
        request: (await ForwardShare.create(api)).id,
      );
      Future<JsonObject> stamps() async => {
        for (final row in await api.oauth.query(
          'SELECT id, recipient_read_at FROM public.beacon_forward_edge',
        ))
          row[0]! as String: row[1],
      };
      final initial = await stamps();
      for (final id in [first, second, cancelled, other, graph.ab]) {
        expect(initial, containsPair(id, isNull));
      }
      for (final tool in [
        'tentura_request_get',
        inboundTool,
        treeTool,
        pendingRead,
      ]) {
        await graph.read(graph.olga, tool);
        expect(await stamps(), initial, reason: tool);
      }
      final viewer = await controlGrant(api, user: graph.olga);
      final args = {'request_id': graph.id};
      expectApplied(await viewer.call(markRead, 'open-inbound', args));
      final stamped = await stamps();
      expect(stamped, {
        ...initial,
        first: isA<DateTime>(),
        second: isA<DateTime>(),
      });
      viewer.privacy.now = viewer.privacy.now.add(const Duration(seconds: 1));
      expectApplied(await viewer.call(markRead, 'revisit-inbound', args));
      expect(await stamps(), stamped);
      final sender = await controlGrant(api);
      refused(
        await sender.call('tentura_share_cancel', 'too-late', {
          ...args,
          'recipient_id': graph.olga,
        }),
        code: 'request_unavailable',
      );
      expect(await stamps(), stamped);
      final edge = await api.oauth.query(
        'SELECT cancelled_at FROM public.beacon_forward_edge WHERE id = @id',
        {'id': first},
      );
      expect(edge.single.single, isNull);
    },
  );
});
