import 'dart:typed_data';
import 'package:minio/minio.dart';
import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/port/remote_storage_port.dart';
import 'package:tentura_server/env.dart';

@Singleton(as: RemoteStoragePort)
class RemoteStorage implements RemoteStoragePort {
  RemoteStorage(this.env);

  final Env env;

  late final _remoteStorage = createS3Client(env);

  @override
  Future<Uint8List> getObject(String path) async {
    final stream = await _remoteStorage.getObject(env.kS3Bucket, path);
    final buffer = await stream.cast<Uint8List>().fold(
      BytesBuilder(copy: false),
      (p, e) => p..add(e),
    );
    return buffer.takeBytes();
  }

  @override
  Future<String> putObject(
    String path,
    Stream<Uint8List> bytes, {
    Map<String, String>? metadata,
  }) => _remoteStorage.putObject(
    env.kS3Bucket,
    path,
    bytes,
    metadata: metadata ?? _jpegPutObjectMetadata,
  );

  @override
  Future<void> removeObject(String path) =>
      _remoteStorage.removeObject(env.kS3Bucket, path);

  Map<String, String> get _jpegPutObjectMetadata => {
    kHeaderContentType: kContentTypeJpeg,
    'x-amz-acl': ?env.kS3PutObjectAclValue,
  };
}

/// The same endpoint and addressing settings are used by storage admin tools.
Minio createS3Client(Env env) {
  final endpoint = Uri.parse('//${env.kS3Endpoint}');
  return Minio(
    endPoint: endpoint.host,
    port: endpoint.hasPort ? endpoint.port : null,
    useSSL: env.kS3UseSSL,
    accessKey: env.kS3AccessKey,
    secretKey: env.kS3SecretKey,
    pathStyle: env.kS3PathStyle,
  );
}
