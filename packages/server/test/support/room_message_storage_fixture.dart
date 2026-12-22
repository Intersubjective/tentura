import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:postgres/postgres.dart';
import 'package:tentura_server/consts/beacon_fact_card_consts.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/attention_dispatch_repository.dart';
import 'package:tentura_server/data/repository/beacon_fact_card_repository.dart';
import 'package:tentura_server/data/repository/beacon_hierarchy_outbox_repository.dart';
import 'package:tentura_server/data/repository/beacon_hierarchy_repository.dart';
import 'package:tentura_server/data/repository/beacon_repository.dart';
import 'package:tentura_server/data/repository/beacon_room_repository.dart';
import 'package:tentura_server/data/repository/coordination_item_repository.dart';
import 'package:tentura_server/data/repository/image_object_gc_repository.dart';
import 'package:tentura_server/data/repository/image_repository.dart';
import 'package:tentura_server/data/repository/mutating_unit_of_work.dart';
import 'package:tentura_server/data/repository/notification_outbox_repository.dart';
import 'package:tentura_server/data/repository/polling_repository.dart';
import 'package:tentura_server/data/repository/post_lock_repository.dart';
import 'package:tentura_server/data/repository/private_object_gc_repository.dart';
import 'package:tentura_server/data/repository/upload_quota_repository.dart';
import 'package:tentura_server/data/repository/user_block_repository.dart';
import 'package:tentura_server/data/repository/user_erasure_repository.dart';
import 'package:tentura_server/domain/entity/beacon_room_record.dart';
import 'package:tentura_server/domain/entity/task_entity.dart';
import 'package:tentura_server/domain/policy/discussion_product_policy.dart';
import 'package:tentura_server/domain/port/remote_storage_port.dart';
import 'package:tentura_server/domain/port/task_repository_port.dart';
import 'package:tentura_server/domain/use_case/beacon_lifecycle_effects_case.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/domain/use_case/email_digest_case.dart';
import 'package:tentura_server/domain/use_case/task_worker_case.dart';
import 'package:tentura_server/domain/use_case/transactional_attention_case.dart';
import 'package:tentura_server/domain/use_case/user_case.dart';
import 'package:tentura_server/domain/use_case/user_erasure_case.dart';
import 'package:test/test.dart';

import 'disposable_pg_target.dart';
import 'pg_test_public_keys.dart';
import 's3_errors.dart';
import 'user_erasure_test_stack.dart';

const roomMediaAuthor = 'Uad0000000001';
const roomMediaKeeper = 'Uad0000000002';
const _beacon = 'Broommedia001';
const sharedPhotoAttachmentId = 'Aroommedia001';
final roomPhotoBytes = Uint8List.fromList([0xff, 0xd8, 0xff, 0xe0]);
final roomFileBytes = Uint8List.fromList('%PDF-1.7 room plan'.codeUnits);

String originalRoomPhotoKey(String imageId) =>
    'images/$roomMediaAuthor/$imageId.jpg';

String roomFileKey(Uint8List bytes) =>
    'room_attachments/${sha256.convert(bytes)}';

final class RoomMessageStorageFixture {
  RoomMessageStorageFixture(this.db, this.session);

  final TenturaDb db;
  final DisposablePgWriterSession session;
  final storage = RoomMediaMemoryStorage();
  final logger = Logger('RoomMessageStoragePgTest');
  final tasks = _IdleTasks();
  late final env = session.target.databaseEnv;
  late final rooms = BeaconRoomRepository(db);
  late final beacons = BeaconRepository(db);
  late final hierarchy = BeaconHierarchyRepository(db);
  late final uow = MutatingUnitOfWork(db);
  late final quota = UploadQuotaRepository(db);
  late final imageGc = ImageObjectGcRepository(db, storage);
  late final images = ImageRepository(db, storage, quota, imageGc, env, logger);
  late final facts = BeaconFactCardRepository(db, rooms);
  late final room = BeaconRoomCase(
    rooms,
    CoordinationItemRepository(db),
    facts,
    images,
    tasks,
    storage,
    PollingRepository(db),
    quota,
    UserBlockRepository(env, db),
    uow,
    hierarchy,
    const ProductionDiscussionProductPolicy(),
    beaconRepository: beacons,
    postLock: PostLockRepository(db),
    env: env,
    logger: logger,
  );
  late final users = buildDefaultUserRepository(db);
  late final userCase = UserCase(
    images,
    users,
    tasks,
    UserErasureCase(
      UserErasureRepository(db),
      beacons,
      users,
      hierarchy,
      BeaconLifecycleEffectsCase(
        BeaconHierarchyOutboxRepository(db),
        env: env,
        logger: logger,
      ),
      TransactionalAttentionCase(uow, AttentionDispatchRepository(db, logger)),
      imageGc,
      env: env,
      logger: logger,
    ),
    env: env,
    logger: logger,
  );
  var _cleanupPasses = 0;
  late final _worker = TaskWorkerCase(
    images,
    tasks,
    _IdleDigest(),
    NotificationOutboxRepository(db),
    imageObjectGc: imageGc,
    privateObjectGc: PrivateObjectGcRepository(db, storage),
    // Each pass runs after the collectors' cadence, including on back-to-back
    // deletes. Anchor the clock to wall time so new DB jobs are already due.
    clock: () => DateTime.timestamp().add(Duration(minutes: _cleanupPasses)),
    env: env,
    logger: logger,
  );

