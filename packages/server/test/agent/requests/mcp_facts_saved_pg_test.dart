@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_fact_copy_save_fixture.dart';
import 'mcp_plan_fixture.dart' show expectInvalidPage;

Future<void> main() => lifecycleTests('facts_saved', (fixture) {
  test(
    'only personal saves appear, newest first, with current untrusted text and safe file metadata',
    () async {
      final room = await FactRoom.create(fixture().api);
      final who = await factReader(room.api, await room.invite());
      final other = await factReader(room.api, room.author);
      final post = await FactRoom.create(room.api, post: true, owner: who.id);
      final first = await post.pin('Post directions');
      final second = await room.pin('Original map', files: true);
      final foreign = await room.pin('Other bookmark');
      await other.appSave(room.id, foreign);
      await who.appSave(post.id, first);
      await who.appSave(room.id, second);
      for (final text in ['Original map', 'Corrected map']) {
        if (text == 'Corrected map') await room.edit(second, text);
        final app = await who.appSaved();
        expect(app.map((r) => r['factCardId']), [second, first]);
        expect(app.first['factText'], text);
        final files = appFiles(app.first);
        expect(files, hasLength(2));
        final reply = await who.call(savedFacts);
        final items = jsonRows(readToolOutput(reply)['items']);
        absent(reply.body, [
          foreign,
          'Other bookmark',
          for (final file in files)
            for (final field in ['imageId', 'fileKey'])
              if (file[field] case final String id when id.isNotEmpty) id,
        ]);
        expect(items, hasLength(app.length));
        for (final (i, row) in items.indexed) {
          expect(row['available'], isTrue);
          for (final key in ['factCardId', 'beaconId', 'beaconKind']) {
            expect(row, containsPair(key, app[i][key]));
          }
          expect(row['factText'], readText(app[i]['factText']! as String));
        }
        final attachments = jsonRows(items.first['attachments']);
        expect(attachments, hasLength(files.length));
        for (final file in files) {
          expectFile(
            attachments.singleWhere((a) => a['id'] == file['id']),
            file,
          );
        }
      }
    },
  );

  test(
    '101 saved Facts page exactly once in app order and cursors cannot cross grants',
    () async {
      final room = await FactRoom.create(fixture().api);
      final who = await factReader(room.api, room.author);
      final other = await factReader(room.api, await room.invite());
      // Use real cards. Give both readers the same anchors so that a foreign
      // cursor cannot fail merely because its row is missing from their list.
      for (var i = 0; i < 101; i++) {
        await room.pin('Plot $i');
      }
      for (final user in [who.id, other.id]) {
        await room.api.oauth.query(
          '''
INSERT INTO public.user_saved_fact (user_id, fact_card_id, created_at)
SELECT @user, id, created_at FROM public.beacon_fact_card WHERE beacon_id=@id
''',
          {'user': user, 'id': room.id},
        );
      }
      final ids = (await who.appSaved()).map((r) => r['factCardId']).toList();
      expect(ids.toSet(), hasLength(101));
      final first = await who.read(savedFacts, {'limit': 100});
      final items = jsonRows(first['items']);
      expect(items, hasLength(100));
      expect(first['nextCursor'], isNotEmpty);
      final next = {'limit': 1, 'cursor': first['nextCursor']};
      expectInvalidPage(await other.call(savedFacts, next));
      final last = await who.read(savedFacts, next);
      expect(last, containsPair('nextCursor', null));
      expect(
        [...items, jsonRows(last['items']).single].map((r) => r['factCardId']),
        ids,
      );
      for (final limit in [0, 101]) {
        expectInvalidPage(await who.call(savedFacts, {'limit': limit}));
      }
    },
  );
});
