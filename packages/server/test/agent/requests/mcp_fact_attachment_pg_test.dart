@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/utils/id.dart';

import 'mcp_fact_fixture.dart';
import 'mcp_plan_fixture.dart' show expectInvalidPage;

Future<void> main() => lifecycleTests('fact_attachments', (fixture) {
  for (final copy in [false, true]) {
    for (final member in [false, true]) {
      test(
        '${member ? 'member' : 'outside reader'} downloads exact image and file bytes from a ${copy ? 'copied' : 'pinned'} snapshot with read scope',
        () async {
          final api = fixture().api;
          final room = await FactRoom.create(api);
          final source = copy
              ? await FactRoom.create(api, owner: room.author)
              : room;
          final original = await source.pin('Travel documents', files: true);
          if (copy) {
            final id = await room.copyIn(original);
            final owner = await factReader(api, room.author);
            // ADR 0014 D4: a copy starts discussion-only. Publish this
            // destination snapshot before exercising the outside reader.
            final copied = (await room.appList(owner)).single;
            expect(copied['id'], id);
            expect(copied['visibility'], 1);
            expect(
              await room.cards.setVisibility(
                factCardId: id,
                beaconId: room.id,
                actorUserId: room.author,
                visibility: 0,
              ),
              isTrue,
            );
          }
          final who = await factReader(api, await room.invite(member: member));
          final row = (await room.appList(who)).single;
          expect(row['visibility'], 0);
          final files = appFiles(row);
          expect(
            files.map((file) => file['fileName']),
            unorderedEquals(factFiles.keys),
          );
          expect(files.map((file) => file['kind']).toSet(), hasLength(2));
          final privateIds = [
            for (final file in files)
              for (final key in ['fileKey', 'imageId'])
                if (file[key] case final String id when id.isNotEmpty) id,
          ];
          expect(privateIds, hasLength(2));
          for (final file in files) {
            expect(file['id'], isNotEmpty);
            expect(
              file['mime'],
              file['fileName'] == 'map.png' ? 'image/png' : 'application/pdf',
            );
            expect(file['sizeBytes'], factFiles[file['fileName']]!.length);
          }
          final replies = [
            for (final file in files)
              await who.call(attachmentRead, {'attachment_id': file['id']}),
          ];
          for (final (i, reply) in replies.indexed) {
            absent(reply.body, privateIds);
            final data = readToolOutput(reply);
            expectFile(data['attachment']! as JsonObject, files[i]);
            expect(
              data['base64'],
              base64Encode(factFiles[files[i]['fileName']]!),
            );
          }
          for (final tool in [factsList, factGet, if (member) factRevisions]) {
            final reply = await who.call(
              tool,
              factArgs(tool, room.id, row['id']! as String),
            );
            readToolOutput(reply);
            absent(reply.body, privateIds);
          }
        },
      );
    }
  }

  test(
    'outside access follows the live revision and removed or hidden attachments look unknown',
    () async {
      final api = fixture().api;
      final room = await FactRoom.create(api);
      final owner = await factReader(api, room.author);
      final who = await factReader(api, await room.invite(member: false));
      final fact = await room.pin('Travel documents', files: true);
      final removed = await room.pin('Withdrawn papers', files: true);
      await room.pin('Member papers', files: true, visibility: 1);
      final rows = await room.appList(owner);
      final all = rows.expand(appFiles).toList();
      expect(all, hasLength(6));
      final old = appFiles(rows.singleWhere((r) => r['id'] == fact));
      final before = await who.call(attachmentRead, {
        'attachment_id': old.first['id'],
      });
      await room.remove(removed);
      await room.edit(fact, 'No documents', clear: true);
      expect(appFiles((await room.appList(who)).single), isEmpty);
      final unknown = await who.call(attachmentRead, {
        'attachment_id': generateId('A'),
      });
      expectInvalidPage(unknown);
      for (final file in all) {
        final reply = await who.call(attachmentRead, {
          'attachment_id': file['id'],
        });
        expectInvalidPage(reply);
        expect(reply.bodyBytes, unknown.bodyBytes);
      }
      // Ensure the stale id really was readable on the previous revision.
      expect(
        readToolOutput(before)['base64'],
        base64Encode(factFiles[old.first['fileName']]!),
      );
    },
  );
});