  Future<void> seed() async {
    final writer = session.writer;
    await writer.execute('''
TRUNCATE public."user", public.image_object_gc, public.private_object_gc CASCADE
''');
    for (final (i, id) in [roomMediaAuthor, roomMediaKeeper].indexed) {
      await writer.execute(
        Sql.named('''
INSERT INTO public."user" (id, display_name, public_key) VALUES (@id, @id, @key)
'''),
        parameters: {'id': id, 'key': pgTestPublicKey('roommedia', i + 1)},
      );
    }
    await writer.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status, published_at)
VALUES ('$_beacon', '$roomMediaKeeper', 'A shared Request', '', 0, now())
''');
    await writer.execute('''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, status, room_access)
VALUES ('$_beacon', '$roomMediaAuthor', 0, 0, ${RoomAccessBits.admitted})
''');
  }

  Future<String> send({
    required String author,
    Uint8List? bytes,
    String? name,
    String? mime,
  }) async =>
      (await room.createMessage(
            beaconId: _beacon,
            userId: author,
            body: 'An update for the room',
            attachmentBytes: bytes == null ? null : Stream.value(bytes),
            attachmentFilename: name,
            attachmentMimeType: mime,
          ))['id']!
          as String;

  Future<BeaconRoomMessageAttachmentRecord> sendPhoto() => _upload(
    author: roomMediaAuthor,
    bytes: roomPhotoBytes,
    name: 'photo.jpg',
    mime: 'image/jpeg',
  );

  Future<BeaconRoomMessageAttachmentRecord> sendFile({
    String author = roomMediaAuthor,
  }) => _upload(
    author: author,
    bytes: roomFileBytes,
    name: 'plan.pdf',
    mime: 'application/pdf',
  );

  Future<BeaconRoomMessageAttachmentRecord> _upload({
    required String author,
    required Uint8List bytes,
    required String name,
    required String mime,
  }) async {
    final messageId = await send(
      author: author,
      bytes: bytes,
      name: name,
      mime: mime,
    );
    final rows = await session.writer.execute(
      Sql.named('''
SELECT id FROM public.beacon_room_message_attachment WHERE message_id = @id
'''),
      parameters: {'id': messageId},
    );
    return (await rooms.getRoomMessageAttachmentById(
      rows.single.single! as String,
    ))!;
  }

  // Uploading the same photo again gives it a new ID, so persist a second
  // attachment row pointing at this specific upload on the keeper's message.
  Future<String> referencePhoto(String imageId) async {
    final messageId = await send(author: roomMediaKeeper);
    await rooms.insertRoomMessageAttachmentImage(
      attachmentId: sharedPhotoAttachmentId,
      messageId: messageId,
      position: 0,
      imageId: imageId,
      mime: 'image/jpeg',
      sizeBytes: roomPhotoBytes.length,
      displayName: 'photo.jpg',
      mutatingUserId: roomMediaKeeper,
    );
    return messageId;
  }

  /// The keeper pins a Fact from [messageId]; its revision snapshots the
  /// attachments, so the photo is referenced without any room message.
  Future<String> pinFact(String messageId) async => (await facts.pinFact(
    beaconId: _beacon,
    factText: 'A plan worth keeping',
    visibility: BeaconFactCardVisibilityBits.public,
    pinnedBy: roomMediaKeeper,
    sourceMessageId: messageId,
  )).id;

  Future<({bool retained, String? ownerId})?> imageRow(String id) async {
    final rows = await session.writer.execute(
      Sql.named('''
SELECT retained_after_erasure, owner_id FROM public.image WHERE id = @id::uuid
'''),
      parameters: {'id': id},
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    return (retained: row[0]! as bool, ownerId: row[1] as String?);
  }

  Future<void> deleteAndCollect(
    String messageId, {
    String author = roomMediaAuthor,
  }) async {
    expect(
      await room.deleteMessage(
        beaconId: _beacon,
        messageId: messageId,
        userId: author,
      ),
      isTrue,
    );
    expect(await rooms.getRoomMessageById(messageId), isNull);
    await collectQueuedObjects();
  }

  Future<void> collectQueuedObjects() async {
    _cleanupPasses++;
    await _worker.tick();
  }

  Future<void> eraseAndCollect(List<String> messageIds) async {
    expect(await userCase.deleteById(id: roomMediaAuthor), isTrue);
    for (final id in messageIds) {
      expect(await rooms.getRoomMessageById(id), isNull, reason: 'message $id');
    }
    await collectQueuedObjects();
  }
}

final class RoomMediaMemoryStorage implements RemoteStoragePort {
  final objects = <String, Uint8List>{};
  final writtenKeys = <String>[];
  final deletedKeys = <String>[];

  @override
  Future<Uint8List> getObject(String path) async =>
      objects[path] ?? (throw noSuchKeyError(path));

  @override
  Future<String> putObject(
    String path,
    Stream<Uint8List> bytes, {
    Map<String, String>? metadata,
  }) async {
    final buffer = BytesBuilder(copy: false);
    await bytes.forEach(buffer.add);
    writtenKeys.add(path);
    objects[path] = buffer.takeBytes();
    return path;
  }

  @override
  Future<void> removeObject(String path) async {
    deletedKeys.add(path);
    objects.remove(path);
  }
}

final class _IdleTasks extends Fake implements TaskRepositoryPort {
  @override
  Future<String> schedule(TaskEntity task) async => 'image-hash-task';

  @override
  Future<T?> acquire<T extends TaskEntity>() async => null;
}

final class _IdleDigest extends Fake implements EmailDigestCase {
  @override
  Future<void> runDue({DateTime? now}) async {}
}
