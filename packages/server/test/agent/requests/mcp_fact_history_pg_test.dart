@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/consts/beacon_activity_event_consts.dart';

import 'mcp_fact_fixture.dart';

Future<List<JsonObject>> _timeline(
  KnowledgeViewer who,
  String room,
  String fact, {
  required bool graph,
  required int maxEntries,
}) async {
  final entries = <JsonObject>[];
  final cursors = <String>{};
  String? cursor;
  do {
    final page = graph
        ? (await who.graph('BeaconFactCardRevisions', '''
BeaconFactCardRevisions(beaconId:"$room",factCardId:"$fact",before:${jsonEncode(cursor)}) {
  entries {entry seq kind factText actorId visibilityFrom visibilityTo} nextCursor
}'''))!
              as JsonObject
        : await who.read(factRevisions, {
            ...target(room, fact),
            'cursor': ?cursor,
          });
    final rows = jsonRows(page[graph ? 'entries' : 'items']);
    expect(rows.length, inInclusiveRange(1, 50));
    entries.addAll(rows);
    expect(page, contains('nextCursor'));
    cursor = page['nextCursor'] as String?;
    if (cursor != null) expect(cursors.add(cursor), isTrue);
    expect(entries.length, lessThanOrEqualTo(maxEntries));
  } while (cursor != null);
  return entries;
}

Future<void> main() => McpPgFixture.register('fact_history', (fixture) {
  test(
    'revisions, pin and visibility events page newest first exactly once',
    () async {
      final room = await FactRoom.create(fixture());
      // Pinning creates both revision 1 and a distinct activity event.
      const revisions = 51;
      const eventsNewestFirst = [
        BeaconActivityEventTypeBits.factVisibilityChanged,
        BeaconActivityEventTypeBits.factPinned,
      ];
      final expectedCount = revisions + eventsNewestFirst.length;
      final fact = await room.pin('Plot 1');
      final actors = [room.author, await room.invite(), await room.invite()];
      final who = await factReader(fixture(), actors.last);
      for (var i = 2; i <= revisions; i++) {
        await room.edit(fact, 'Plot $i', base: i - 1, by: actors[i % 3]);
        if (i == 32) {
          expect(
            await room.cards.setVisibility(
              factCardId: fact,
              beaconId: room.id,
              actorUserId: room.author,
              visibility: 1,
            ),
            isTrue,
          );
        }
      }
      final app = await _timeline(
        who,
        room.id,
        fact,
        graph: true,
        maxEntries: expectedCount,
      );
      expect(app, hasLength(expectedCount));
      expect(
        app.where((r) => r['entry'] == 'event').map((r) => r['kind']),
        eventsNewestFirst,
      );
      expect(
        app.where((r) => r['entry'] == 'revision').map((r) => r['seq']),
        List.generate(revisions, (i) => revisions - i),
      );
      expect(app.firstWhere((r) => r['entry'] == 'event')['visibilityTo'], 1);
      final actual = await _timeline(
        who,
        room.id,
        fact,
        graph: false,
        maxEntries: app.length,
      );
      expect(actual, hasLength(app.length));
      for (final (i, row) in app.indexed) {
        for (final key in [
          'entry',
          'seq',
          'kind',
          'actorId',
          'visibilityFrom',
          'visibilityTo',
        ]) {
          expect(actual[i][key], row[key], reason: 'entry $i $key');
        }
        if (row['factText'] case final String text) {
          expect(actual[i]['factText'], readText(text));
        }
      }
    },
  );

  test(
    'a copy starts a fresh history without source revisions or participants',
    () async {
      final source = await FactRoom.create(fixture());
      final fact = await source.pin('Confidential first version');
      await source.edit(fact, 'Current version');
      final destination = await FactRoom.create(
        fixture(),
        owner: await source.invite(),
      );
      final copy = await destination.copyIn(fact);
      await destination.edit(copy, 'Local correction');
      final who = await factReader(fixture(), destination.author);
      final app = await _timeline(
        who,
        destination.id,
        copy,
        graph: true,
        maxEntries: 3,
      );
      expect(app.where((r) => r['entry'] == 'revision').map((r) => r['seq']), [
        2,
        1,
      ]);
      final reply = await who.call(factRevisions, target(destination.id, copy));
      final history = readToolOutput(reply);
      expect(history, containsPair('nextCursor', null));
      final rows = jsonRows(history['items']);
      expect(rows.map((r) => r['entry']), app.map((r) => r['entry']));
      final revisions = rows.where((r) => r['entry'] == 'revision');
      expect(revisions.map((r) => r['seq']), [2, 1]);
      expect(revisions.first['factText'], readText('Local correction'));
      expect(revisions.last['factText'], readText('Current version'));
      expect(rows.map((r) => r['actorId']), everyElement(who.id));
      absent(reply.body, [
        source.author,
        source.id,
        fact,
        'Orchard organizer',
        'Confidential first version',
      ]);
    },
  );
});
