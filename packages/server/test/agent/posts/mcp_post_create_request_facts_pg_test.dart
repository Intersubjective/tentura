@Tags(['pg', 'repo-files'])
library;

import 'dart:typed_data';

import 'package:image/image.dart' as image;
import 'package:test/test.dart';

import 'package:tentura_server/domain/use_case/beacon_room_case.dart';

import 'mcp_post_create_request_fixture.dart';

const _chat = 'The alarm code is on the fridge';

Future<void> main() => lifecycleTests('post_create_facts', (fixture) {
  test(
    'the Request takes no Chat, files or photos from the Post, only copies of the selected Facts',
    () async {
      final f = fixture();
      final circle = await PostCircle.create(f);
      final (caller, host) = (circle.caller, circle.host.id);
      final message = await circle.say(host, _chat);
      expect(
        await getIt<BeaconRoomCase>().addMessageAttachment(
          beaconId: circle.id,
          userId: host,
          messageId: message,
          attachmentBytes: Stream.value(
            Uint8List.fromList(
              image.encodePng(image.Image(width: 5, height: 5)),
            ),
          ),
          attachmentFilename: 'kitchen.png',
          attachmentMimeType: 'image/png',
        ),
        isTrue,
      );
      final hostImages = [
        for (final row in await f.api.oauth.query(
          'SELECT id::text FROM public.image WHERE author_id = @host',
          {'host': host},
        ))
          row.single! as String,
      ];
      expect(hostImages, isNotEmpty);
      final attachments = [
        for (final row in await f.api.oauth.query(
          'SELECT id FROM public.beacon_room_message_attachment '
          'WHERE message_id = @id',
          {'id': message},
        ))
          row.single! as String,
      ];
      expect(attachments, hasLength(1));

      final plain = await pinFact(circle.id, host, 'Third floor');
      final photo = await pinPhotoFact(circle.id, host, 'Side gate');
      final unselected = await pinFact(circle.id, host, 'Not selected');
      final removed = await pinFact(circle.id, host, 'Removed');
      await unpinFact(circle.id, host, removed);
      final elsewhere = await pinFact(await f.seed(), caller.id, 'Elsewhere');
      String? body;
      caller.onToolResponse = (_, response) => body = response.body;
      final grown = await caller.grow(
        circle.id,
        extra: {
          'fact_ids': [
            photo.id,
            generateId('F'),
            plain,
            removed,
            elsewhere,
          ],
        },
      );

      final request = await caller.childInApp(grown.id);
      expect(request.images, isEmpty);
      expect(request.coverImageId, isNull);
      final copies = await factSnapshots(f, grown.id);
      expect(
        copies.map((row) => row['origin']),
        unorderedEquals([plain, photo.id]),
      );
      expect(copies.toString(), isNot(contains(unselected)));
      final copy = {for (final row in copies) row['origin']: row};
      await expectOwnSnapshot(
        copy[plain]!,
        owner: caller.id,
        text: 'Third floor',
      );
      await expectOwnSnapshot(
        copy[photo.id]!,
        owner: caller.id,
        text: 'Side gate',
        photo: photo,
      );
      final room = '${await requestRows(f, grown.id)}';
      for (final secret in [
        _chat,
        'Orchard updates',
        message,
        'kitchen.png',
        ...attachments,
        ...hostImages,
      ]) {
        expect(room, isNot(contains(secret)));
        expect(body, isNot(contains(secret)));
      }
      for (final (id, seq) in [(plain, 1), (photo.id, photo.seq)]) {
        await expectIndependentHistories(
          f,
          from: (place: circle.id, author: host),
          source: id,
          seq: seq,
          to: (place: grown.id, author: caller.id),
          copy: copy[id]!['id']! as String,
        );
      }
    },
  );
}, admission: true);
