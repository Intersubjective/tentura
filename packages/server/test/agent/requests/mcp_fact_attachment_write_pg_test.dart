@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';

import 'package:tentura_server/consts/beacon_room_consts.dart';

import 'mcp_fact_write_fixture.dart';

Future<void> main() => lifecycleTests('fact_uploads', (fixture) {
  test(
    'a PNG appends to existing files, downloads byte-for-byte, and correction selects an ordered subset or none',
    () async {
      final room = await FactRoom.create(fixture().api);
      final fact = await room.pin('Gate', files: true);
      final member = await FactSession.open(room);
      final original = appFiles(await member.card(fact));
      expect(original, hasLength(2));
      final png = picture();
      final upload = await member.attempt(addAttachment, {
        'fact_id': fact,
        'base_revision_seq': 1,
        'file': png,
      });
      expectApplied(upload);
      final updated = await member.card(fact);
      expect(updated['revisionSeq'], 2);
      expect(updated['factText'], 'Gate');
      final files = appFiles(updated);
      expect(files, hasLength(3));
      expect(files.take(2), original);
      final added = files.last;
      expect(added['fileName'], png['name']);
      expect(added['mime'], 'image/png');
      expect(added['imageId'], isNotEmpty);
      final secrets = [
        for (final file in files)
          for (final field in ['imageId', 'fileKey'])
            if (file[field] case final String id when id.isNotEmpty) id,
      ];
      absent(upload.body, secrets);
      final detail = await member.who.call(factGet, target(room.id, fact));
      absent(detail.body, secrets);
      expectDetail(readToolOutput(detail), updated);
      final download = await member.who.call(attachmentRead, {
        'attachment_id': added['id'],
      });
      absent(download.body, secrets);
      expect(readToolOutput(download)['base64'], png['base64']);
      final ordered = [added['id'], original.first['id']];
      for (final (base, selected) in [
        (2, ordered),
        (3, null),
        (4, <Object?>[]),
      ]) {
        final reply = await member.attempt(correctFact, {
          'fact_id': fact,
          'base_revision_seq': base,
          'text': 'Gate $base',
          'attachment_ids': ?selected,
        });
        absent(reply.body, secrets);
        expectApplied(reply);
        final row = await member.card(fact);
        expect(row['revisionSeq'], base + 1);
        expect(appFiles(row).map((file) => file['id']), selected ?? ordered);
        expectDetail(await member.get(fact), row);
      }
    },
  );

  test('an upload over the edit limit leaves no stored object', () async {
    final room = await FactRoom.create(fixture().api);
    final fact = await room.pin('Gate');
    final member = await FactSession.open(room);
    for (var base = 1; base <= 20; base++) {
      await member.appCorrect(fact, base, 'Gate $base');
    }
    final before = await member.effects();
    expectMcpRefusal(
      await member.attempt(addAttachment, {
        'fact_id': fact,
        'base_revision_seq': 21,
        'file': picture(),
      }),
      'rate_limited',
    );
    expect(await member.effects(), before);
  });

  test(
    'a file on a different accessible Fact cannot be selected by id',
    () async {
      final room = await FactRoom.create(fixture().api);
      final member = await FactSession.open(room);
      final fact = await room.pin('Gate', files: true);
      final foreign = await room.pin('Barn', files: true);
      final before = await member.effects();
      final args = actionFields(correctFact, fact, base: 1);
      final otherFile = appFiles(await member.card(foreign)).first;
      expectInvalidWrite(
        await member.attempt(correctFact, {
          ...args,
          'attachment_ids': [otherFile['id']],
        }),
      );
      expect(await member.effects(), before);
      final ownFile = appFiles(await member.card(fact)).first;
      await member.apply(correctFact, {
        ...args,
        'attachment_ids': [ownFile['id']],
      });
      expect(appFiles(await member.card(fact)).single['id'], ownFile['id']);
    },
  );

  for (final reason in [
    'non-image',
    'oversize PNG',
    'stale revision',
    'eleventh file',
  ]) {
    test(
      '$reason leaves revisions, stored images and upload quota untouched',
      () async {
        final room = await FactRoom.create(fixture().api);
        final member = await FactSession.open(room);
        final fact = await revisedCard(room);
        var base = 2;
        if (reason == 'eleventh file') {
          for (var n = 0; n < 10; n++) {
            await member.apply(
              addAttachment,
              actionFields(addAttachment, fact, base: base++),
            );
          }
          expect(appFiles(await member.card(fact)), hasLength(10));
        }
        final file = switch (reason) {
          'non-image' => {
            'name': 'route.pdf',
            'mime_type': 'application/pdf',
            'base64': base64Encode(factFiles['route.pdf']!),
          },
          'oversize PNG' => picture(
            Uint8List(kMaxRoomMessageAttachmentBytes + 1)
              ..setAll(0, factFiles['map.png']!),
          ),
          _ => picture(),
        };
        final before = await member.effects();
        final response = await member.attempt(addAttachment, {
          'fact_id': fact,
          'base_revision_seq': reason == 'stale revision' ? 1 : base,
          'file': file,
        });
        expectInvalidWrite(response);
        expect(await member.effects(), before);
        expect((await member.card(fact))['revisionSeq'], base);
        if (reason != 'eleventh file') {
          await member.apply(
            addAttachment,
            actionFields(addAttachment, fact, base: base),
          );
          expect((await member.card(fact))['revisionSeq'], base + 1);
        }
      },
    );
  }
});
