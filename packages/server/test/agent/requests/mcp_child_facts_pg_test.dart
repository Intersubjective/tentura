@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/domain/port/image_repository_port.dart';

import 'mcp_child_fixture.dart';

Future<List<JsonObject>> _copies(Lifecycle f, String id) async => [
  for (final row in await f.api.oauth.query(
    '''
SELECT f.id, f.origin_fact_card_id AS origin, f.visibility, f.fact_text,
       f.revision_seq, r.seq, r.fact_text AS revision_text, r.attachments_json::text AS attachments
FROM public.beacon_fact_card f
LEFT JOIN public.beacon_fact_card_revision r ON r.fact_card_id = f.id
WHERE f.beacon_id = @id ORDER BY f.id, r.seq
''',
    {'id': id},
  ))
    row.toColumnMap(),
];

Future<void> main() => lifecycleTests('child_facts', (fixture) {
  test(
    'selected public and Discussion Facts become independent private snapshots with their own image bytes',
    () async {
      final f = fixture();
      final parent = await f.seed();
      final helper = await admitWriter(f, parent);
      final owner = f.author.id;
      final facts = getIt<BeaconFactCardCase>();
      final public = await pinFact(parent, owner, 'Library address');
      final room = await pinFact(parent, owner, 'Gate', room: true);
      final bytes = base64Decode(picture()['base64']! as String);
      final image = await facts.uploadAttachment(
        actorUserId: owner,
        beaconId: parent,
        attachmentBytes: Stream.value(bytes),
        attachmentFilename: 'gate.png',
        attachmentMimeType: 'image/png',
      );
      final seq = await facts.correct(
        factCardId: room,
        beaconId: parent,
        actorUserId: owner,
        baseRevisionSeq: 1,
        newText: 'Side gate',
        attachmentsJson: '[$image]',
      );
      final removed = await pinFact(parent, owner, 'Removed');
      expect(
        await facts.remove(
          factCardId: removed,
          beaconId: parent,
          actorUserId: owner,
        ),
        isTrue,
      );
      final other = await f.seed();
      final unrelated = await pinFact(other, owner, 'Other Request');
      final secret = await pinFact(
        other,
        owner,
        'Private instructions',
        room: true,
      );
      await f.api.oauth.query(
        'INSERT INTO public.beacon_forward_edge (beacon_id,sender_id,recipient_id) VALUES (@id,@owner,@user)',
        {'id': other, 'owner': owner, 'user': helper.id},
      );
      final unknown = generateId('F');
      await pinFact(parent, owner, 'Not selected');
      final result = await helper.createDraft({
        ...childInput(parent),
        'fact_ids': [room, public, room, unknown, removed, secret, unrelated],
      });
      expect(result['copied_fact_ids'], unorderedEquals([public, room]));
      for (final skipped in [unknown, removed, secret, unrelated]) {
        expect(jsonEncode(result), isNot(contains(skipped)));
      }
      final child = result['request_id']! as String;
      final saved = await _copies(f, child);
      expect(
        saved.map((row) => row['origin']),
        unorderedEquals([room, public]),
      );
      for (final copy in saved) {
        expect(copy['id'], isNot(copy['origin']));
        expect(copy['visibility'], BeaconFactCardVisibilityBits.room);
        expect(copy['revision_seq'], 1);
        expect(copy['seq'], 1);
        expect(
          copy['fact_text'],
          copy['origin'] == room ? 'Side gate' : 'Library address',
        );
        expect(copy['revision_text'], copy['fact_text']);
        final attachments = jsonRows(
          jsonDecode(copy['attachments']! as String),
        );
        if (copy['origin'] == public) {
          expect(attachments, isEmpty);
        } else {
          final source = jsonDecode(image) as JsonObject;
          final attachment = attachments.single;
          expect(attachment['id'], isNot(source['id']));
          expect(attachment['imageId'], isNot(source['imageId']));
          expect(attachment['imageAuthorId'], helper.id);
          for (final key in ['fileName', 'mime', 'sizeBytes', 'kind']) {
            expect(attachment[key], source[key]);
          }
          expect(
            await getIt<ImageRepositoryPort>().get(
              id: attachment['imageId']! as String,
            ),
            bytes,
          );
        }
      }
      await facts.correct(
        factCardId: room,
        beaconId: parent,
        actorUserId: owner,
        baseRevisionSeq: seq,
        newText: 'Front gate',
        attachmentsJson: '[]',
      );
      expect(
        (await _copies(
          f,
          parent,
        )).where((row) => row['id'] == room).last['fact_text'],
        'Front gate',
      );
      expect(await _copies(f, child), saved);
    },
  );

  test(
    'more than twenty distinct Fact ids refuses the entire draft before copying',
    () async {
      final f = fixture();
      final parent = await f.seed();
      final real = await pinFact(parent, f.author.id, 'Bring a trolley');
      final before = await childEffects(f);
      expectMcpRefusal(
        await f.author.call(createChildTool, {
          ...childInput(parent),
          'fact_ids': [real, for (var i = 0; i < 20; i++) generateId('F')],
        }),
        'invalid_request',
      );
      expect(await childEffects(f), before);
    },
  );
});
