@Tags(['pg'])
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:postgres/postgres.dart';
import 'package:tentura_server/consts.dart' show kImageExt;
import 'package:tentura_server/consts/beacon_fact_card_consts.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/beacon_access_repository.dart';
import 'package:tentura_server/data/repository/beacon_fact_card_repository.dart';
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
import 'package:tentura_server/domain/entity/fact_copy_outcome.dart';
import 'package:tentura_server/domain/entity/task_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/policy/discussion_product_policy.dart';
import 'package:tentura_server/domain/port/remote_storage_port.dart';
import 'package:tentura_server/domain/port/task_repository_port.dart';
import 'package:tentura_server/domain/room/room_attachment_storage_key.dart';
import 'package:tentura_server/domain/use_case/beacon_fact_card_case.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/domain/use_case/email_digest_case.dart';
import 'package:tentura_server/domain/use_case/task_worker_case.dart';
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/s3_errors.dart';

const _author = 'Umediaauthor1';
const _peer = 'Umediapeer001';
const _beacon = 'Bmediaroom001';
const _destination = 'Bmediaroom002';
const _source = 'Rmediasource1';
const _other = 'Rmediaother01';
final _imageBytes = Uint8List.fromList([0xff, 0xd8, 0xff, 0xe0]);
final _fileBytes = Uint8List.fromList(utf8.encode('%PDF-1.7 room plan'));

String _imagePath(String imageId, [String author = _author]) =>
    'images/$author/$imageId.$kImageExt';

