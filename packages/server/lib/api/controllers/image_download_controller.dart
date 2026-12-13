import 'package:minio/minio.dart' show MinioS3Error;
import 'package:shelf/shelf.dart';

import 'package:tentura_server/api/http/cookies.dart';
import 'package:tentura_server/consts.dart';
import 'package:tentura_server/domain/port/remote_storage_port.dart';
import 'package:tentura_server/domain/util/image_object_key.dart';

final class ImageDownloadController {
  const ImageDownloadController(this._storage);

  final RemoteStoragePort _storage;

  /// Mounted behind the same Bearer middleware as room attachments.
  Future<Response> uploaded(String authorId, String fileName) async {
    final key = '$kImagesPath/$authorId/$fileName';
    if (!isUploadedImageObjectKey(key)) return Response.notFound(null);
    return _jpeg(key, cacheControl: 'private, $kCacheControlNoStore');
  }

  Future<Response> placeholder(String fileName) async {
    if (fileName != 'avatar.$kImageExt' && fileName != 'beacon.$kImageExt') {
      return Response.notFound(null);
    }
    return _jpeg('$kImagesPath/placeholder/$fileName');
  }

  Future<Response> _jpeg(String key, {String? cacheControl}) async {
    try {
      return Response.ok(
        await _storage.getObject(key),
        headers: {
          kHeaderContentType: kContentTypeJpeg,
          kHeaderCacheControl: ?cacheControl,
        },
      );
    } on MinioS3Error catch (error) {
      if (error.error?.code != 'NoSuchKey') rethrow;
      return Response.notFound(null);
    }
  }
}
