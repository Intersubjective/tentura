@Tags(['pg'])
library;

import 'package:postgres/postgres.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/room_message_storage_fixture.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_ROOM_MEDIA_ERASURE_TEST_DB',
    defaultNamePrefix: 'tentura_test_room_media_erasure',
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

  group('Room attachment lifetime after account erasure', () {
    test('removes a photo with no surviving reference', () async {
      final photo = await f.sendPhoto();
      final key = originalRoomPhotoKey(photo.imageId!);
      expect(await f.storage.getObject(key), roomPhotoBytes);

      await f.eraseAndCollect([photo.messageId]);

      expect(f.storage.objects.keys, isNot(contains(key)));
    });

    test('removes a file shared only by messages erased together', () async {
      final first = await f.sendFile();
      final second = await f.sendFile();
      final key = roomFileKey(roomFileBytes);
      expect(first.messageId, isNot(second.messageId));
      expect([first.fileUrl, second.fileUrl], [key, key]);
      expect(await f.storage.getObject(key), roomFileBytes);

      await f.eraseAndCollect([first.messageId, second.messageId]);

      expect(f.storage.objects.keys, isNot(contains(key)));
    });

    test('keeps a photo readable from another account’s message', () async {
      final photo = await f.sendPhoto();
      final imageId = photo.imageId!;
      final key = originalRoomPhotoKey(imageId);
      final keptMessageId = await f.referencePhoto(imageId);
      expect(await f.storage.getObject(key), roomPhotoBytes);

      await f.eraseAndCollect([photo.messageId]);

      expect(await f.rooms.getRoomMessageById(keptMessageId), isNotNull);
      final kept = await f.rooms.getRoomMessageAttachmentById(
        sharedPhotoAttachmentId,
      );
      expect(
        kept?.imageId,
        imageId,
        reason: 'The surviving photo link must remain intact',
      );
      expect(await f.images.get(id: kept!.imageId!), roomPhotoBytes);
      expect(await f.storage.getObject(key), roomPhotoBytes);
    });

    test(
      'keeps a shared photo whose own message was deleted before erasure',
      () async {
        final photo = await f.sendPhoto();
        final imageId = photo.imageId!;
        final key = originalRoomPhotoKey(imageId);
        final keptMessageId = await f.referencePhoto(imageId);
        await f.deleteAndCollect(photo.messageId);
        expect(await f.imageRow(imageId), (
          retained: false,
          ownerId: roomMediaAuthor,
        ));

        await f.eraseAndCollect(const []);

        expect(await f.rooms.getRoomMessageById(keptMessageId), isNotNull);
        expect(
          (await f.rooms.getRoomMessageAttachmentById(
            sharedPhotoAttachmentId,
          ))?.imageId,
          imageId,
          reason: 'The surviving photo link must remain intact',
        );
        expect(await f.imageRow(imageId), (retained: true, ownerId: null));
        expect(await f.images.get(id: imageId), roomPhotoBytes);
        expect(await f.storage.getObject(key), roomPhotoBytes);
      },
    );

    test(
      'keeps a Fact photo whose source message was deleted before erasure',
      () async {
        final photo = await f.sendPhoto();
        final imageId = photo.imageId!;
        final key = originalRoomPhotoKey(imageId);
        await f.pinFact(photo.messageId);
        await f.deleteAndCollect(photo.messageId);
        expect(await f.imageRow(imageId), (
          retained: false,
          ownerId: roomMediaAuthor,
        ));

        await f.eraseAndCollect(const []);

        expect(await f.imageRow(imageId), (retained: true, ownerId: null));
        expect(await f.images.get(id: imageId), roomPhotoBytes);
        expect(await f.storage.getObject(key), roomPhotoBytes);
      },
    );

    test('removes an owned avatar that nothing else references', () async {
      final imageId = await f.images.put(
        authorId: roomMediaAuthor,
        bytes: Stream.value(roomPhotoBytes),
      );
      final key = originalRoomPhotoKey(imageId);
      await f.session.writer.execute(
        Sql.named(
          'UPDATE public."user" SET image_id = @image::uuid '
          'WHERE id = @user',
        ),
        parameters: {'image': imageId, 'user': roomMediaAuthor},
      );
      expect(await f.storage.getObject(key), roomPhotoBytes);

      await f.eraseAndCollect(const []);

      expect(await f.imageRow(imageId), isNull);
      expect(f.storage.objects.keys, isNot(contains(key)));
    });

    test(
      'keeps a shared file downloadable from the surviving account’s message',
      () async {
        final first = await f.sendFile();
        final kept = await f.sendFile(author: roomMediaKeeper);
        final sharedKey = roomFileKey(roomFileBytes);
        expect([first.fileUrl, kept.fileUrl], [sharedKey, sharedKey]);
        expect(await f.storage.getObject(sharedKey), roomFileBytes);

        await f.eraseAndCollect([first.messageId]);

        expect(await f.rooms.getRoomMessageById(kept.messageId), isNotNull);
        expect(
          (await f.rooms.getRoomMessageAttachmentById(kept.id))?.fileUrl,
          sharedKey,
        );
        expect(
          (await f.room.downloadAttachment(
            userId: roomMediaKeeper,
            attachmentId: kept.id,
          )).bytes,
          roomFileBytes,
        );
      },
    );
  });
}