typedef _Media = ({String? imageId, String? fileId, String? fileKey});

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_ROOM_MEDIA_CLEANUP_TEST_DB',
    defaultNamePrefix: 'tentura_test_room_media_cleanup',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late DisposablePgWriterSession session;
  late TenturaDb db;
  late _Fixture f;
  setUpAll(() async {
    session = await setUpDisposablePgWriter(target: target);
    db = openDisposablePgDatabase(target);
  });
  setUp(() async {
    f = _Fixture(db, session);
    await f.seed();
  });
  tearDownAll(() => tearDownDisposablePgWriter(session: session, drift: db));

  group('Room message media lifecycle', () {
    test(
      'deleting an unshared photo commits one cleanup for its author',
      () async {
        final media = await f.attach(image: true);

        expect(await f.delete(), isTrue);

        await f.expectMessageRemoved();
        expect(await f.imageQueue(media.imageId!), [
          containsPair('author_id', _author),
        ], reason: 'the deleted photo has exactly one durable cleanup entry');
        expect(await f.hasImage(media.imageId!), isFalse);
        expect(f.storage.removals, isEmpty);
      },
    );

    test(
      'deleting an unshared file commits one cleanup without removing the object inline',
      () async {
        final media = await f.attach(file: true);
        final key = media.fileKey!;
        expect(key, roomAttachmentStorageKey(_fileBytes));

        expect(await f.delete(), isTrue);

        await f.expectMessageRemoved();
        expect(f.storage.removals, isEmpty);
        expect(await f.storage.getObject(key), _fileBytes);
        expect(
          await f.fileQueue(key),
          hasLength(1),
          reason: 'the deleted file has exactly one durable cleanup entry',
        );
      },
    );

    test(
      'a worker pass removes both unshared objects at their storage paths',
      () async {
        final media = await f.attach(image: true, file: true);
        expect((await f.download(media.fileId!)).bytes, _fileBytes);
        expect(await f.delete(), isTrue);
        expect(
          f.storage.removals,
          isEmpty,
          reason: 'only the worker removes objects',
        );

        await f.tick();

        await expectLater(
          f.download(media.fileId!),
          throwsA(isA<IdNotFoundException>()),
        );
        final paths = [_imagePath(media.imageId!), media.fileKey!];
        expect(f.storage.removals, unorderedEquals(paths));
        for (final path in paths) {
          expect(f.storage.objects.containsKey(path), isFalse);
        }
        expect(await f.imageQueue(media.imageId!), isEmpty);
        expect(await f.fileQueue(media.fileKey!), isEmpty);
      },
    );

    test(
      'a pin keeps its photo and file readable while an unpinned photo is collected',
      () async {
        final pinned = await f.attach(image: true, file: true);
        final fact = await f.pin();
        final unpinned = await f.attach(message: _other, image: true);
        final head = await f.head(fact);
        expect(head, [
          containsPair('imageId', pinned.imageId),
          containsPair('id', pinned.fileId),
        ]);

        expect(await f.delete(), isTrue);
        await f.expectMessageRemoved();
        expect(await f.delete(message: _other), isTrue);
        expect(await f.imageQueue(pinned.imageId!), isEmpty);
        expect(await f.fileQueue(pinned.fileKey!), isEmpty);
        expect(await f.hasImage(pinned.imageId!), isTrue);
        expect(await f.head(fact), head);

        await f.tick();

        expect(await f.images.get(id: pinned.imageId!), _imageBytes);
        expect(await f.storage.getObject(pinned.fileKey!), _fileBytes);
        expect(f.storage.removals, [_imagePath(unpinned.imageId!)]);
      },
    );

    test(
      'deleting the source message keeps both the original and copied Fact media readable',
      () async {
        final original = await f.attach(image: true, file: true);
        final fact = await f.pin();
        final originalHead = await f.head(fact);
        expect(originalHead, [
          containsPair('imageId', original.imageId),
          containsPair('id', original.fileId),
        ]);
        final copy = await f.factCase.copy(
          sourceFactCardId: fact,
          destinationBeaconId: _destination,
          actorUserId: _peer,
        );
        expect(copy.outcome, FactCopyOutcome.created);
        expect(
          (await f.rows(
            'SELECT origin_fact_card_id FROM public.beacon_fact_card WHERE id = @id',
            {'id': copy.factCardId},
          )).single.single,
          fact,
        );
        final entries = await f.head(copy.factCardId);
        final copiedImage = entries.singleWhere(
          (e) => e['kind'] == BeaconRoomMessageAttachmentKind.image,
        );
        final copiedFile = entries.singleWhere(
          (e) => e['kind'] == BeaconRoomMessageAttachmentKind.file,
        );
        final imageId = copiedImage['imageId']! as String;
        final fileId = copiedFile['id']! as String;
        final fileKey = copiedFile['fileKey']! as String;
        expect(imageId, isNot(original.imageId));
        expect(fileId, isNot(original.fileId));
        expect(fileKey, isNot(original.fileKey));
        // Added to the original message after the pin and copy: neither Fact
        // revision owns this photo, so it must not inherit their protection.
        final unpinned = await f.addImage(_source, name: 'extra.jpg');

        expect(await f.delete(), isTrue);
        await f.expectMessageRemoved();
        expect(await f.head(fact), originalHead);
        expect(await f.hasImage(original.imageId!), isTrue);
        expect(await f.imageQueue(original.imageId!), isEmpty);
        expect(await f.fileQueue(original.fileKey!), isEmpty);
        expect(await f.hasImage(imageId), isTrue);
        expect(await f.imageQueue(imageId), isEmpty);
        expect(await f.fileQueue(fileKey), isEmpty);
        await f.tick();

        expect(await f.images.get(id: original.imageId!), _imageBytes);
        // The original revision snapshots the room attachment ID, not an
        // independent Fact download ID. Check its exact stored file key.
        expect(await f.storage.getObject(original.fileKey!), _fileBytes);
        expect(await f.images.get(id: imageId), _imageBytes);
        final downloaded = await f.download(fileId, user: _peer);
        expect(downloaded.bytes, _fileBytes);
        expect(downloaded.mime, 'application/pdf');
        expect(downloaded.fileName, 'plan.pdf');
        expect(f.storage.removals, [_imagePath(unpinned)]);
      },
    );

    test(
      'shared message objects stay readable until their last message is deleted',
      () async {
        final media = await f.attach(image: true, file: true);
        final other = await f.attach(message: _other, file: true);
        expect(other.fileKey, media.fileKey);
        // Two real attachment rows, both referring to the same stored image.
        await f.rooms.insertRoomMessageAttachmentImage(
          attachmentId: 'Amediashared1',
          messageId: _other,
          position: 1,
          imageId: media.imageId!,
          mime: 'image/jpeg',
          sizeBytes: _imageBytes.length,
          displayName: 'shared.jpg',
          mutatingUserId: _author,
        );

        expect(await f.delete(), isTrue);
        await f.expectMessageRemoved();
        expect(await f.imageQueue(media.imageId!), isEmpty);
        expect(await f.fileQueue(media.fileKey!), isEmpty);
        await f.tick();
        expect(f.storage.removals, isEmpty);
        expect(await f.images.get(id: media.imageId!), _imageBytes);
        expect((await f.download(other.fileId!)).bytes, _fileBytes);

        expect(await f.delete(message: _other), isTrue);
        await f.expectMessageRemoved(message: _other);
        await f.tick(at: f.now.add(const Duration(minutes: 5)));
        expect(
          f.storage.removals,
          unorderedEquals([
            _imagePath(media.imageId!),
            media.fileKey!,
          ]),
        );
      },
    );

    test(
      'failed object removals release their leases and retry after backoff',
      () async {
        final media = await f.attach(image: true, file: true);
        final paths = [_imagePath(media.imageId!), media.fileKey!];
        f.storage.failOnce.addAll(paths);
        expect(await f.delete(), isTrue);
        expect(f.storage.removals, isEmpty);

        await f.tick();

        expect(f.storage.removals, unorderedEquals(paths));
        expect(f.storage.successes, isEmpty);
        final failedImage = (await f.imageQueue(media.imageId!)).single;
        final failedFile = (await f.fileQueue(media.fileKey!)).single;
        for (final row in [failedImage, failedFile]) {
          expect(row['attempts'], 1);
          expect(row['last_error'], contains('storage unavailable'));
          expect(row['lease_owner'], isNull);
          expect(row['lease_until'], isNull);
          expect(
            DateTime.parse(row['next_attempt_at']! as String).isAfter(f.now),
            isTrue,
          );
        }
        await expectLater(f.delete(), throwsA(isA<IdNotFoundException>()));
        expect(await f.imageQueue(media.imageId!), [failedImage]);
        expect(await f.fileQueue(media.fileKey!), [failedFile]);
        final deadlines = [
          for (final row in [failedImage, failedFile])
            DateTime.parse(row['next_attempt_at']! as String),
        ];
        final lastRetryAt = deadlines.reduce((a, b) => a.isAfter(b) ? a : b);
        await f.tick(at: lastRetryAt.add(const Duration(minutes: 5)));

        expect(f.storage.removals, unorderedEquals([...paths, ...paths]));
        expect(f.storage.successes, unorderedEquals(paths));
        expect(await f.imageQueue(media.imageId!), isEmpty);
        expect(await f.fileQueue(media.fileKey!), isEmpty);
      },
    );

    test(
      'a repeated delete leaves one unclaimed cleanup job per object',
      () async {
        final media = await f.attach(image: true, file: true);
        expect(await f.delete(), isTrue);

        await expectLater(f.delete(), throwsA(isA<IdNotFoundException>()));

        expect(await f.imageQueue(media.imageId!), [
          containsPair('attempts', 0),
        ]);
        expect(await f.fileQueue(media.fileKey!), [
          containsPair('attempts', 0),
        ]);
        expect(f.storage.removals, isEmpty);
      },
    );

    test(
      'a failure before commit restores both attachment types and rolls back both cleanup jobs',
      () async {
        final media = await f.attach(image: true, file: true);
        final before = await f.attachments();
        final forced = StateError('forced failure after the cleanup enqueue');
        late List<Map<String, Object?>> imagesBeforeRollback;
        late List<Map<String, Object?>> filesBeforeRollback;
        f.uow.beforeCommit = () async {
          // Observe the real writes on the transaction's connection, then fail
          // that transaction instead of simulating a failing GC repository.
          imagesBeforeRollback = await f.imageQueue(media.imageId!);
          filesBeforeRollback = await f.fileQueue(media.fileKey!);
          throw forced;
        };

        await expectLater(f.delete(), throwsA(same(forced)));

        expect(await f.rooms.getRoomMessageById(_source), isNotNull);
        expect(await f.attachments(), before);
        expect(await f.hasImage(media.imageId!), isTrue);
        expect(await f.imageQueue(media.imageId!), isEmpty);
        expect(await f.fileQueue(media.fileKey!), isEmpty);
        expect(f.storage.removals, isEmpty);
        expect(
          imagesBeforeRollback,
          hasLength(1),
          reason:
              'the image cleanup must have been attempted inside the transaction',
        );
        expect(
          filesBeforeRollback,
          hasLength(1),
          reason:
              'the file cleanup must have been attempted inside the same transaction',
        );
      },
    );

    test(
      'an admitted peer cannot delete another author’s media but the author can',
      () async {
        final media = await f.attach(image: true, file: true);
        final before = await f.attachments();
        expect(
          (await f.download(media.fileId!, user: _peer)).bytes,
          _fileBytes,
        );

        await expectLater(
          f.delete(user: _peer),
          throwsA(isA<UnauthorizedException>()),
        );

        expect(await f.rooms.getRoomMessageById(_source), isNotNull);
        expect(await f.attachments(), before);
        expect(await f.hasImage(media.imageId!), isTrue);
        expect(await f.imageQueue(media.imageId!), isEmpty);
        expect(await f.fileQueue(media.fileKey!), isEmpty);
        expect(f.storage.removals, isEmpty);
        expect(await f.delete(), isTrue);
        await f.expectMessageRemoved();
        expect(await f.imageQueue(media.imageId!), hasLength(1));
        expect(await f.fileQueue(media.fileKey!), hasLength(1));
      },
    );

    test(
      'editing only the body keeps both attachments until the message is deleted',
      () async {
        final media = await f.attach(image: true, file: true);
        final before = await f.attachments();
        expect(
          await f.room.editMessage(
            beaconId: _beacon,
            messageId: _source,
            userId: _author,
            newBody: 'New caption',
          ),
          isTrue,
        );

        expect(
          (await f.rooms.getRoomMessageById(_source))?.body,
          'New caption',
        );
        expect(await f.attachments(), before);
        expect(await f.images.get(id: media.imageId!), _imageBytes);
        expect((await f.download(media.fileId!)).bytes, _fileBytes);
        expect(await f.imageQueue(media.imageId!), isEmpty);
        expect(await f.fileQueue(media.fileKey!), isEmpty);
        expect(f.storage.removals, isEmpty);
        expect(await f.delete(), isTrue);
        await f.expectMessageRemoved();
        await f.tick();
        expect(
          f.storage.removals,
          unorderedEquals([
            _imagePath(media.imageId!),
            media.fileKey!,
          ]),
        );
      },
    );
  });
}

