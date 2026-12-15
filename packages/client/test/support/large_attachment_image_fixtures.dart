import 'dart:convert';
import 'dart:typed_data';

/// A complete square baseline grayscale JPEG, not just a plausible header.
/// The constant-gray image has one block per 8×8 pixels. Each block uses one zero
/// bit for the DC difference and one zero bit for end-of-block. Store only
/// the headers (through SOS) and generate the zero-filled scan, so tests don't
/// need a full-sized encode or a binary asset.
Uint8List largeAttachmentJpeg({int side = 8000}) {
  final header = base64Decode(
    '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAEBAQEBAQEBAQEBAQEBAQEBAQEBAQEB'
    'AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQH/wAALCB9A'
    'H0ABAREA/8QAFAABAAAAAAAAAAAAAAAAAAAAAP/EABQQAQAAAAAAAAAAAAAAAAAA'
    'AAD/2gAIAQEAAD8A',
  );
  // SOF0 stores the height and width as adjacent big-endian uint16s.
  ByteData.sublistView(header)
    ..setUint16(94, side)
    ..setUint16(96, side);
  final blocksPerSide = (side + 7) ~/ 8;
  final scanBytes = (blocksPerSide * blocksPerSide * 2 + 7) ~/ 8;
  return Uint8List(header.length + scanBytes + 2)
    ..setAll(0, header)
    ..setAll(header.length + scanBytes, const [0xff, 0xd9]);
}

/// PNG signature and complete, CRC-checked IHDR for a 10000×10000 image.
/// No IDAT: the dimensions alone are enough to reject this file.
Uint8List oversizedAttachmentPngHeader() =>
    base64Decode('iVBORw0KGgoAAAANSUhEUgAAJxAAACcQCAIAAAA1LPVw');
