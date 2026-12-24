import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:tentura_root/utils/jpeg_frame_size.dart';

import '../domain/exception.dart';

const _maxDecodedPixels = 40000000;
const _maxAvatarEdge = 1024;
const _invalidImage = IdWrongException(description: 'Invalid image');

/// Normalizes untrusted JPEG, PNG or GIF bytes for a private avatar upload.
Uint8List preparePrivatePhoto(Uint8List bytes) {
  var image = _decodeFirstFrame(bytes);
  if (math.max(image.width, image.height) > _maxAvatarEdge) {
    if (image.exif.imageIfd.hasOrientation &&
        image.exif.imageIfd.orientation != 1) {
      image = img.bakeOrientation(image);
    }
    final scale = _maxAvatarEdge / math.max(image.width, image.height);
    image = img.copyResize(
      image,
      width: math.max(1, (image.width * scale).round()),
      height: math.max(1, (image.height * scale).round()),
    );
  }
  return img.encodeJpg(image);
}

/// Validate a Request photo without resizing or re-encoding the stored file.
void validateRequestPhoto(Uint8List bytes) {
  _decodeFirstFrame(bytes, allowWebP: true);
}

img.Image _decodeFirstFrame(Uint8List bytes, {bool allowWebP = false}) {
  try {
    final jpeg = readJpegFrameSize(bytes);
    if (jpeg != null) {
      _checkDimensions(jpeg.width, jpeg.height);
      // Even JpegDecoder.startDecode allocates pixel buffers.
      return img.decodeJpg(bytes) ?? (throw _invalidImage);
    }

    final header = ByteData.sublistView(bytes);
    final png = img.PngDecoder();
    if (bytes.length >= 33 && png.isValidFile(bytes)) {
      // The first PNG chunk must be a 13-byte IHDR, even without any IDAT.
      if (header.getUint32(8) != 13 || header.getUint32(12) != 0x49484452) {
        throw _invalidImage;
      }
      _checkDimensions(header.getUint32(16), header.getUint32(20));
      final info = png.startDecode(bytes);
      if (info == null) throw _invalidImage;
      // The decoder can update its dimensions on a subsequent IHDR chunk.
      _checkDimensions(info.width, info.height);
      return png.decodeFrame(0) ?? (throw _invalidImage);
    }

    if (allowWebP &&
        bytes.length >= 12 &&
        header.getUint32(0) == 0x52494646 &&
        header.getUint32(8) == 0x57454250) {
      final decoder = img.WebPDecoder();
      final info = decoder.startDecode(bytes);
      if (info == null) throw _invalidImage;
      _checkDimensions(info.width, info.height);
      return decoder.decodeFrame(0) ?? (throw _invalidImage);
    }

    // GIF87a or GIF89a, followed by the little-endian logical screen size.
    if (bytes.length >= 13 &&
        header.getUint32(0) == 0x47494638 &&
        (header.getUint16(4) == 0x3761 || header.getUint16(4) == 0x3961)) {
      _checkDimensions(
        header.getUint16(6, Endian.little),
        header.getUint16(8, Endian.little),
      );
      final gif = img.GifDecoder();
      final info = gif.startDecode(bytes);
      if (info == null || info.frames.isEmpty) throw _invalidImage;
      final first = info.frames.first;
      _checkDimensions(first.width, first.height);
      return gif.decodeFrame(0) ?? (throw _invalidImage);
    }
  } catch (error) {
    // The decoders can throw on truncated data or missing required chunks.
    if (error
        case img.ImageException() ||
            FormatException() ||
            RangeError() ||
            StateError() ||
            TypeError()) {
      throw _invalidImage;
    }
    rethrow;
  }
  throw _invalidImage;
}

void _checkDimensions(int width, int height) {
  if (width <= 0 || height <= 0) throw _invalidImage;
  // Divide to avoid overflow on untrusted 32-bit PNG dimensions.
  if (width > _maxDecodedPixels ~/ height) {
    throw const IdWrongException(description: 'Image dimensions exceed 40 MP');
  }
}
