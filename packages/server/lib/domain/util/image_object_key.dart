import 'package:tentura_root/consts.dart';

String imageObjectKey(String authorId, String imageId) =>
    '$kImagesPath/$authorId/$imageId.$kImageExt';

final _uploadedImageKey = RegExp(
  '^$kImagesPath/[A-Za-z0-9_-]+/[A-Za-z0-9_-]+\\.$kImageExt\$',
);

bool isUploadedImageObjectKey(String key) =>
    !key.startsWith('$kImagesPath/placeholder/') &&
    _uploadedImageKey.firstMatch(key)?.end == key.length;