final class _Fixture {
  _Fixture(this.db, this.session);

  final TenturaDb db;
  final DisposablePgWriterSession session;
  final storage = _Storage();
  final logger = Logger('RoomMessageMediaCleanupPgTest');
  final tasks = _IdleTasks();
  late final env = session.target.databaseEnv;
  late final imageGc = ImageObjectGcRepository(db, storage);
  late final quota = UploadQuotaRepository(db);
  late final images = ImageRepository(db, storage, quota, imageGc, env, logger);
  late final rooms = BeaconRoomRepository(db);
  late final facts = BeaconFactCardRepository(db, rooms);
  late final hierarchy = BeaconHierarchyRepository(db);
  late final uow = _BeforeCommitUnitOfWork(db);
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
    beaconRepository: BeaconRepository(db),
    postLock: PostLockRepository(db),
    env: env,
    logger: logger,
  );
  late final factCase = BeaconFactCardCase(
    facts,
    rooms,
    images,
    tasks,
    hierarchy,
    BeaconAccessRepository(db),
    env: env,
    logger: logger,
  );
  late DateTime now;
  late final worker = TaskWorkerCase(
    images,
    tasks,
    _IdleDigest(),
    NotificationOutboxRepository(db),
    imageObjectGc: imageGc,
    privateObjectGc: PrivateObjectGcRepository(db, storage),
    clock: () => now,
    env: env,
    logger: logger,
  );

  Future<Result> rows(
    String sql, [
    Map<String, Object?> parameters = const {},
  ]) => session.writer.execute(Sql.named(sql), parameters: parameters);

  Future<void> seed() async {
    for (final (:table, keyColumn: _) in await _fileQueueTables) {
      await session.writer.execute('TRUNCATE public.$table');
    }
    await session.writer.execute('''
TRUNCATE public."user", public.image_object_gc CASCADE
''');
    for (final (i, id) in [_author, _peer].indexed) {
      await rows(
        'INSERT INTO public."user" (id, display_name, public_key) VALUES (@id, @id, @key)',
        {'id': id, 'key': pgTestPublicKey('roommedia', i + 1)},
      );
    }
    await session.writer.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status, published_at)
