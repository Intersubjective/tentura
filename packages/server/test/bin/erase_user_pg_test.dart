@Tags(['pg'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:postgres/postgres.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:test/test.dart';

import '../support/disposable_pg_target.dart';
import '../support/erasure_child_command_fixture.dart';
import '../support/room_message_storage_fixture.dart';

const _command = 'bin/utils/erase_user.dart';
const _noMatch = 'No matching account eligible for erasure.';
const _targetRequired = 'Set POSTGRES_DBNAME to the database to operate on.';
const _ownedRequest = 'Bad0000000001';
const _bucket = 'erasure-test';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OPERATOR_ERASURE_TEST_DB',
    defaultNamePrefix: 'tentura_test_operator_erasure',
  );
  group('Operator account erasure', () {
    late DisposablePgWriterSession session;
    late RoomMessageStorageFixture f;
    late TenturaDb db;
    late Session writer;

    setUpAll(() async {
      session = await setUpDisposablePgWriter(target: target);
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      writer = session.writer;
      db = openDisposablePgDatabase(target);
      addTearDown(db.close);
    });

    setUp(() async {
      f = RoomMessageStorageFixture(db, session);
      await f.seed();
    });

    for (final (label, arguments) in const <(String, List<String>)>[
      ('no arguments', []),
      ('an unknown flag', ['--user', roomMediaAuthor, '--unknown']),
      ('an empty user id', ['--user', '']),
      ('a whitespace-only user id', ['--user', '   ']),
    ]) {
      test('rejects $label without changing the database', () async {
        final before = await _snapshot(writer);

        final result = await _run(target, arguments);

        expect(result.code, 64, reason: result.err);
        expect(result.err, contains('--user USER_ID [--dry-run]'));
        expect(await _snapshot(writer), before);
      });
    }

    for (final (label, dbName) in const <(String, String?)>[
      ('unset', null),
      ('blank', ''),
    ]) {
      test(
        'requires an explicit database when POSTGRES_DBNAME is $label',
        () async {
          final result = await _run(
            target,
            ['--user', roomMediaAuthor],
            useDisposableName: false,
            dbName: dbName,
          );

          expect(result.code, 64, reason: result.err);
          // `dart run` writes build-hook progress before the script starts.
          final scriptStderr = result.err.replaceFirst(
            RegExp(r'^(?:Running build hooks\.\.\.\s*)+'),
            '',
          );
          expect(scriptStderr.trim(), _targetRequired);
        },
      );
    }

    test(
      'dry-run reports exact counts and preserves rows and storage',
      () async {
        await _seedUploadedImages(f, writer);
        for (var index = 0; index < 4; index++) {
          await seedErasureChildCommand(
            writer,
            actor: roomMediaAuthor,
            command: 'create-child-$index',
          );
        }
        await seedErasureChildCommand(
          writer,
          actor: roomMediaKeeper,
          command: 'create-child',
        );
        for (var index = 0; index < 3; index++) {
          await _sendPdf(f, roomMediaAuthor, 'Author document $index');
        }
        await _sendPdf(f, roomMediaKeeper, 'Keeper document');
        final before = await _snapshot(writer);
        final objectKeys = f.storage.objects.keys.toSet();
        // Four documents and three uploaded images, including the keeper’s.
        expect(objectKeys, hasLength(7));

        final result = await _runWithStorage(target, f, [
          '--user',
          roomMediaAuthor,
          '--dry-run',
        ]);

        expect(result.code, 0, reason: result.err);
        final lines = const LineSplitter().convert(result.out);
        expect(lines, hasLength(1));
        expect(lines.single, startsWith('dry-run user=$roomMediaAuthor '));
        _expectCount(
          lines.single,
          '(?:owned[ _-]?)?(?:requests?|beacons?)',
          1,
        );
        _expectCount(lines.single, '(?:beacon[ _-]?)?child[ _-]?commands?', 4);
        _expectCount(
          lines.single,
          'room[ _-]?(?:message[ _-]?)?attachments?',
          3,
        );
        _expectCount(lines.single, '(?:uploaded[ _-]?)?images?', 2);
        expect(await _snapshot(writer), before);
        await f.collectQueuedObjects();
        expect(f.storage.deletedKeys, isEmpty);
        expect(f.storage.objects.keys, unorderedEquals(objectKeys));
      },
    );

    test(
      'erases an existing account with child commands and makes reruns safe',
      () async {
        await seedErasureChildCommand(
          writer,
          actor: roomMediaAuthor,
          command: 'create-child',
        );
        await seedErasureChildCommand(
          writer,
          actor: roomMediaKeeper,
          command: 'create-child',
        );
        expect(await erasureAccountCount(writer, roomMediaAuthor), 1);
        final commandsBefore = (await _snapshot(
          writer,
        ))['beacon_child_commands']!;
        expect(commandsBefore, hasLength(2));
        final keptCommands = commandsBefore.where(
          (row) => row.contains(roomMediaKeeper),
        );
        expect(keptCommands, hasLength(1));

        final result = await _run(target, ['--user', roomMediaAuthor]);

        expect(result.code, 0, reason: result.err);
        expect(const LineSplitter().convert(result.out), [
          'erasure user=$roomMediaAuthor',
        ]);
        expect(await erasureAccountCount(writer, roomMediaAuthor), 0);
        expect(await erasureAccountCount(writer, roomMediaKeeper), 1);
        final afterErasure = await _snapshot(writer);
        expect(afterErasure['beacon_child_commands'], keptCommands);

        final rerun = await _run(target, ['--user', roomMediaAuthor]);

        expect(rerun.code, 0, reason: rerun.err);
        expect(rerun.out.trim(), _noMatch);
        expect(await _snapshot(writer), afterErasure);
      },
    );

    test(
      'reports an unknown account without modifying existing data',
      () async {
        const unknown = 'Uad0000000003';
        expect(await erasureAccountCount(writer, unknown), 0);
        await seedErasureChildCommand(
          writer,
          actor: roomMediaAuthor,
          command: 'create-child',
        );
        final before = await _snapshot(writer);

        final result = await _run(target, ['--user', unknown]);

        expect(result.code, 0, reason: result.err);
        expect(result.out.trim(), _noMatch);
        expect(await _snapshot(writer), before);
      },
    );

    test(
      'operator erasure removes only the target’s attachment objects in a shared room',
      () async {
        final photo = await f.sendPhoto();
        final file = await f.sendFile();
        final retainedBytes = await _sendPdf(
          f,
          roomMediaKeeper,
          'Keeper document',
        );
        final retained = roomFileKey(retainedBytes);
        final removed = [originalRoomPhotoKey(photo.imageId!), file.fileUrl!];
        expect(f.storage.objects.keys, unorderedEquals([...removed, retained]));

        final result = await _runWithStorage(target, f, [
          '--user',
          roomMediaAuthor,
        ]);

        expect(result.code, 0, reason: result.err);
        expect(await erasureAccountCount(writer, roomMediaAuthor), 0);
        // Allow the production worker to process durable erasure jobs if the
        // command scheduled cleanup rather than deleting objects synchronously.
        await f.collectQueuedObjects();
        expect(f.storage.deletedKeys, containsAll(removed));
        expect(f.storage.deletedKeys, isNot(contains(retained)));
        expect(f.storage.objects.keys, [retained]);
        expect(await f.storage.getObject(retained), retainedBytes);
      },
    );

    test(
      'operator erasure removes the target’s avatar and Request images only',
      () async {
        final (avatar, requestImage, retained) = await _seedUploadedImages(
          f,
          writer,
        );
        expect(
          f.storage.objects.keys,
          unorderedEquals([avatar, requestImage, retained]),
        );

        final result = await _runWithStorage(target, f, [
          '--user',
          roomMediaAuthor,
        ]);

        expect(result.code, 0, reason: result.err);
        expect(await erasureAccountCount(writer, roomMediaAuthor), 0);
        await f.collectQueuedObjects();
        expect(f.storage.deletedKeys, containsAll([avatar, requestImage]));
        expect(f.storage.deletedKeys, isNot(contains(retained)));
        expect(f.storage.objects.keys, [retained]);
        expect(await f.storage.getObject(retained), roomPhotoBytes);
      },
    );
  }, skip: await pgSkipReason(target));
}

