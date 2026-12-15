@Tags(['pg'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
// MultipartFile exposes the media type from http's dependency.
// ignore: depend_on_referenced_packages
import 'package:http_parser/http_parser.dart';
import 'package:image/image.dart' as image;
import 'package:postgres/postgres.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';

import 'package:tentura_server/api/http/request_context_io_adapter.dart';
import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/service/task_worker.dart';
import 'package:tentura_server/domain/port/remote_storage_port.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/env.dart';
import 'package:tentura_server/utils/id.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/s3_errors.dart';
import '../../support/session_database_di_harness.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_IMAGE_DOWNLOAD_TEST_DB',
    defaultNamePrefix: 'tentura_test_image_download',
    useDevBindings: true,
  );
  final skip = await pgSkipReason(target);

  group('Uploaded image downloads', skip: skip, () {
    final storage = _ImageStorage();
    late Uri origin;
    late Uri graphql;
    late Uri requestImage;
    late String author;
    late String authorToken;
    late String objectKey;
    late String viewerToken;
    late http.Client client;
    late Connection writer;
    final jpeg = image.encodeJpg(
      image.Image(width: 8, height: 8)..clear(image.ColorRgb8(90, 30, 60)),
    );

    setUpAll(() async {
      final db = await setUpDisposablePgWriter(target: target);
      addTearDown(() => tearDownDisposablePgWriter(session: db));
      addTearDown(() async {
        getIt.skipDoubleRegistration = false;
        await getIt.reset();
      });
      writer = db.writer;
      final dbEnv = target.databaseEnv;
      final env = Env(
        environment: dbEnv.environment,
        serverUri: dbEnv.serverUri,
        publicOrigin: dbEnv.serverUri.origin,
        publicKey: Env.kJwtPublicKey,
        privateKey: Env.kJwtPrivateKey,
        pgHost: dbEnv.pgHost,
        pgPort: dbEnv.pgPort,
        pgDatabase: dbEnv.pgDatabase,
        pgUsername: dbEnv.pgUsername,
        pgPassword: dbEnv.pgPassword,
        maxConnectionCount: 1,
        constellationDbMaxConcurrent: dbEnv.constellationDbMaxConcurrent,
        workersCount: 1,
        printEnv: false,
        // Rebuild GraphQL's schema for this DI graph in bundled test runs.
        isDebugModeOn: true,
        agentApiEnabled: false,
      );
      getIt
        ..registerSingleton<RemoteStoragePort>(storage)
        // Profile uploads enqueue an image-hash job. Use the real queue on the
        // disposable DB, but do not start a worker processing those jobs.
        ..registerSingletonAsync<TaskWorker>(
          () => TaskWorker.create(env),
          dispose: (worker) => worker.dispose(),
        );
      await configureSessionDatabaseTestGraph(env);
      final router = await getIt.getAsync<RootRouter>();
      final server = await shelf_io.serve(
        requestContextIoAdapter(router.routeHandler()),
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(() => server.close(force: true));
      client = http.Client();
      addTearDown(client.close);

      author = generateId('U');
      final viewer = generateId('U');
      for (final user in [author, viewer]) {
        await db.writer.execute(
          Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @id, @key)
'''),
          parameters: {'id': user, 'key': 'pk-$user'},
        );
      }
      String tokenFor(String id) =>
          getIt<AuthCase>().issueAccessToken(id).rawToken;
      authorToken = tokenFor(author);
      viewerToken = tokenFor(viewer);
      origin = Uri(scheme: 'http', host: '127.0.0.1', port: server.port);
      graphql = origin.resolve(kPathGraphQLEndpointV2);
      final authorization = 'Bearer $authorToken';
      final create = await client.post(
        graphql,
        headers: {
          'authorization': authorization,
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'query': '''
mutation {
  beaconCreate(title: "Image download", description: "A Request with a photo") { id }
}
''',
        }),
      );
      final requestId = _stringField(_result(create, 'beaconCreate'), 'id');
      final uploaded = await _uploadImage(
        client,
        graphql,
        authorToken,
        query: r'''
mutation BeaconAddImage($id: String!, $image: Upload) {
  beaconAddImage(id: $id, image: $image) { imageId }
}
''',
        arguments: {'id': requestId},
        filename: 'request.jpg',
        jpeg: jpeg,
      );
      final imageId = _stringField(
        _result(uploaded, 'beaconAddImage'),
        'imageId',
      );
      objectKey = 'images/$author/$imageId.jpg';
      expect(
        storage.objects[objectKey],
        jpeg,
        reason: 'Multipart upload stored the fixture',
      );
      requestImage = origin.resolve('/api/v2/$objectKey');
    });

    Future<http.Response> signedInGet(Uri uri) => client.get(
      uri,
      headers: {'authorization': 'Bearer $viewerToken'},
    );

    test(
      'an unsigned request to a stored image returns 401 without image bytes',
      () async {
        final response = await client.get(requestImage);
        expect(response.statusCode, HttpStatus.unauthorized);
        expect(response.bodyBytes, isEmpty);
      },
    );

    test(
      'a non-author receives the Request JPEG with private caching',
      () async {
        final response = await signedInGet(requestImage);
        _expectPrivateJpeg(response, jpeg);
      },
    );

    test(
      'an unrelated signed-in user receives the actual profile JPEG with private caching',
      () async {
        final profileJpeg = image.encodeJpg(
          image.Image(width: 8, height: 8)
            ..clear(image.ColorRgb8(20, 110, 150)),
        );
        final updated = await _uploadImage(
          client,
          graphql,
          authorToken,
          query: r'''
mutation ProfileUpdate($image: Upload) {
  userUpdate(image: $image) { id }
}
''',
          arguments: {},
          filename: 'profile.jpg',
          jpeg: profileJpeg,
        );
        expect(_result(updated, 'userUpdate')['id'], author);
        // userUpdate only returns basic profile fields. Read the persisted
        // image ID rather than guessing it from the objects in the fake store.
        final profileImage = await writer.execute(
          Sql.named('SELECT image_id::text FROM public."user" WHERE id = @id'),
          parameters: {'id': author},
        );
        final profileImageId = profileImage.single.single;
        expect(
          profileImageId,
          isA<String>().having((id) => id.isNotEmpty, 'nonempty ID', isTrue),
        );
        final profileKey = 'images/$author/$profileImageId.jpg';
        expect(storage.objects[profileKey], profileJpeg);

        // The viewer is neither the uploader nor a contact of the uploader.
        final response = await signedInGet(
          origin.resolve('/api/v2/$profileKey'),
        );
        _expectPrivateJpeg(response, profileJpeg);
      },
    );

    for (final (name, color) in [
      ('avatar', image.ColorRgb8(20, 150, 40)),
      ('beacon', image.ColorRgb8(120, 45, 80)),
    ]) {
      test('a signed-out visitor can download the $name placeholder', () async {
        final key = 'images/placeholder/$name.jpg';
        final placeholder = image.encodeJpg(
          image.Image(width: 8, height: 8)..clear(color),
        );
        storage.objects[key] = placeholder;
        addTearDown(() => storage.objects.remove(key));

        final response = await client.get(origin.resolve('/api/v2/$key'));
        expect(response.statusCode, HttpStatus.ok);
        expect(response.headers['content-type'], 'image/jpeg');
        expect(response.bodyBytes, placeholder);
      });
    }

    test(
      'a known image URL becomes not found when its storage object is gone',
      () async {
        final before = await signedInGet(requestImage);
        final bytes = storage.objects.remove(objectKey)!;
        addTearDown(() => storage.objects[objectKey] = bytes);
        final missing = await signedInGet(requestImage);

        // A router-level 404 for both requests does not demonstrate storage
        // not-found handling; prove the route served this exact URL first.
        expect(
          (before.statusCode, missing.statusCode),
          (HttpStatus.ok, HttpStatus.notFound),
        );
      },
    );
  });
}

Future<http.Response> _uploadImage(
  http.Client client,
  Uri graphql,
  String token, {
  required String query,
  required Map<String, Object?> arguments,
  required String filename,
  required Uint8List jpeg,
}) async {
  final upload = http.MultipartRequest('POST', graphql)
    ..headers['authorization'] = 'Bearer $token'
    ..fields['operations'] = jsonEncode({
      'query': query,
      'variables': {
        ...arguments,
        'image': {'filename': filename, 'type': 'image/jpeg'},
      },
    })
    ..fields['map'] = jsonEncode({
      '0': ['variables.image'],
    })
    ..files.add(
      http.MultipartFile.fromBytes(
        '0',
        jpeg,
        filename: filename,
        contentType: MediaType('image', 'jpeg'),
      ),
    );
  return http.Response.fromStream(await client.send(upload));
}

void _expectPrivateJpeg(http.Response response, Uint8List jpeg) {
  expect(
    response.statusCode,
    HttpStatus.ok,
    reason: response.request?.url.path,
  );
  expect(response.headers['content-type'], 'image/jpeg');
  expect(response.bodyBytes, jpeg);
  final directives = response.headers['cache-control']?.toLowerCase().split(
    ',',
  );
  expect(directives?.map((value) => value.trim()), contains('private'));
}

Map<String, Object?> _result(http.Response response, String mutation) {
  expect(response.statusCode, HttpStatus.ok, reason: response.body);
  final Object? payload = jsonDecode(response.body);
  if (payload is Map<String, Object?>) {
    expect(payload['errors'], isNull, reason: response.body);
    if (payload['data'] case final Map<String, Object?> data) {
      if (data[mutation] case final Map<String, Object?> result) return result;
    }
  }
  fail('Expected result for $mutation: ${response.body}');
}

String _stringField(Map<String, Object?> data, String field) {
  if (data[field] case final String value) return value;
  fail('Expected a string for $field: $data');
}

final class _ImageStorage implements RemoteStoragePort {
  final objects = <String, Uint8List>{};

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
    objects[path] = buffer.takeBytes();
    return 'test-etag';
  }

  @override
  Future<void> removeObject(String path) async {
    objects.remove(path);
  }
}
