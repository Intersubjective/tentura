import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

// Used by the PNG encoder for chunk checksums.
// ignore: depend_on_referenced_packages
import 'package:archive/archive.dart' show getCrc32;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:tentura/consts.dart';
import 'package:tentura/ui/l10n/l10n.dart';

enum RejectedPrivatePhoto {
  textWithJpegExtension('a text file named photo.jpg'),
  corruptJpeg('a JPEG with a truncated scan'),
  oversizedFile('a 14 MiB PNG'),
  oversizedDimensions('a 12000×12000 PNG'),
  oversizedJpeg('a JPEG with oversized dimensions and a truncated scan');

  const RejectedPrivatePhoto(this.description);

  final String description;

  bool get isSizeError => switch (this) {
    oversizedFile || oversizedDimensions || oversizedJpeg => true,
    _ => false,
  };

  ({Uint8List bytes, String name}) get pick => _picks[this]!;
}

final validPrivatePhoto = (
  bytes: img.encodeJpg(
    img.Image(width: 64, height: 64)..clear(img.ColorRgb8(32, 96, 224)),
  ),
  name: 'portrait.jpg',
);

bool isValidPrivatePhotoUpload(List<int>? bytes) {
  if (bytes == null) return false;
  try {
    final image = img.decodeJpg(Uint8List.fromList(bytes));
    if (image == null || image.width != 64 || image.height != 64) return false;
    final pixel = image.getPixel(32, 32);
    return pixel.b > 180 && pixel.r < 80;
  } catch (error) {
    if (error case img.ImageException() || RangeError()) return false;
    rethrow;
  }
}

final _picks = <RejectedPrivatePhoto, ({Uint8List bytes, String name})>{
  RejectedPrivatePhoto.textWithJpegExtension: (
    bytes: Uint8List.fromList(utf8.encode('This is a text file.')),
    name: 'photo.jpg',
  ),
  RejectedPrivatePhoto.corruptJpeg: (
    bytes: _truncatedScan(),
    name: 'corrupt.jpg',
  ),
  RejectedPrivatePhoto.oversizedFile: (
    bytes: _png(64, 64, descriptionPadding: 14 * 1024 * 1024),
    name: 'large-file.png',
  ),
  RejectedPrivatePhoto.oversizedDimensions: (
    bytes: _png(12000, 12000),
    name: 'large-dimensions.png',
  ),
  RejectedPrivatePhoto.oversizedJpeg: (
    bytes: _truncatedScan(oversized: true),
    name: 'large-dimensions.jpg',
  ),
};

Uint8List _truncatedScan({bool oversized = false}) {
  final jpeg = validPrivatePhoto.bytes;
  final scan = Iterable<int>.generate(jpeg.length - 1).firstWhere(
    (offset) => jpeg[offset] == 0xff && jpeg[offset + 1] == 0xda,
  );
  final scanHeaderLength = ByteData.sublistView(jpeg).getUint16(scan + 2);
  // Preserve the SOI, frame and scan headers, but none of the entropy data.
  final bytes = jpeg.sublist(0, scan + 2 + scanHeaderLength);
  if (oversized) {
    final frame = Iterable<int>.generate(scan - 1).firstWhere(
      (offset) => bytes[offset] == 0xff && bytes[offset + 1] == 0xc0,
    );
    final header = ByteData.sublistView(bytes);
    final width = header.getUint16(frame + 7);
    // Keep allocations small if the regression returns and the scan is decoded.
    header.setUint16(frame + 5, kMaxPrivateAvatarPixels ~/ width + 1);
  }
  return bytes;
}