// Snapshot the seeded rows as well as storage jobs, not just row counts:
// blank input and preview must not even scrub or queue data for later removal.
Future<Map<String, List<String>>> _snapshot(Session writer) async => {
  for (final table in const [
    '"user"',
    'beacon',
    'beacon_child_commands',
    'beacon_participant',
    'beacon_room_message',
    'beacon_room_message_attachment',
    'image',
    'beacon_image',
    'image_object_gc',
    'private_object_gc',
    'upload_daily_usage',
  ])
    table: [
      for (final row in await writer.execute(
        'SELECT row_to_json(t)::text AS snapshot FROM public.$table t ORDER BY snapshot',
      ))
        row.single! as String,
    ],
};

Future<Uint8List> _sendPdf(
  RoomMessageStorageFixture f,
  String author,
  String contents,
) async {
  final bytes = Uint8List.fromList(utf8.encode('%PDF-1.7 $contents'));
  await f.send(
    author: author,
    bytes: bytes,
    name: 'document.pdf',
    mime: 'application/pdf',
  );
  return bytes;
}

Future<(String, String, String)> _seedUploadedImages(
  RoomMessageStorageFixture f,
  Session writer,
) async {
  Future<String> upload(String owner) =>
      f.images.put(authorId: owner, bytes: Stream.value(roomPhotoBytes));
  final avatar = await upload(roomMediaAuthor);
  final requestImage = await upload(roomMediaAuthor);
  final retained = await upload(roomMediaKeeper);
  for (final (id, image) in [
    (roomMediaAuthor, avatar),
    (roomMediaKeeper, retained),
  ]) {
    await writer.execute(
      Sql.named(
        'UPDATE public."user" SET image_id = @image::uuid WHERE id = @id',
      ),
      parameters: {'id': id, 'image': image},
    );
  }
  await writer.execute(
    Sql.named('''
INSERT INTO public.beacon (id, user_id, title, description, status, published_at)
VALUES (@id, @owner, 'Spare tools', 'Looking for spare tools', 0, now())
'''),
    parameters: {'id': _ownedRequest, 'owner': roomMediaAuthor},
  );
  await writer.execute(
    Sql.named(
      'INSERT INTO public.beacon_image (beacon_id, image_id) VALUES (@id, @image::uuid)',
    ),
    parameters: {'id': _ownedRequest, 'image': requestImage},
  );
  return (
    originalRoomPhotoKey(avatar),
    originalRoomPhotoKey(requestImage),
    'images/$roomMediaKeeper/$retained.jpg',
  );
}

