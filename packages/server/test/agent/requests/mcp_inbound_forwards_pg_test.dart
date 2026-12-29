@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'mcp_forward_reads_fixture.dart';

Future<void> main() => forwardTests('inbound_forwards', (fixture) {
  test(
    'only live deliveries to me appear newest first, with the direct author suggested',
    () async {
      final g = fixture();
      final recent = await g.edge(g.raf, g.boris, 7, parent: g.ar);
      final cancelled = await g.edge(
        g.kim,
        g.boris,
        8,
        parent: g.bk,
        cancelled: true,
      );
      final response = await g.call(g.boris, inboundTool);
      final page = readToolOutput(response);
      expect(page.keys, unorderedEquals(['items', 'nextCursor']));
      expect(page['nextCursor'], isNull);
      final rows = jsonRows(page['items']);
      expect(rows.map((row) => row['edgeId']), [recent, g.ab]);
      for (final (row, sender, second) in [
        (rows.first, g.raf, 7),
        (rows.last, g.anna, 0),
      ]) {
        expect(row['senderId'], sender);
        expect(row['senderName'], readText(g.names[sender]!));
        expect(
          instant(row['createdAt']),
          g.epoch.add(Duration(seconds: second)),
        );
        expect(row['isSuggestedSource'], sender == g.anna);
        expect(row, contains('note'));
      }
      expect(rows.first, isNot(contains('reasons')));
      expect(rows.last['note'], readText(vanNote, by: 'other', author: 'Anna'));
      expect(rows.last, isNot(contains('reasons')));
      expect(response.body, isNot(contains(cancelled)));
      g.expectAbsent(response, [g.kim, g.lena, g.vera]);
      expect(await g.read(g.anna, inboundTool), {
        'items': <JsonObject>[],
        'nextCursor': null,
      });
    },
  );

  test(
    'without an author delivery only the newest live source is suggested',
    () async {
      final g = fixture();
      final latest = await g.edge(g.boris, g.lena, 7, parent: g.ab);
      final page = await g.read(g.lena, inboundTool);
      final rows = jsonRows(page['items']);
      expect(rows.map((row) => row['edgeId']), [latest, g.rl]);
      expect(rows.map((row) => row['isSuggestedSource']), [true, false]);
      expect(page, containsPair('nextCursor', null));
    },
  );

  test(
    'a surviving inbound edge from a blocked sender carries neither identity nor private context',
    () async {
      final g = fixture();
      await g.block(g.lena, g.boris);
      // Direct block cleanup cancels existing pair edges. Seed a retained
      // delivery separately to exercise read-time masking, not cancellation.
      const note = 'Boris has the keys';
      final key = await g.edge(g.boris, g.lena, 7, parent: g.ab, note: note);
      final response = await g.call(g.lena, inboundTool);
      final rows = jsonRows(readToolOutput(response)['items']);
      expect(rows.map((row) => row['edgeId']), [key, g.rl]);
      expect(rows.first, isNot(contains('reasons')));
      for (final field in ['senderId', 'senderName', 'note']) {
        expect(rows.first, containsPair(field, null));
      }
      expect(rows.last['senderName'], readText('Raf'));
      g.expectAbsent(response, [g.boris]);
      expect(response.body, isNot(contains(note)));
    },
  );
});
