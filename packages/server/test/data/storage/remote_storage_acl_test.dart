import 'dart:io';

import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_plus/shelf_plus.dart' show Response;
import 'package:test/test.dart';

import '../../support/image_upload_acl_probe.dart';

void main() {
  test('a JPEG upload sends only a private ACL or no ACL', () async {
    final puts = <({String? acl, String? type, List<int> bytes})>[];
    final server = await shelf_io.serve(
      (request) async {
        if (request.url.queryParameters.containsKey('location')) {
          return Response.ok(
            '<LocationConstraint>us-east-1</LocationConstraint>',
          );
        }
        if (request.method == 'PUT' &&
            request.url.path == '$imageAclProbeBucket/$imageAclProbeKey') {
          puts.add((
            acl: request.headers['x-amz-acl'],
            type: request.headers['content-type'],
            bytes: await request.read().expand((chunk) => chunk).toList(),
          ));
          return Response.ok(null, headers: {'etag': '"test-etag"'});
        }
        return Response.notFound(null);
      },
      InternetAddress.loopbackIPv4,
      0,
    );
    addTearDown(() => server.close(force: true));

    await readDefaultImageAcl(['127.0.0.1:${server.port}'], upload: true);

    final put = puts.single;
    expect(put.type, 'image/jpeg');
    expect(put.bytes, imageAclProbeBytes);
    expect(put.acl, anyOf('private', isNull));
  }, timeout: const Timeout(Duration(minutes: 1)));
}