void _expectCount(String line, String category, int count) {
  // Allow labels in prose, snake_case, camelCase, or JSON without treating a
  // count for an adjacent category as evidence for this one.
  expect(
    line,
    matches(
      RegExp(
        '\\b(?:$category"?\\s*[:=]\\s*$count\\b|$count\\s+$category\\b)',
        caseSensitive: false,
      ),
    ),
    reason: 'Expected $count for the $category count',
  );
}

typedef _CliResult = ({int code, String out, String err});

Future<_CliResult> _run(
  DisposablePgTarget target,
  List<String> arguments, {
  bool useDisposableName = true,
  String? dbName,
  Map<String, String> storageEnv = const {},
}) async {
  expect(
    File(_command).existsSync(),
    isTrue,
    reason: 'Operators have no account-erasure command at $_command.',
  );
  final pg = target.databaseEnv;
  final process = await Process.start(
    Platform.resolvedExecutable,
    ['run', _command, ...arguments],
    includeParentEnvironment: false,
    environment: {
      'POSTGRES_HOST': pg.pgHost,
      'POSTGRES_PORT': '${pg.pgPort}',
      'POSTGRES_USERNAME': pg.pgUsername,
      'POSTGRES_PASSWORD': pg.pgPassword,
      'POSTGRES_MAXCONN': '1',
      'POSTGRES_DBNAME': ?(useDisposableName ? pg.pgDatabase : dbName),
      ...storageEnv,
    },
  );
  try {
    final [code, out, err] = await Future.wait<Object>([
      process.exitCode,
      process.stdout.transform(utf8.decoder).join(),
      process.stderr.transform(utf8.decoder).join(),
    ]).timeout(const Duration(seconds: 45));
    return (code: code as int, out: out as String, err: err as String);
  } finally {
    process.kill(ProcessSignal.sigkill);
    await process.exitCode.timeout(const Duration(seconds: 5));
  }
}

// The CLI runs in a separate process. Share the fixture’s fake storage over
// loopback so either the CLI or the real background collector can delete keys.
Future<_CliResult> _runWithStorage(
  DisposablePgTarget target,
  RoomMessageStorageFixture f,
  List<String> arguments,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    final response = request.response;
    final parts = request.uri.pathSegments;
    if (request.method == 'GET' &&
        request.uri.queryParameters.containsKey('location')) {
      response.headers.contentType = ContentType('application', 'xml');
      response.write('<LocationConstraint>us-east-1</LocationConstraint>');
    } else if (request.method == 'DELETE' &&
        parts.length > 1 &&
        parts.first == _bucket) {
      await f.storage.removeObject(parts.skip(1).join('/'));
      response.statusCode = HttpStatus.noContent;
    } else {
      response.statusCode = HttpStatus.notImplemented;
    }
    await response.close();
  });
  try {
    return await _run(
      target,
      arguments,
      storageEnv: {
        'S3_ENDPOINT': '${server.address.address}:${server.port}',
        'S3_BUCKET': _bucket,
        'S3_ACCESS_KEY': 'erasure-test-access',
        'S3_SECRET_KEY': 'erasure-test-secret',
        'S3_USE_SSL': 'false',
        'S3_PATH_STYLE': 'true',
      },
    );
  } finally {
    await server.close(force: true);
  }
}
