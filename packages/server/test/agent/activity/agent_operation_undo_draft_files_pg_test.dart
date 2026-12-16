@Tags(['pg'])
library;

import 'dart:typed_data';

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_fact_card_consts.dart';
import 'package:tentura_server/domain/entity/fact_copy_outcome.dart';
import 'package:tentura_server/domain/port/beacon_repository_port.dart';
import 'package:tentura_server/domain/port/remote_storage_port.dart';
import 'package:tentura_server/domain/use_case/beacon_fact_card_case.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';

import '../../support/room_message_storage_fixture.dart';
import '../grants/agent_grants_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import 'agent_activity_pg_fixture.dart';

typedef _UndoState = ({bool draftGone, bool undone});

final class _RecordingStorage implements RemoteStoragePort {
  late RoomMediaMemoryStorage files;
  final removed = <String>[];
  final seenAtRemoval = <_UndoState>[];
  late Future<_UndoState> Function() readState;
  bool failRemoval = false;

  @override
  Future<Uint8List> getObject(String path) => files.getObject(path);

  @override
  Future<String> putObject(
    String path,
    Stream<Uint8List> bytes, {
    Map<String, String>? metadata,
  }) => files.putObject(path, bytes, metadata: metadata);

  @override
  Future<void> removeObject(String path) async {
    removed.add(path);
    // Cleanup errors are swallowed, so assert the observations in the test.
    seenAtRemoval.add(await readState());
    if (failRemoval) throw Exception('Storage unavailable');
    await files.removeObject(path);
  }
}

Future<void> main() async {
  final storage = _RecordingStorage();
  setUpAll(() {
    // BeaconCase and the fact copier capture storage during DI startup.
    getIt
      ..skipDoubleRegistration = true
      ..registerSingleton<RemoteStoragePort>(storage);
    addTearDown(() {
      getIt.skipDoubleRegistration = false;
    });
  });

  await registerGrantTests('activity_undo_draft_files', (fixture) {
    late RequestPgFixture writer;
    late String jwt;
    late String draft;
    late String mutation;
    late List<String> copiedKeys;
    late Map<String, Uint8List> sources;

    Future<List<String>> draftFiles() =>
        getIt<BeaconRepositoryPort>().copiedFactFileKeys(draft);

    setUp(() async {
      storage.files = RoomMediaMemoryStorage();
      storage.removed.clear();
      storage.seenAtRemoval.clear();
      storage.failRemoval = false;
      final api = fixture();
      jwt = await api.humanJwt();
      writer = await api.writerFor(requestScopes);
      draft = await writer.createDraft();
      final source = await writer.seed(published: true);
      final facts = getIt<BeaconFactCardCase>();
      final factIds = <String>[];
      for (final name in ['plan', 'schedule']) {
        final bytes = Uint8List.fromList('%PDF-1.7 $name $source'.codeUnits);
        final message = await getIt<BeaconRoomCase>().createMessage(
          beaconId: source,
          userId: writer.owner,
          body: name,
          attachmentBytes: Stream.value(bytes),
          attachmentFilename: '$name.pdf',
          attachmentMimeType: 'application/pdf',
        );
        final fact = await facts.pin(
          beaconId: source,
          userId: writer.owner,
          sourceMessageId: message['id']! as String,
          factText: name,
          visibility: BeaconFactCardVisibilityBits.public,
        );
        factIds.add(fact['id']! as String);
      }
      sources = Map.of(storage.files.objects);
      expect(sources, hasLength(2));
      for (final id in factIds) {
        final copy = await facts.copy(
          sourceFactCardId: id,
          destinationBeaconId: draft,
          actorUserId: writer.owner,
        );
        expect(copy.outcome, FactCopyOutcome.created);
      }
      copiedKeys = await draftFiles();
      expect(copiedKeys, hasLength(2));
      expect(
        storage.files.objects.keys.toSet().difference(sources.keys.toSet()),
        unorderedEquals(copiedKeys),
      );

      final operation = await api.onlyOperation(
        jwt,
        writer.grant.id,
        draftTool,
      );
      expect(operation['undoable'], isTrue);
      final id = operation['id']! as String;
      mutation = undoMutation(id);
      // The OAuth fixture writer is independent of the app's transaction.
      // Read both effects in one snapshot, without locking the rows.
      storage.readState = () async {
        final rows = await api.oauth.query(
          '''
SELECT NOT EXISTS (SELECT 1 FROM public.beacon WHERE id = @draft),
       undone_at IS NOT NULL
FROM public.agent_operation WHERE id = @id::uuid
''',
          {'draft': draft, 'id': id},
        );
        return (
          draftGone: rows.single[0]! as bool,
          undone: rows.single[1]! as bool,
        );
      };
      expect(await storage.readState(), (draftGone: false, undone: false));
    });

    Future<void> expectCommittedUndo() async {
      final api = fixture();
      await api.expectMutationSuccess(jwt, mutation, 'agentOperationUndo');
      await writer.expectDraftDeleted(draft);
      final row = await api.onlyOperation(jwt, writer.grant.id, draftTool);
      expect(row['undoable'], isFalse);
      expect(await storage.readState(), (draftGone: true, undone: true));
      expect(storage.removed, unorderedEquals(copiedKeys));
      expect(storage.seenAtRemoval, hasLength(copiedKeys.length));
      expect(
        storage.seenAtRemoval,
        everyElement((draftGone: true, undone: true)),
        reason: 'Every removal must see both committed changes',
      );
    }

    test(
      'a rollback preserves the draft and its files until a successful retry',
      () async {
        final api = fixture();
        final db = api.oauth.writer;
        await db.execute(r'''
CREATE FUNCTION public.abort_draft_undo() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'Draft undo refused at commit';
END
$$
''');
        await db.execute('''
CREATE CONSTRAINT TRIGGER abort_draft_undo AFTER DELETE ON public.beacon
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW WHEN (OLD.id = '$draft')
EXECUTE FUNCTION public.abort_draft_undo()
''');
        final before = Map.of(storage.files.objects);
        try {
          await api.expectMutationRefused(jwt, mutation);
          expect(
            (await writer.row(draft))['status'],
            BeaconStatus.draft.smallintValue,
          );
          expect(await draftFiles(), unorderedEquals(copiedKeys));
          final row = await api.onlyOperation(jwt, writer.grant.id, draftTool);
          expect(row['undoable'], isTrue);
          expect(await storage.readState(), (draftGone: false, undone: false));
          expect(storage.removed, isEmpty);
          expect(storage.files.objects, before);
        } finally {
          await db.execute('DROP TRIGGER abort_draft_undo ON public.beacon');
          await db.execute('DROP FUNCTION public.abort_draft_undo()');
        }
        await expectCommittedUndo();
        expect(storage.files.objects, sources);
      },
    );

    test(
      'undo removes each copied file once after commit and keeps the originals',
      () async {
        await expectCommittedUndo();
        expect(storage.files.objects, sources);
      },
    );

    test(
      'storage failure after commit leaves the draft deleted and undo recorded',
      () async {
        storage.failRemoval = true;
        await expectCommittedUndo();
        expect(storage.files.objects.keys, containsAll(copiedKeys));
      },
    );
  });
}
