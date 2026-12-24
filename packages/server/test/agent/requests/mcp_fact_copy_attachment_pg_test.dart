@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/util/image_object_key.dart';
import 'package:tentura_server/utils/id.dart';

import '../mcp/mcp_transport_fixture.dart' show expectMcpError;
import 'mcp_fact_copy_save_fixture.dart';

Future<void> main() => lifecycleTests('fact_copy_files', (fixture) {
  test(
    'a destination-only member can read reowned media but not source ids, even after source removal',
    () async {
      final f = fixture();
      final source = await FactRoom.create(f.api);
      final fact = await source.pin(
        'Gate documents',
        files: true,
        visibility: 1,
      );
      final room = await FactRoom.create(f.api, owner: await source.invite());
      final caller = await FactSession.open(room, asUser: room.author);
      final reader = await factReader(f.api, await room.invite());
      final original = (await source.appList(caller.who)).single;
      final oldFiles = appFiles(original);
      expect(oldFiles, hasLength(2));
      // Unlike Fact writes, attachment_read deliberately maps hidden and
      // unknown ids to FormatException (mcp_media.dart), hence JSON-RPC
      // Invalid params. Compare against a well-formed unknown id, not a
      // malformed request or an unknown tool.
      final unknown = await reader.call(attachmentRead, {
        'attachment_id': generateId('A'),
      });
      expectMcpError(unknown, -32602);
      expect((jsonDecode(unknown.body) as JsonObject)['error'], {
        'code': -32602,
        'message': 'Invalid params',
      });
      final before = {
        for (final e in f.storage.objects.entries) e.key: e.value.toList(),
      };
      final copy = await caller.createCopy(fact);
      expect((await source.appList(caller.who)).single, original);
      final files = appFiles(await caller.card(copy));
      expect(
        files.map((file) => file['fileName']),
        unorderedEquals(factFiles.keys),
      );
      expect(
        {...oldFiles, ...files}.map((file) => file['id']).toSet(),
        hasLength(4),
      );
      final keys = <String>[];
      for (final file in files) {
        final name = file['fileName']! as String;
        final old = oldFiles.singleWhere((r) => r['fileName'] == name);
        if (name == 'map.png') {
          final id = file['imageId']! as String;
          expect(id, isNot(old['imageId']));
          expect(file['imageAuthorId'], caller.who.id);
          final owner = await f.api.oauth.query(
            'SELECT owner_id FROM public.image WHERE id=@id::uuid',
            {'id': id},
          );
          expect(owner.single.single, caller.who.id);
          keys.add(imageObjectKey(caller.who.id, id));
        } else {
          expect(file['fileKey'], isNot(old['fileKey']));
          keys.add(file['fileKey']! as String);
        }
        expect(f.storage.objects[keys.last], factFiles[name]);
      }
      expect(
        f.storage.objects.keys,
        unorderedEquals([...before.keys, ...keys]),
      );
      for (final entry in before.entries) {
        expect(f.storage.objects[entry.key], entry.value);
      }
      for (final removed in [false, true]) {
        if (removed) await source.remove(fact);
        for (final file in files) {
          final data = await reader.read(attachmentRead, {
            'attachment_id': file['id'],
          });
          expectFile(data['attachment']! as JsonObject, file);
          expect(data['base64'], base64Encode(factFiles[file['fileName']]!));
        }
        for (final old in oldFiles) {
          final denied = await reader.call(attachmentRead, {
            'attachment_id': old['id'],
          });
          expectMcpError(denied, -32602);
          expect(denied.bodyBytes, unknown.bodyBytes);
          absent(denied.body, [
            source.id,
            fact,
            for (final file in oldFiles) file['id']! as String,
            ...factFiles.keys,
          ]);
        }
      }
    },
  );

  test(
    'removing a copy from a draft drops its files only once the removal is settled',
    () async {
      final f = fixture();
      final source = await FactRoom.create(f.api);
      final fact = await source.pin('Travel documents', files: true);
      final room = await FactRoom.create(
        f.api,
        owner: await source.invite(),
        draft: true,
      );
      final caller = await FactSession.open(room, asUser: room.author);
      final copy = await room.copyIn(fact);
      final key =
          appFiles(await caller.card(copy)).singleWhere(
                (a) => a['fileName'] == 'route.pdf',
              )['fileKey']!
              as String;
      final fields = {'fact_id': copy};
      final before = await caller.content();
      // The lease runs out while the removal is still in progress.
      await f.api.oauth.query(r'''
CREATE FUNCTION public.expire_agent_lease() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  UPDATE public.agent_operation SET lease_until = now() - interval '1 second'
  WHERE state = 'running';
  RETURN NULL;
END $$''');
      await f.api.oauth.query('''
CREATE TRIGGER expire_agent_lease AFTER DELETE ON public.beacon_fact_card
EXECUTE FUNCTION public.expire_agent_lease()''');
      addTearDown(
        () => f.api.oauth.query(
          'DROP FUNCTION IF EXISTS public.expire_agent_lease() CASCADE',
        ),
      );
      final pending = expectConfirmationRequired(
        await caller.attempt(removeFact, fields),
      );
      await expectLater(
        caller.attempt(removeFact, fields, operation: pending, confirm: true),
        throwsA(isA<AgentOperationStaleFence>()),
      );
      expect(await caller.content(), before);
      expect(f.storage.objects[key], factFiles['route.pdf']);

      await f.api.oauth.query(
        'DROP FUNCTION public.expire_agent_lease() CASCADE',
      );
      await caller.apply(removeFact, fields);
      expect(await room.appList(caller.who), isEmpty);
      expect(f.storage.objects, isNot(contains(key)));
    },
  );

  test(
    'a missing source PDF refuses the whole copy without partial media or rows',
    () async {
      final f = fixture();
      final source = await FactRoom.create(f.api);
      final fact = await source.pin('Travel documents', files: true);
      final room = await FactRoom.create(f.api, owner: await source.invite());
      final caller = await FactSession.open(room, asUser: room.author);
      final files = appFiles((await source.appList(caller.who)).single);
      final key =
          files.singleWhere((a) => a['fileName'] == 'route.pdf')['fileKey']!
              as String;
      final pdf = f.storage.objects.remove(key);
      expect(pdf, factFiles['route.pdf']);
      final before = await caller.content();
      final reply = await caller.attempt(copyFact, {'fact_id': fact});
      expectMcpRefusal(reply, 'attachment_unavailable');
      absent(reply.body, [key, fact, source.id, 'Travel documents']);
      expect(await caller.content(), before);
      expect(await room.appList(caller.who), isEmpty);

      // Restore only the missing object. A fresh operation on the same pair
      // must now succeed and retain both attachments.
      f.storage.objects[key] = pdf!;
      final copy = await caller.createCopy(fact);
      final restored = appFiles(await caller.card(copy));
      expect(
        restored.map((file) => file['fileName']),
        unorderedEquals(factFiles.keys),
      );
      final file = restored.singleWhere((a) => a['fileName'] == 'route.pdf');
      expect(f.storage.objects[file['fileKey']], pdf);
    },
  );
});