VALUES ('$_beacon', '$_author', 'Source Request', '', 0, now()),
       ('$_destination', '$_peer', 'Destination Request', '', 0, now())
''');
    await session.writer.execute('''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, status, room_access)
VALUES ('$_beacon', '$_peer', 0, 0, ${RoomAccessBits.admitted})
''');
    await session.writer.execute('''
INSERT INTO public.beacon_room_message (id, beacon_id, author_id, body)
VALUES ('$_source', '$_beacon', '$_author', 'A plan for the room'),
       ('$_other', '$_beacon', '$_author', 'Another update');
''');
  }

  Future<void> _add(
    String message,
    Uint8List bytes,
    String name,
    String mime,
  ) async {
    expect(
      await room.addMessageAttachment(
        beaconId: _beacon,
        userId: _author,
        messageId: message,
        attachmentBytes: Stream.value(bytes),
        attachmentFilename: name,
        attachmentMimeType: mime,
      ),
      isTrue,
    );
  }

  Future<String> addImage(String message, {required String name}) async {
    await _add(message, _imageBytes, name, 'image/jpeg');
    return (await attachments(
          message: message,
        )).singleWhere((r) => r[4] == name)[2]!
        as String;
  }

  Future<_Media> attach({
    String message = _source,
    bool image = false,
    bool file = false,
  }) async {
    final imageId = image ? await addImage(message, name: 'photo.jpg') : null;
    if (!file) return (imageId: imageId, fileId: null, fileKey: null);
    await _add(message, _fileBytes, 'plan.pdf', 'application/pdf');
    final row = (await attachments(
      message: message,
    )).singleWhere((r) => r[1] == BeaconRoomMessageAttachmentKind.file);
    return (
      imageId: imageId,
      fileId: row[0]! as String,
      fileKey: row[3]! as String,
    );
  }

  Future<Result> attachments({String message = _source}) => rows(
    '''
