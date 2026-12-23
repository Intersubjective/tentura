@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/consts/beacon_room_consts.dart';

import 'mcp_fact_copy_save_fixture.dart';

Future<JsonObject> _sourceState(FactRoom room) async => {
  for (final table in [
    'beacon',
    'beacon_fact_card',
    'beacon_fact_card_revision',
    'beacon_room_message',
    'beacon_activity_event',
  ])
    table: [
      for (final row in await room.api.oauth.query(
        'SELECT to_jsonb(t)::text FROM public.$table t WHERE ${switch (table) {
          'beacon' => 'id=@room',
          'beacon_fact_card_revision' => 'fact_card_id IN (SELECT id FROM public.beacon_fact_card WHERE beacon_id=@room)',
          _ => 'beacon_id=@room',
        }} ORDER BY 1',
        {'room': room.id},
      ))
        row.single,
    ],
};

Future<void> main() => lifecycleTests('fact_copy', (fixture) {
  for (final destination in [
    'member Request',
    'open Post',
    'draft Request',
    'draft Post',
    'Request from expired Post',
  ]) {
    test(
      'copy into $destination creates a discussion snapshot and announces it only when published',
      () async {
        final api = fixture().api;
        final expired = destination.contains('expired');
        final draft = destination.startsWith('draft');
        final source = await FactRoom.create(api, post: expired);
        const text = 'Meet at the bridge';
        final fact = await source.pin(text);
        if (expired) {
          await api.oauth.query(
            "UPDATE public.beacon SET expires_at=now()-interval '1 hour' WHERE id=@id",
            {'id': source.id},
          );
        }
        final room = await FactRoom.create(
          api,
          owner: destination == 'member Request' ? null : source.author,
          post: !expired && destination.endsWith('Post'),
          draft: draft,
        );
        if (room.author != source.author) {
          await room.invite(user: source.author);
        }
        final caller = await FactSession.open(room, asUser: source.author);
        final original = (await source.appList(caller.who)).single;
        expect(original['factText'], text);
        if (!expired) expect(original['visibility'], 0);
        final before = await _sourceState(source);
        final copy = await caller.createCopy(fact);
        expect(await _sourceState(source), before);
        final row = (await room.appList(caller.who)).single;
        expect(row['id'], copy);
        expect(row['factText'], text);
        expect(row['visibility'], 1);
        expect(row['originBeaconKind'], expired ? 1 : 0);
        expect(row['pinnedBy'], caller.who.id);
        expect(await caller.who.usage(), 1);
        final lines = await api.oauth.query(
          '''
SELECT author_id, semantic_marker, system_payload::text FROM public.beacon_room_message
WHERE beacon_id=@room AND id IS DISTINCT FROM (SELECT post_root_message_id FROM public.beacon WHERE id=@room)
''',
          {'room': room.id},
        );
        if (draft) {
          expect(lines, isEmpty);
        } else {
          expect(lines.single[0], caller.who.id);
          expect(lines.single[1], BeaconRoomSemanticMarker.factsBrought);
          final payload = jsonDecode(lines.single[2]! as String) as JsonObject;
          expect(payload['factCardIds'], [copy]);
          expect(payload['count'], 1);
          expect(payload['factText'], text);
          expect(payload['originBeaconKind'], expired ? 1 : 0);
        }
      },
    );
  }
});
