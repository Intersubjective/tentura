import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_plus/shelf_plus.dart' show Request, Response;
import 'package:test/test.dart';

const _command = 'bin/utils/migrate_image_acls.dart';
const _bucket = 'image-migration-test';
const _photos = [
  'images/U123456789ab/4e953efe-b45a-450f-8923-dc4b903a7295.jpg',
  'images/U123456789ab/9309c7d7-b22b-416e-9f22-eb13f26956ba.jpg',
  'images/U123456789ac/41f159e2-7806-4c28-9ce4-2424c177dca2.jpg',
];
const _placeholders = [
  'images/placeholder/avatar.jpg',
  'images/placeholder/beacon.jpg',
];
const _allUsers = 'http://acs.amazonaws.com/groups/global/AllUsers';
const _owner = '<Owner><ID>fixture-owner</ID></Owner>';
const _jpegBytes = [0xff, 0xd8, 0xff, 0xd9];

void main() {
  test(
    'migration revokes only uploaded images and reports zero on a second run',
    () async {
      // Assert the operator entry point rather than importing a future library.
      expect(
        File(_command).existsSync(),
        isTrue,
        reason: 'Provide an operator command for migrating existing image ACLs',
      );
      final storage = _LegacyImageBucket();
      final server = await shelf_io.serve(
        storage.handle,
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(() => server.close(force: true));
      final origin = Uri.parse('http://127.0.0.1:${server.port}');
      final client = http.Client();
      addTearDown(client.close);

      Future<void> expectPublicVisibility({required bool photosPublic}) async {
        for (final key in [..._photos, ..._placeholders]) {
          final response = await client.get(origin.resolve('/$_bucket/$key'));
          if (photosPublic || _placeholders.contains(key)) {
            expect(response.statusCode, HttpStatus.ok, reason: key);
            expect(response.bodyBytes, _jpegBytes, reason: key);
          } else {
            expect(response.statusCode, HttpStatus.forbidden, reason: key);
          }
        }
      }

      await expectPublicVisibility(photosPublic: true);
      await _runMigration(origin, expectedChanged: 3);
      await expectPublicVisibility(photosPublic: false);
      expect(storage.aclWrites, unorderedEquals(_photos));

      storage.aclWrites.clear();
      await _runMigration(origin, expectedChanged: 0);
      await expectPublicVisibility(photosPublic: false);
      expect(storage.aclWrites, isEmpty);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

Future<void> _runMigration(Uri origin, {required int expectedChanged}) async {
  final process = await Process.start(
    Platform.resolvedExecutable,
    [_command],
    environment: {
      'S3_ENDPOINT': origin.authority,
      'S3_BUCKET': _bucket,
      'S3_ACCESS_KEY': 'fixture-access',
      'S3_SECRET_KEY': 'fixture-secret',
      'S3_USE_SSL': 'false',
      'S3_PATH_STYLE': 'true',
      'ENVIRONMENT': 'test',
    },
    includeParentEnvironment: false,
  );
  addTearDown(process.kill);
  final out = process.stdout.transform(utf8.decoder).join();
  final err = process.stderr.transform(utf8.decoder).join();
  final status = await process.exitCode.timeout(
    const Duration(seconds: 45),
    onTimeout: () {
      process.kill(ProcessSignal.sigkill);
      throw StateError('Image ACL migration did not exit within 45 seconds');
    },
  );
  final diagnostics = 'stdout: ${await out}\nstderr: ${await err}';
  expect(status, 0, reason: diagnostics);
  expect(
    await out,
    matches(
      RegExp(
        '(?:\\bchanged\\s*[:=]?\\s*$expectedChanged\\b|\\b$expectedChanged\\s+(?:objects?\\s+changed|changed)\\b)',
        caseSensitive: false,
      ),
    ),
    reason: diagnostics,
  );
}

/// Implements the S3 list and object-ACL operations used by a storage admin.
/// The anonymous GET observes object visibility after the real CLI exits.
final class _LegacyImageBucket {
  final public = {
    for (final key in [..._photos, ..._placeholders]) key: true,
  };
  final aclWrites = <String>[];

  Future<Response> handle(Request request) async {
    final path = request.url.pathSegments;
    if (path.firstOrNull != _bucket) return Response.notFound(null);
    final query = request.url.queryParameters;
    final signed = request.headers.containsKey('authorization');
    if (path.length == 1 && signed && request.method == 'GET') {
      if (query.containsKey('location')) {
        return _xml('<LocationConstraint>us-east-1</LocationConstraint>');
      }
      final prefix = query['prefix'] ?? '';
      final keys = public.keys.where((key) => key.startsWith(prefix)).toList();
      return _xml('''
<ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">
<Name>$_bucket</Name><Prefix>$prefix</Prefix><KeyCount>${keys.length}</KeyCount>
<MaxKeys>1000</MaxKeys><IsTruncated>false</IsTruncated>
${keys.map((key) => '<Contents><Key>$key</Key><LastModified>2026-01-01T00:00:00Z</LastModified><Size>4</Size><Owner><ID>fixture-owner</ID></Owner></Contents>').join()}
</ListBucketResult>
''');
    }
    final key = path.skip(1).join('/');
    if (!public.containsKey(key)) return Response.notFound(null);
    if (query.containsKey('acl') && signed) {
      if (request.method == 'GET') {
        return _xml('''
<AccessControlPolicy xmlns="http://s3.amazonaws.com/doc/2006-03-01/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
$_owner<AccessControlList>
<Grant><Grantee xsi:type="CanonicalUser"><ID>fixture-owner</ID></Grantee><Permission>FULL_CONTROL</Permission></Grant>
${public[key]! ? '<Grant><Grantee xsi:type="Group"><URI>$_allUsers</URI></Grantee><Permission>READ</Permission></Grant>' : ''}
</AccessControlList></AccessControlPolicy>
''');
      }
      if (request.method == 'PUT') {
        final acl = request.headers['x-amz-acl'];
        final body = await request.readAsString();
        if (acl != 'private' &&
            !(acl == null &&
                body.contains('<AccessControlPolicy') &&
                !body.contains(_allUsers))) {
          return Response.badRequest(body: 'Expected a private object ACL');
        }
        aclWrites.add(key);
        public[key] = false;
        return Response.ok(null);
      }
    }
    if (request.method == 'GET' && !query.containsKey('acl')) {
      return public[key]! || signed
          ? Response.ok(_jpegBytes, headers: {'content-type': 'image/jpeg'})
          : Response.forbidden(null);
    }
    return Response(HttpStatus.methodNotAllowed);
  }
}

Response _xml(String body) =>
    Response.ok(body, headers: {'content-type': 'application/xml'});
