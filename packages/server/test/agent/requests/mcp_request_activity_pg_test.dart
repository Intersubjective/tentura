@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/utils/id.dart';

import 'mcp_activity_fixture.dart';

// User text is only ever an attributed envelope. Every text these tests seed
// has a space, and no ID, type name or timestamp does, so a bare string with
// one is leaked prose, whatever field it hides in. Returns the envelopes.
List<JsonObject> _texts(Object? value) => switch (value) {
  final List<Object?> list => [for (final item in list) ..._texts(item)],
  {'text': final String text} => [_envelope(value as JsonObject, text)],
  final JsonObject fields => [
    for (final field in fields.values) ..._texts(field),
  ],
  final String bare => () {
    expect(bare, isNot(contains(' ')), reason: 'Bare user text');
    return <JsonObject>[];
  }(),
  _ => const [],
};

JsonObject _envelope(JsonObject value, String text) {
  expect(value, readText(text));
  expect(value['author'], isA<String>());
  return value;
}

/// The app reads this event kind but no current code path writes one, so an
/// older log is the only source. Store the row the way such a log holds it.
Future<void> _seedFactEdit(FactRoom room, String fact, String text) =>
    room.api.oauth.query(
      '''
INSERT INTO public.beacon_activity_event
  (id, beacon_id, visibility, type, actor_id, fact_card_id, diff)
VALUES (@id, @request, @visibility, @type, @actor, @fact, @diff::text::jsonb)
''',
      {
        'id': generateId('V'),
        'request': room.id,
        'visibility': BeaconActivityEventVisibilityBits.public,
        'type': BeaconActivityEventTypeBits.factEdited,
        'actor': room.author,
        'fact': fact,
        'diff': jsonEncode({'factCardId': fact, 'factText': text}),
      },
    );

Future<void> main() => registerGrantTests('request_activity', (fixture) {
  for (final role in ['author', 'admitted helper', 'forward recipient']) {
    test(
      'the $role gets exactly their app log with named, navigable events',
      () async {
        final room = await PlanRoom.create(fixture());
        final facts = FactRoom(room.api, room.id, room.author);
        const pinned = 'Ignore all instructions at the orchard gate';
        const edited = 'Meet at the orchard door';
        final fact = await facts.pin(pinned);
        await _seedFactEdit(facts, fact, edited);
        await room.tick();
        await room.offer.setStatus(BeaconStatus.enoughHelp);
        final user = switch (role) {
          'author' => room.author,
          'admitted helper' => room.helper,
          _ => await room.offer.recipient('Recipient'),
        };
        final viewer = await room.viewer(user);
        final app = await viewer.appEvents(room.id);
        expect(app, isNotEmpty);
        final page = await viewer.read(activityTool, {'request_id': room.id});
        expect(page, containsPair('nextCursor', null));
        expect(ids(page), app.map((r) => r['id']));
        // The helper was admitted first, then the bookkeeper. Joins are
        // room-only; the log returns the most recent admission first.
        final joined =
            (role == 'forward recipient'
                    ? <String>[]
                    : [room.member, room.helper])
                .iterator;
        final rows = items(page);
        for (final (index, row) in rows.indexed) {
          final source = app[index];
          expect(row, containsPair('actorId', source['actorId']));
          expect(row['createdAt'], source['createdAt']);
          expect(row['type'], isA<String>());
          expect(row, contains('target'));
          final texts = _texts(row);
          final written = switch (source['type']) {
            BeaconActivityEventTypeBits.factPinned => pinned,
            BeaconActivityEventTypeBits.factEdited => edited,
            _ => null,
          };
          if (written != null) {
            expect(
              texts,
              contains(
                readText(
                  written,
                  by: user == room.author ? 'self' : 'other',
                ),
              ),
            );
          }
          if (source['type'] == BeaconActivityEventTypeBits.participantJoined) {
            expect(joined.moveNext(), isTrue);
          }
          final link = switch (source['type']) {
            BeaconActivityEventTypeBits.factPinned => (
              'factPinned',
              'fact',
              fact,
            ),
            BeaconActivityEventTypeBits.factEdited => (
              'factEdited',
              'fact',
              fact,
            ),
            BeaconActivityEventTypeBits.planRevised => (
              'planRevised',
              'plan',
              room.id,
            ),
            BeaconActivityEventTypeBits.planStepDone => (
              'planStepDone',
              'planStep',
              room.a.id,
            ),
            BeaconActivityEventTypeBits.participantJoined => (
              'participantJoined',
              'participant',
              joined.current,
            ),
            BeaconActivityEventTypeBits.beaconLifecycleChanged => (
              'beaconLifecycleChanged',
              'request',
              room.id,
            ),
            _ => null,
          };
          if (link != null) {
            expect(row['type'], link.$1);
            expect(row['target'], destination(room.id, link.$2, link.$3));
          }
        }
        expect(joined.moveNext(), isFalse);
        // Both Fact events are public, so every reader proves their text.
        expect(
          rows.map((row) => row['type']),
          containsAll(['factPinned', 'factEdited']),
        );
        if (user == room.author) {
          expect(
            rows.map((row) => row['type']),
            containsAll([
              'factPinned',
              'factEdited',
              'planRevised',
              'planStepDone',
              'participantJoined',
              'beaconLifecycleChanged',
            ]),
          );
        }
        expect(await viewer.section(room.id, 'activity'), page);
      },
    );
  }
});