SELECT id, kind, image_id::text, file_url, file_name
FROM public.beacon_room_message_attachment WHERE message_id = @id
ORDER BY position, id
''',
    {'id': message},
  );

  Future<bool> delete({String message = _source, String user = _author}) =>
      room.deleteMessage(beaconId: _beacon, messageId: message, userId: user);

  Future<void> expectMessageRemoved({String message = _source}) async {
    expect(await rooms.getRoomMessageById(message), isNull);
    expect(await attachments(message: message), isEmpty);
  }

  Future<({Uint8List bytes, String mime, String fileName})> download(
    String id, {
    String user = _author,
  }) => room.downloadAttachment(userId: user, attachmentId: id);

  Future<bool> hasImage(String id) async => (await rows(
    'SELECT id FROM public.image WHERE id = @id::uuid',
    {'id': id},
  )).isNotEmpty;

  Future<String> pin() async => (await facts.pinFact(
    beaconId: _beacon,
    factText: 'A plan worth keeping',
    visibility: BeaconFactCardVisibilityBits.public,
    pinnedBy: _author,
    sourceMessageId: _source,
  )).id;

  Future<List<Map<String, Object?>>> head(String id) async {
    final result = await rows(
      '''
SELECT r.attachments_json::text
FROM public.beacon_fact_card f
JOIN public.beacon_fact_card_revision r ON r.fact_card_id = f.id AND r.seq = f.revision_seq
WHERE f.id = @id
''',
      {'id': id},
    );
    return [
      for (final entry
          in jsonDecode(result.single.single! as String) as List<Object?>)
        Map<String, Object?>.from(entry! as Map),
    ];
  }

  static const _queueState =
      'attempts, last_error, next_attempt_at::text AS next_attempt_at, '
      'lease_owner, lease_until::text AS lease_until';

  Future<List<Map<String, Object?>>> imageQueue(String imageId) => _queueRows(
    'SELECT author_id, $_queueState FROM public.image_object_gc '
    r'WHERE image_id = $1::uuid',
    imageId,
  );

  Future<List<({String table, String keyColumn})>>
  _findFileQueueTables() async {
    // Observe durable keyed GC rows without prescribing which outbox owns
    // room files. The retry/lease columns are the existing GC queue contract.
    final tables = await db.customSelect('''
