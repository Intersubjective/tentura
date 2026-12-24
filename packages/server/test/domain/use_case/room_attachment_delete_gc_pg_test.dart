@Tags(['pg'])
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:postgres/postgres.dart';
import 'package:tentura_server/data/database/tentura_db.dart';
import 'package:tentura_server/data/repository/beacon_room_repository.dart';
import 'package:tentura_server/data/repository/mutating_unit_of_work.dart';
import 'package:tentura_server/data/repository/private_object_gc_repository.dart';
import 'package:tentura_server/domain/port/remote_storage_port.dart';
import 'package:tentura_server/domain/room/room_attachment_storage_key.dart';
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/s3_errors.dart';

const _author = 'Ufilegcauthor';
const _room = 'Bfilegcroom01';
const _first = 'Rfilegcorigin';
const _second = 'Rfilegcreused';
const _firstAttachment = 'Afilegcorigin';
const _secondAttachment = 'Afilegcreused';
const _worker = 'room-file-collector';
final _bytes = Uint8List.fromList('room attachment contents'.codeUnits);

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_ROOM_FILE_GC_RACE_TEST_DB',
    defaultNamePrefix: 'tentura_test_room_file_gc_race',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late DisposablePgWriterSession session;
  late TenturaDb db;
  late BeaconRoomRepository room;
  late MutatingUnitOfWork uow;
  late _Storage storage;
  late PrivateObjectGcRepository gc;
  final key = roomAttachmentStorageKey(_bytes);

  setUpAll(() async {
    session = await setUpDisposablePgWriter(target: target);
    db = openDisposablePgDatabase(target);
    room = BeaconRoomRepository(db);
    uow = MutatingUnitOfWork(db);
  });
  tearDownAll(() => tearDownDisposablePgWriter(session: session, drift: db));

  setUp(() async {
    storage = _Storage();
    gc = PrivateObjectGcRepository(db, storage);
    final writer = session.writer;
    await writer.execute(
      'TRUNCATE public."user", public.private_object_gc CASCADE',
    );
    await writer.execute(
      Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, 'File author', @key)
'''),
      parameters: {'id': _author, 'key': pgTestPublicKey('roomfilegc', 1)},
    );
    await writer.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status, published_at)
VALUES ('$_room', '$_author', 'Request with files', '', 0, now())
''');
    await writer.execute('''
INSERT INTO public.beacon_room_message (id, beacon_id, author_id, body)
VALUES ('$_first', '$_room', '$_author', 'Original file'),
       ('$_second', '$_room', '$_author', 'Sending the same file')
''');
  });

  Future<String> publishFile(
    String messageId,
    String attachmentId, {
    Future<void> Function()? beforePublication,
  }) => room.withReservedFilePath(key, (path) async {
    await storage.putObject(path, Stream.value(_bytes));
    await beforePublication?.call();
    await room.insertRoomMessageAttachmentFile(
      attachmentId: attachmentId,
      messageId: messageId,
      position: 0,
      storagePath: path,
      mime: 'text/plain',
      sizeBytes: _bytes.length,
      displayName: 'plan.txt',
      mutatingUserId: _author,
    );
    return path;
  });

  Future<void> delete(String messageId) => uow.run(
    actorUserId: _author,
    action: () => room.deleteRoomMessage(messageId: messageId),
  );

  Future<List<String>> collectDue() async {
    final leases = await gc.claim(
      leaseOwner: _worker,
      now: DateTime.timestamp(),
    );
    for (final lease in leases) {
      await gc.collect(objectKey: lease.objectKey, leaseOwner: _worker);
    }
    return [for (final lease in leases) lease.objectKey];
  }

  test('a file is not collected between upload and publication', () async {
    expect(await publishFile(_first, _firstAttachment), key);
    final stored = Completer<void>();
    final resume = Completer<void>();
    final pending = publishFile(
      _second,
      _secondAttachment,
      beforePublication: () {
        stored.complete();
        return resume.future;
      },
    );
    final String publishedKey;
    try {
      await stored.future.timeout(const Duration(seconds: 5));
      await delete(_first);
      expect(await collectDue(), isEmpty);
      expect(storage.removed, isEmpty);
    } finally {
      resume.complete();
      publishedKey = await pending;
    }

    expect(publishedKey, key);
    // The queued job now sees a committed reference and leaves the object.
    expect(await collectDue(), [key]);
    expect(storage.removed, isEmpty);
    expect(
      (await room.getRoomMessageAttachmentById(_secondAttachment))?.fileUrl,
      key,
    );
    expect(await storage.getObject(key), _bytes);

    await delete(_second);
    expect(await collectDue(), [key]);
    expect(storage.removed, [key]);
  });

  test(
    'an upload stays readable when a worker already claimed the old key',
    () async {
      expect(await publishFile(_first, _firstAttachment), key);
      await delete(_first);
      final leases = await gc.claim(
        leaseOwner: _worker,
        now: DateTime.timestamp(),
      );
      expect(leases.map((lease) => lease.objectKey), [key]);

      final published = await publishFile(_second, _secondAttachment);
      expect(published, isNot(key));
      await gc.collect(objectKey: key, leaseOwner: _worker);

      expect(storage.removed, [key]);
      expect(
        (await room.getRoomMessageAttachmentById(_secondAttachment))?.fileUrl,
        published,
      );
      expect(await storage.getObject(published), _bytes);
    },
  );
}

final class _Storage implements RemoteStoragePort {
  final _objects = <String, Uint8List>{};
  final removed = <String>[];

  @override
  Future<Uint8List> getObject(String path) async =>
      _objects[path] ?? (throw noSuchKeyError(path));

  @override
  Future<String> putObject(
    String path,
    Stream<Uint8List> bytes, {
    Map<String, String>? metadata,
  }) async {
    final buffer = BytesBuilder(copy: false);
    await bytes.forEach(buffer.add);
    _objects[path] = buffer.takeBytes();
    return path;
  }

  @override
  Future<void> removeObject(String path) async {
    removed.add(path);
    _objects.remove(path);
  }
}