Uint8List _png(int width, int height, {int descriptionPadding = 0}) {
  final header = ByteData(13)
    ..setUint32(0, width)
    ..setUint32(4, height)
    ..setUint8(8, 1); // One-bit grayscale.
  final png = BytesBuilder(copy: false)
    ..add(const [137, 80, 78, 71, 13, 10, 26, 10]);
  void addChunk(String type, List<int> data) {
    final payload = BytesBuilder(copy: false)
      ..add(ascii.encode(type))
      ..add(data);
    final bytes = payload.takeBytes();
    png
      ..add((ByteData(4)..setUint32(0, data.length)).buffer.asUint8List())
      ..add(bytes)
      ..add(
        (ByteData(4)..setUint32(0, getCrc32(bytes))).buffer.asUint8List(),
      );
  }

  addChunk('IHDR', header.buffer.asUint8List());
  if (descriptionPadding > 0) {
    // Valid ancillary data pushes a small image above the original-file cap.
    const keyword = 'Description\x00';
    final description = Uint8List(keyword.length + descriptionPadding)
      ..setAll(0, ascii.encode(keyword))
      ..fillRange(keyword.length, keyword.length + descriptionPadding, 32);
    addChunk('tEXt', description);
  }
  // Each scanline starts with filter 0, followed by packed grayscale pixels.
  addChunk('IDAT', zlib.encode(Uint8List((1 + (width + 7) ~/ 8) * height)));
  addChunk('IEND', const []);
  return png.takeBytes();
}

/// Pumps at most two seconds of frames without waiting for all animations.
Future<void> pumpPrivatePhotoFeedback(WidgetTester tester) async {
  for (var frame = 0; frame < 20; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

List<String> privatePhotoSnackMessages(WidgetTester tester, L10n l10n) => [
  for (final snack in tester.widgetList<SnackBar>(find.byType(SnackBar)))
    tester
        .widgetList<RichText>(
          find.descendant(
            of: find.byWidget(snack.content),
            matching: find.byType(RichText),
            matchRoot: true,
          ),
        )
        .map((text) => text.text.toPlainText())
        .where((text) => text != l10n.copyErrorDetails)
        .join(' '),
];

Map<String, Object?> _catalog(String language) =>
    jsonDecode(File('l10n/app_$language.arb').readAsStringSync())
        as Map<String, Object?>;

Matcher localizedPrivatePhotoError(Locale locale, {required bool size}) {
  final messages = _localizedPhotoErrors(
    size: size,
  ).map((pair) => pair[locale.languageCode]!);
  return predicate<String>(
    messages.contains,
    'a localized ${size ? 'size' : 'format'} error in ${locale.languageCode} with a matching key in both catalogs',
  );
}

Matcher translatedPrivatePhotoError({required bool size}) {
  final translations = _localizedPhotoErrors(size: size);
  return predicate<Map<String, String>>(
    (actual) => translations.any(
      (pair) => actual['en'] == pair['en'] && actual['ru'] == pair['ru'],
    ),
    'the English and Russian wording of one shared ${size ? 'size' : 'format'} translation key',
  );
}

Iterable<Map<String, String>> _localizedPhotoErrors({required bool size}) {
  final englishCatalog = _catalog('en');
  final russianCatalog = _catalog('ru');
  final englishL10n = lookupL10n(const Locale('en'));
  final russianL10n = lookupL10n(const Locale('ru'));
  final englishSize = RegExp(
    'large|big|smaller|dimension|pixel|resolution|size|mb',
  );
  final russianSize = RegExp('больш|размер|пиксел|разрешен|мб');
  final englishFormat = RegExp(
    'format|valid image|invalid (image|photo)|read|damaged|corrupt|unsupported',
  );
  final russianFormat = RegExp(
    'формат|изображени|прочита|поврежден|поддержива',
  );
  return [
    for (final entry in englishCatalog.entries)
      if (entry.value case final String english when !entry.key.startsWith('@'))
        if (russianCatalog[entry.key] case final String russian)
          if (english != russian &&
              english != englishL10n.errorGenericAction &&
              russian != russianL10n.errorGenericAction &&
              (size
                  ? englishSize.hasMatch(english.toLowerCase()) &&
                        russianSize.hasMatch(russian.toLowerCase())
                  : english != englishL10n.personPhotoDimensionsTooLarge &&
                        russian != russianL10n.personPhotoDimensionsTooLarge &&
                        !englishSize.hasMatch(english.toLowerCase()) &&
                        !russianSize.hasMatch(russian.toLowerCase()) &&
                        englishFormat.hasMatch(english.toLowerCase()) &&
                        russianFormat.hasMatch(russian.toLowerCase())))
            {'en': english, 'ru': russian},
  ];
}

Map<String, Object?>? wireRejectsInvalidJpeg(RejectedPrivatePhoto pick) =>
    pick.isSizeError
    ? null
    : {
        'message': 'Invalid JPEG image',
        'extensions': {'code': '1001', 'path': ''},
      };
