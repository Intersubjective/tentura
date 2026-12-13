@Tags(['pg'])
library;

import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/room_message_storage_fixture.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_ROOM_MEDIA_DELETE_TEST_DB',
    defaultNamePrefix: 'tentura_test_room_media_delete',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late DisposablePgWriterSession session;
  late TenturaDb db;
  late RoomMessageStorageFixture f;
  setUpAll(() async {
    session = await setUpDisposablePgWriter(target: target);
    db = openDisposablePgDatabase(target);
  });
  setUp(() async {
    f = RoomMessageStorageFixture(db, session);
    await f.seed();
  });
  tearDownAll(() => tearDownDisposablePgWriter(session: session, drift: db));

  group('Room attachment lifetime after message deletion', () {
    test('removes the original upload for an unshared photo', () async {
      final photo = await f.sendPhoto();
      final key = originalRoomPhotoKey(photo.imageId!);
      expect(await f.storage.getObject(key), roomPhotoBytes);

      await f.deleteAndCollect(photo.messageId);

      expect(f.storage.objects.keys, isNot(contains(key)));
    });

    test(
      'keeps a file shared by one author’s messages until the last is deleted',
      () async {
        final first = await f.sendFile();
        final last = await f.sendFile();
        final key = roomFileKey(roomFileBytes);
        expect(first.messageId, isNot(last.messageId));
        expect([first.fileUrl, last.fileUrl], [key, key]);
        expect(await f.storage.getObject(key), roomFileBytes);

        await f.deleteAndCollect(first.messageId);

        expect(await f.rooms.getRoomMessageById(last.messageId), isNotNull);
        expect(
          (await f.rooms.getRoomMessageAttachmentById(last.id))?.fileUrl,
          key,
        );
        expect(await f.storage.getObject(key), roomFileBytes);
        expect(
          (await f.room.downloadAttachment(
            userId: roomMediaAuthor,
            attachmentId: last.id,
          )).bytes,
          roomFileBytes,
        );

        await f.deleteAndCollect(last.messageId);

        expect(f.storage.objects.keys, isNot(contains(key)));
      },
    );

    test(
      'keeps the original photo readable until its last reference is deleted',
      () async {
        final photo = await f.sendPhoto();
        final imageId = photo.imageId!;
        final key = originalRoomPhotoKey(imageId);
        final keptMessageId = await f.referencePhoto(imageId);
        expect(await f.storage.getObject(key), roomPhotoBytes);

        await f.deleteAndCollect(photo.messageId);

        expect(await f.rooms.getRoomMessageById(keptMessageId), isNotNull);
        final kept = await f.rooms.getRoomMessageAttachmentById(
          sharedPhotoAttachmentId,
        );
        expect(kept?.imageId, imageId);
        expect(await f.images.get(id: kept!.imageId!), roomPhotoBytes);
        expect(await f.storage.getObject(key), roomPhotoBytes);

        await f.deleteAndCollect(keptMessageId, author: roomMediaKeeper);

        expect(f.storage.objects.keys, isNot(contains(key)));
      },
    );

    test(
      'keeps identical bytes downloadable by the other author until their message is deleted',
      () async {
        final first = await f.sendFile();
        final kept = await f.sendFile(author: roomMediaKeeper);
        final key = roomFileKey(roomFileBytes);
        expect([first.fileUrl, kept.fileUrl], [key, key]);
        expect(await f.storage.getObject(key), roomFileBytes);

        await f.deleteAndCollect(first.messageId);

        expect(await f.rooms.getRoomMessageById(kept.messageId), isNotNull);
        expect(
          (await f.rooms.getRoomMessageAttachmentById(kept.id))?.fileUrl,
          key,
        );
        expect(
          (await f.room.downloadAttachment(
            userId: roomMediaKeeper,
            attachmentId: kept.id,
          )).bytes,
          roomFileBytes,
        );

        await f.deleteAndCollect(kept.messageId, author: roomMediaKeeper);

        expect(f.storage.objects.keys, isNot(contains(key)));
      },
    );
  });
}
