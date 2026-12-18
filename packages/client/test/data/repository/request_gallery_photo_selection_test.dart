import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
// Fake the platform gallery so the production photo conversion runs.
// ignore: depend_on_referenced_packages
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

import 'package:tentura/data/repository/image_repository.dart';

void main() {
  late _Gallery gallery;
  late BeaconImageRepository photos;

  setUp(() {
    final previous = ImagePickerPlatform.instance;
    gallery = _Gallery();
    ImagePickerPlatform.instance = gallery;
    addTearDown(() => ImagePickerPlatform.instance = previous);
    photos = BeaconImageRepository(ImageRepository());
  });

  test(
    'a truncated gallery PNG is not added and the next pick still works',
    () async {
      gallery.selection = [_photo('truncated.png', _pngWithoutIdatOrIend())];
      expect(await photos.pickMultipleImages(), isEmpty);

      gallery.selection = [_validPhoto('replacement.png')];
      final picked = await photos.pickMultipleImages();
      expect(picked.single.fileName, 'replacement.png');
      expect(img.decodeJpg(picked.single.bytes), isNotNull);
    },
  );

  test(
    'a truncated gallery PNG does not discard other selected photos',
    () async {
      gallery.selection = [
        _validPhoto('first.png'),
        _photo('truncated.png', _pngWithoutIdatOrIend()),
        _validPhoto('last.png'),
      ];

      final picked = await photos.pickMultipleImages();

      expect(picked.map((photo) => photo.fileName), ['first.png', 'last.png']);
      expect(
        picked.map((photo) => img.decodeJpg(photo.bytes)),
        everyElement(isNotNull),
      );
    },
  );
}

// Exactly 33 bytes: the PNG signature and a 13-byte 1×1 RGB IHDR with
// CRC 0x907753de. The file ends there, before any IDAT or IEND chunk.
Uint8List _pngWithoutIdatOrIend() =>
    base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1Pe');

XFile _validPhoto(String name) =>
    _photo(name, img.encodePng(img.Image(width: 1, height: 1)));

XFile _photo(String name, Uint8List bytes) => XFile.fromData(
  bytes,
  name: name,
  // Native gets the name from the path; web creates a blob URL.
  path: kIsWeb ? null : name,
);

final class _Gallery extends ImagePickerPlatform {
  List<XFile> selection = [];

  @override
  Future<List<XFile>> getMultiImageWithOptions({
    MultiImagePickerOptions options = const MultiImagePickerOptions(),
  }) async => selection;
}
