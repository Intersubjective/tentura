import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:injectable/injectable.dart' show Environment;
import 'package:test/test.dart' show addTearDown;

import 'package:tentura_server/data/storage/remote_storage.dart';
import 'package:tentura_server/env.dart';

/// Invokes Env and optionally RemoteStorage in a fresh process, with
/// S3_OBJECT_ACL genuinely absent even if the developer exports it.
Future<List<String?>> readDefaultImageAcl(
  List<String> endpoints, {
  bool upload = false,
}) async {
  final process = await Process.start(
    Platform.resolvedExecutable,
    [
      'test/support/image_upload_acl_probe.dart',
      if (upload) '--upload',
      ...endpoints,
    ],
    environment: Map.of(Platform.environment)..remove('S3_OBJECT_ACL'),
    includeParentEnvironment: false,
  );
  addTearDown(process.kill);
  final output = process.stdout.transform(utf8.decoder).join();
  final errors = process.stderr.transform(utf8.decoder).join();
  final exitCode = await process.exitCode.timeout(
    const Duration(seconds: 45),
    onTimeout: () {
      process.kill(ProcessSignal.sigkill);
      throw StateError('Image storage probe timed out');
    },
  );
  if (exitCode != 0) {
    throw StateError('Image storage probe exited $exitCode: ${await errors}');
  }
  return (jsonDecode(await output) as List<dynamic>).cast<String?>();
}

const imageAclProbeBucket = 'image-acl-test';
const imageAclProbeKey =
    'images/U123456789ab/4e953efe-b45a-450f-8923-dc4b903a7295.jpg';
const imageAclProbeBytes = [0xff, 0xd8, 0xff, 0xd9];

Future<void> main(List<String> arguments) async {
  final upload = arguments.first == '--upload';
  final acls = <String?>[];
  for (final endpoint in arguments.skip(upload ? 1 : 0)) {
    final env = Env(
      environment: Environment.test,
      kS3Endpoint: endpoint,
      kS3Bucket: imageAclProbeBucket,
      kS3AccessKey: 'test-access-key',
      kS3SecretKey: 'test-secret-key',
      kS3PathStyle: true,
      printEnv: false,
    );
    acls.add(env.kS3PutObjectAclValue);
    if (upload) {
      await RemoteStorage(env).putObject(
        imageAclProbeKey,
        Stream.value(Uint8List.fromList(imageAclProbeBytes)),
      );
    }
  }
  stdout.writeln(jsonEncode(acls));
}
