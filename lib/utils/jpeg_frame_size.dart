import 'dart:typed_data';

/// Reads the dimensions of a supported JPEG before decoding any pixel data.
({int width, int height})? readJpegFrameSize(Uint8List bytes) {
  if (bytes.length < 2 || bytes[0] != 0xff || bytes[1] != 0xd8) return null;
  final view = ByteData.sublistView(bytes);
  var offset = 2;

  // The image decoder allocates frame buffers even in startDecode. Read
  // the start-of-frame header directly, before reaching any scan data.
  while (offset < bytes.length && bytes[offset++] == 0xff) {
    while (offset < bytes.length && bytes[offset] == 0xff) {
      offset++;
    }
    if (offset + 2 >= bytes.length) return null;
    final marker = bytes[offset++];
    final length = view.getUint16(offset);
    if (length < 2 || offset + length > bytes.length) return null;

    switch (marker) {
      case 0xc0 || 0xc1 || 0xc2: // Baseline, extended sequential, progressive.
        if (length < 8) return null;
        final height = view.getUint16(offset + 3);
        final width = view.getUint16(offset + 5);
        final components = bytes[offset + 7];
        if (width == 0 ||
            height == 0 ||
            components < 1 ||
            components > 4 ||
            length != 8 + 3 * components) {
          return null;
        }
        for (var component = 0; component < components; component++) {
          final sampling = bytes[offset + 9 + 3 * component];
          final horizontal = sampling >> 4;
          final vertical = sampling & 0xf;
          if (horizontal < 1 ||
              horizontal > 4 ||
              vertical < 1 ||
              vertical > 4) {
            return null;
          }
        }
        return (width: width, height: height);
      case 0xc4 || 0xdb || 0xdd || >= 0xe0 && <= 0xef || 0xfe:
        offset += length;
      default:
        return null;
    }
  }
  return null;
}
