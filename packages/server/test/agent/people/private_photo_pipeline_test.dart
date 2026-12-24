import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
// Dart VM tests support mirrors even when the workspace analyzer hides them.
// ignore: uri_does_not_exist
import 'dart:mirrors' as vm;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:tentura_root/consts.dart' show kMaxPrivateAvatarPixels;
import 'package:tentura_root/utils/jpeg_frame_size.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:test/test.dart';

typedef _PreparePhoto = FutureOr<Uint8List> Function(Uint8List);

final _dimensionsRefusal = isA<IdWrongException>().having(
  (error) => error.description,
  'dimensions-limit description',
  allOf(
    matches(
      RegExp(r'\b(dimensions?|pixels?|megapixels?|mp)\b', caseSensitive: false),
    ),
    matches(
      RegExp(
        r'\b(too large|too many|too big|exceed\w*|limit|maximum|max|over)\b',
        caseSensitive: false,
      ),
    ),
  ),
);

void main() {
  late _PreparePhoto prepare;

  setUpAll(() async {
    prepare = await _openPhotoPipeline();
  });

  test(
    'fits a landscape PNG into a private avatar JPEG without stretching',
    () async {
      final input = _png(width: 3000, height: 2000);

      final jpeg = _decodeAvatarJpeg(await prepare(input));

      expect(jpeg.width, 1024);
      expect(jpeg.height, anyOf(682, 683));
    },
  );

  test('converts a small PNG to JPEG without upscaling it', () async {
    final input = _png(width: 400, height: 300);

    final jpeg = _decodeAvatarJpeg(await prepare(input));

    expect((jpeg.width, jpeg.height), (400, 300));
  });

  test('resizes an oversized JPEG instead of passing it through', () async {
    final input = img.encodeJpg(img.Image(width: 2048, height: 2048));

    final jpeg = _decodeAvatarJpeg(await prepare(input));

    expect((jpeg.width, jpeg.height), (1024, 1024));
  });

  test('converts an animated GIF to a JPEG of only its first frame', () async {
    final animation = img.Image(width: 16, height: 16);
    img.fill(animation, color: img.ColorRgb8(255, 0, 0));
    final blue = img.Image(width: 16, height: 16);
    img.fill(blue, color: img.ColorRgb8(0, 0, 255));
    animation.addFrame(blue);
    final input = img.encodeGif(animation);
    expect(img.decodeGif(input)?.numFrames, 2, reason: 'animated GIF fixture');

    final jpeg = _decodeAvatarJpeg(await prepare(input));

    expect(jpeg.numFrames, 1);
    final center = jpeg.getPixel(jpeg.width ~/ 2, jpeg.height ~/ 2);
    expect(center.r, greaterThan(200));
    expect(center.b, lessThan(60));
  });

  test('refuses a PNG over 40 MP from its header alone', () async {
    await expectLater(
      Future<Uint8List>.sync(() => prepare(_oversizedPngHeader())),
      throwsA(_dimensionsRefusal),
    );
  });

  test(
    'refuses a JPEG over 40 MP from its header with the same error as PNG',
    () async {
      final jpegError = await _refusalFor(prepare, _oversizedJpegHeader());
      final pngError = await _refusalFor(prepare, _oversizedPngHeader());

      expect(jpegError.description, pngError.description);
    },
  );

  test('refuses non-image bytes without returning a JPEG', () async {
    await expectLater(
      Future<Uint8List>.sync(() => prepare(utf8.encode('not an image'))),
      throwsA(isA<IdWrongException>()),
    );
  });
}

// Keep the red baseline runnable without a static import of a new library.
// With no preprocessing, bytes pass through unchanged and the output/refusal
// assertions below exercise what a downstream caller would see. Switch to a
// direct import of preparePrivatePhoto once the production helper exists.
Future<_PreparePhoto> _openPhotoPipeline() async {
  final uri = Uri.parse(
    'package:tentura_server/utils/private_photo_pipeline.dart',
  );
  final source = await Isolate.resolvePackageUri(uri);
  if (source == null || !File.fromUri(source).existsSync()) {
    Uint8List passthrough(Uint8List input) => input;
    return passthrough;
  }
  final library = await vm.currentMirrorSystem().isolate.loadUri(uri);
  return library.getField(#preparePrivatePhoto).reflectee as _PreparePhoto;
}

Uint8List _png({required int width, required int height}) =>
    img.encodePng(img.Image(width: width, height: height, numChannels: 1));

img.Image _decodeAvatarJpeg(Uint8List bytes) {
  expect(bytes.take(2), orderedEquals([0xff, 0xd8]), reason: 'JPEG SOI marker');
  final size = readJpegFrameSize(bytes);
  expect(
    size,
    isNotNull,
    reason: 'the private avatar reader recognizes the JPEG',
  );
  expect(size!.width * size.height, lessThanOrEqualTo(kMaxPrivateAvatarPixels));
  final decoded = img.decodeJpg(bytes);
  expect(decoded, isNotNull, reason: 'the JPEG contains decodable pixels');
  return decoded!;
}

Future<IdWrongException> _refusalFor(
  _PreparePhoto prepare,
  Uint8List input,
) async {
  try {
    await prepare(input);
  } on IdWrongException catch (error) {
    expect(error, _dimensionsRefusal);
    return error;
  }
  fail(
    'Expected a dimensions refusal, but the oversized header returned bytes',
  );
}

// Valid PNG signature and IHDR (8000 x 5001, 8-bit RGB, with CRC), no IDAT.
Uint8List _oversizedPngHeader() => Uint8List.fromList([
  ...[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a], // PNG signature
  ...[0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52], // IHDR length and type
  ...[0, 0, 0x1f, 0x40, 0, 0, 0x13, 0x89], // width and height
  ...[8, 2, 0, 0, 0, 0x78, 0xd4, 0x1f, 0xab], // format and CRC
]);

// JPEG SOI and SOF0 (8000 x 5001, three components), no scan data.
Uint8List _oversizedJpegHeader() => Uint8List.fromList([
  ...[0xff, 0xd8, 0xff, 0xc0, 0, 17], // SOI, SOF0, and SOF0 length
  ...[
    8,
    0x13,
    0x89,
    0x1f,
    0x40,
    3,
  ], // precision, height, width, component count
  ...[1, 0x11, 0, 2, 0x11, 0, 3, 0x11, 0], // component descriptors
]);