SELECT quote_ident(c.table_name::text) AS relation,
       quote_ident(c.column_name::text) AS key_column
FROM information_schema.columns c
JOIN information_schema.tables t USING (table_catalog, table_schema, table_name)
WHERE c.table_schema = 'public' AND t.table_type = 'BASE TABLE'
  AND c.column_name IN ('object_key', 'storage_key', 'file_key')
  AND 5 = (SELECT count(*) FROM information_schema.columns q
           WHERE q.table_schema = c.table_schema AND q.table_name = c.table_name
             AND q.column_name IN ('attempts', 'last_error', 'next_attempt_at', 'lease_owner', 'lease_until'))
''').get();
    return [
      for (final table in tables)
        (
          table: table.read<String>('relation'),
          keyColumn: table.read<String>('key_column'),
        ),
    ];
  }

  late final _fileQueueTables = _findFileQueueTables();

  Future<List<Map<String, Object?>>> fileQueue(String key) async => [
    for (final (:table, :keyColumn) in await _fileQueueTables)
      ...await _queueRows(
        'SELECT $_queueState FROM public.$table WHERE $keyColumn = \$1',
        key,
      ),
  ];

  Future<List<Map<String, Object?>>> _queueRows(
    String query,
    String id,
  ) async => [
    for (final row
        in await db
            .customSelect(query, variables: [Variable<String>(id)])
            .get())
      row.data,
  ];

  Future<void> tick({DateTime? at}) async {
    now = at ?? DateTime.timestamp();
    await worker.tick();
  }
}

final class _BeforeCommitUnitOfWork extends MutatingUnitOfWork {
  _BeforeCommitUnitOfWork(TenturaDb db) : super(db);

  Future<void> Function()? beforeCommit;

  @override
  Future<T> run<T>({
    required Future<T> Function() action,
    String? actorUserId,
  }) => super.run(
    actorUserId: actorUserId,
    action: () async {
      final result = await action();
      await beforeCommit?.call();
      return result;
    },
  );
}

final class _Storage implements RemoteStoragePort {
  final objects = <String, Uint8List>{};
  final removals = <String>[];
  final successes = <String>[];
  final failOnce = <String>{};

  @override
  Future<Uint8List> getObject(String path) async =>
      objects[path] ?? (throw noSuchKeyError(path));

  @override
  Future<String> putObject(
    String path,
    Stream<Uint8List> bytes, {
    Map<String, String>? metadata,
  }) async {
    final builder = BytesBuilder(copy: false);
    await bytes.forEach(builder.add);
    objects[path] = builder.takeBytes();
    return path;
  }

  @override
  Future<void> removeObject(String path) async {
    removals.add(path);
    if (failOnce.remove(path)) throw StateError('storage unavailable');
    objects.remove(path);
    successes.add(path);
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
