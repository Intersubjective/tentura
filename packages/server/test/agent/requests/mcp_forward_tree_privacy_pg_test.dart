@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';

import '../mcp/mcp_refusal_fixture.dart';
import 'mcp_forward_reads_fixture.dart';

Future<void> main() => forwardTests('tree_privacy', (fixture) {
  test(
    'a reachable outsider learns only the helper chain, even after hidden branches grow',
    () async {
      final g = fixture();
      final hidden = [g.raf, g.kim, g.dima, g.lena, g.chris];
      final omitted = [g.ar, g.bk, g.bd, g.rl, g.cancelled];
      Future<JsonObject> chain() async {
        final response = await g.call(g.olga, treeTool);
        final page = readToolOutput(response);
        expect(page.keys, unorderedEquals(['items', 'nextCursor', 'path']));
        expect(page['nextCursor'], isNull);
        expect(page['path'], isNull);
        final rows = jsonRows(page['items']);
        expect(rows.map((row) => row['id']), [g.ab, g.bv]);
        for (final row in rows) {
          expect(
            row.keys,
            unorderedEquals([
              'id',
              'parentEdgeId',
              'createdAt',
              'sender',
              'recipient',
              'forwardedOn',
              'offerStatus',
              'deadEnd',
              'readAt',
              'declinedInvite',
              'note',
              'reasons',
            ]),
          );
        }
        expect(rows.first['sender'], g.node(g.anna));
        expect(rows.first['recipient'], g.node(g.boris));
        expect(rows.last['sender'], g.node(g.boris));
        expect(rows.last['recipient'], g.node(g.vera));
        expect(rows.first['forwardedOn'], isTrue);
        expect(rows.last['forwardedOn'], isFalse);
        expect(rows.last['deadEnd'], isFalse);
        g.expectAbsent(response, hidden);
        for (final value in [...omitted, vanNote, 'transport']) {
          expect(response.body, isNot(contains(value)));
        }
        return page;
      }

      final before = await chain();
      final extra = await g.person('Mira');
      final other = await g.person('Robin');
      hidden.addAll([extra, other]);
      omitted.addAll([
        await g.edge(g.raf, extra, 7, parent: g.ar),
        await g.edge(g.vera, other, 8, parent: g.bv),
      ]);
      expect(await chain(), before);
      final participant = await g.read(g.anna, treeTool);
      expect(item(participant, g.bv)['forwardedOn'], isTrue);
      expect(jsonRows(participant['items']), hasLength(8));
    },
  );

  test('a live child never refers to its cancelled parent', () async {
    final g = fixture();
    await g.cancel(g.ab);
    for (final viewer in [g.anna, g.olga]) {
      final response = await g.call(viewer, treeTool);
      final edge = item(readToolOutput(response), g.bv);
      expect(edge, containsPair('parentEdgeId', null));
      expect(response.body, isNot(contains(g.ab)));
    }
  });

  for (final incoming in [true, false]) {
    final direction = incoming ? 'incoming' : 'outgoing';
    test(
      'an $direction block anonymizes every occurrence without hiding the branch from other viewers',
      () async {
        final g = fixture();
        await g.block(incoming ? g.boris : g.lena, incoming ? g.lena : g.boris);
        final response = await g.call(g.lena, treeTool);
        final page = readToolOutput(response);
        g.expectAbsent(response, [g.boris]);
        expect(jsonRows(page['items']).map((row) => row['id']), g.live);
        const hidden = {
          'userId': null,
          'displayName': null,
          'anonymousCount': 1,
        };
        expect(item(page, g.ab)['recipient'], hidden);
        for (final id in [g.bv, g.bk, g.bd]) {
          expect(item(page, id)['sender'], hidden);
        }
        final unblocked = await g.read(g.raf, treeTool);
        expect(item(unblocked, g.ab)['recipient'], g.node(g.boris));
        final inbound = await g.call(g.lena, inboundTool);
        expect(
          jsonRows(readToolOutput(inbound)['items']).single['edgeId'],
          g.rl,
        );
        g.expectAbsent(inbound, [g.boris]);
        // Put Lena on a route with Boris as a non-adjacent intermediary.
        final last = await g.edge(g.kim, g.lena, 7, parent: g.bk);
        await g.cancel(g.rl);
        await g.offer(g.lena);
        final path = await g.call(g.lena, treeTool, {'helper_id': g.lena});
        expect(readToolOutput(path)['path'], [
          g.node(g.anna),
          hidden,
          g.node(g.kim),
          g.node(g.lena),
        ]);
        g.expectAbsent(path, [g.boris]);
        expect(
          item(await g.read(g.lena, treeTool), last)['parentEdgeId'],
          g.bk,
        );
      },
    );

    test(
      'an $direction author block denies both reads despite a live delivery',
      () async {
        final g = fixture();
        await g.block(incoming ? g.anna : g.lena, incoming ? g.lena : g.anna);
        for (final tool in forwardReads) {
          final response = await g.call(g.lena, tool);
          expectMcpRefusal(response, 'request_unavailable');
          g.expectAbsent(response, [g.anna, g.boris, g.raf]);
        }
      },
    );
  }

  test(
    'only endpoints see attributed notes and sorted capability reasons, not even a third-party author',
    () async {
      final g = fixture();
      const note = 'Has a trailer';
      await getIt<ForwardCase>().updateForward(
        edgeId: g.bk,
        senderId: g.boris,
        note: note,
        reasonSlugs: const ['transport', 'pets'],
      );
      for (final viewer in [g.anna, g.boris, g.kim, g.lena]) {
        final response = await g.call(viewer, treeTool);
        final page = readToolOutput(response);
        for (final (id, sender, recipient, text, reasons) in [
          (g.ab, g.anna, g.boris, vanNote, ['transport']),
          (g.bk, g.boris, g.kim, note, ['pets', 'transport']),
        ]) {
          final row = item(page, id);
          if (viewer == sender || viewer == recipient) {
            expect(
              row['note'],
              readText(
                text,
                by: viewer == sender ? 'self' : 'other',
                author: g.names[sender],
              ),
            );
            expect(row['reasons'], reasons);
          } else {
            expect(row, containsPair('note', null));
            expect(row, containsPair('reasons', null));
            expect(response.body, isNot(contains(text)));
          }
        }
        if (viewer == g.boris) expect(item(page, g.bv)['reasons'], isEmpty);
      }
    },
  );
});
