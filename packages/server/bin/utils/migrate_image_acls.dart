import 'dart:convert';
import 'dart:io';

import 'package:injectable/injectable.dart';
import 'package:xml/xml.dart';

import 'package:tentura_server/data/storage/remote_storage.dart';
import 'package:tentura_server/domain/util/image_object_key.dart';
import 'package:tentura_server/env.dart';

Future<void> main() async {
  final env = Env(environment: Environment.test, printEnv: false);
  if (!env.kIsRemoteStorageEnabled) {
    throw StateError(
      'Set S3_ENDPOINT, S3_BUCKET, S3_ACCESS_KEY and S3_SECRET_KEY',
    );
  }
  final storage = createS3Client(env);
  final bucket = env.kS3Bucket;
  final region = await storage.getBucketRegion(bucket);
  var changed = 0;
  await for (final page in storage.listObjectsV2(
    bucket,
    prefix: '$kImagesPath/',
    recursive: true,
  )) {
    for (final object in page.objects) {
      final key = object.key;
      if (key == null || !isUploadedImageObjectKey(key)) continue;
      final pathStyle = env.kS3PathStyle;
      final uri = Uri(
        scheme: storage.useSSL ? 'https' : 'http',
        host: pathStyle ? storage.endPoint : '$bucket.${storage.endPoint}',
        port: storage.port,
        pathSegments: [if (pathStyle) bucket, ...key.split('/')],
        query: 'acl',
      );
      final acl = XmlDocument.parse(await _aclRequest(env, region, uri));
      final grants = acl.rootElement.getElement('AccessControlList');
      if (grants == null) {
        throw StateError('Missing access control list for $key');
      }
      // AllUsers and AuthenticatedUsers are both shared outside the app.
      final hasSharedGrant = grants.findAllElements('URI').any((element) {
        final group = element.innerText;
        return group == 'http://acs.amazonaws.com/groups/global/AllUsers' ||
            group ==
                'http://acs.amazonaws.com/groups/global/AuthenticatedUsers';
      });
      if (!hasSharedGrant) continue;
      await _aclRequest(env, region, uri, makePrivate: true);
      changed++;
    }
  }
  stdout.writeln('Objects changed: $changed');
}

/// The MinIO Dart high-level ACL API does not expose a canned ACL header.
/// Use curl's SigV4 support; feed credentials on stdin, not via argv.
Future<String> _aclRequest(
  Env env,
  String region,
  Uri uri, {
  bool makePrivate = false,
}) async {
  final process = await Process.start('curl', [
    '-q',
    '--silent',
    '--show-error',
    '--fail',
    '--max-time',
    '30',
    '--config',
    '-',
    '--aws-sigv4',
    'aws:amz:$region:s3',
    if (makePrivate) ...[
      '--request',
      'PUT',
      '--header',
      'x-amz-acl: private',
      '--data-binary',
      '',
    ],
    uri.toString(),
  ]);
  final output = process.stdout.transform(utf8.decoder).join();
  final errors = process.stderr.transform(utf8.decoder).join();
  final user = jsonEncode('${env.kS3AccessKey}:${env.kS3SecretKey}');
  await (process.stdin..writeln('user = $user')).close();
  if (await process.exitCode != 0) {
    throw StateError(
      'S3 object ACL request failed for ${uri.path}: ${await errors}',
    );
  }
  return output;
}
