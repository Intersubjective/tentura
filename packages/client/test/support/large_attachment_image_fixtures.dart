import 'dart:convert';
import 'dart:typed_data';

import '../features/beacon_create/fake_beacon_ports.dart' show kTinyPng;

/// A complete square baseline grayscale JPEG, not just a plausible header.
/// The constant-gray image has one block per 8×8 pixels. Each block uses one zero
/// bit for the DC difference and one zero bit for end-of-block. Store only
/// the headers (through SOS) and generate the zero-filled scan, so tests don't
/// need a full-sized encode or a binary asset.
Uint8List largeAttachmentJpeg({int side = 8000}) {
  final header = _attachmentJpegHeader(side);
  final blocksPerSide = (side + 7) ~/ 8;
  final scanBytes = (blocksPerSide * blocksPerSide * 2 + 7) ~/ 8;
  return Uint8List(header.length + scanBytes + 2)
    ..setAll(0, header)
    ..setAll(header.length + scanBytes, const [0xff, 0xd9]);
}

/// A 64×64 JPEG cut after the SOS header, before the scan and EOI marker.
Uint8List attachmentJpegWithoutScan() => _attachmentJpegHeader(64);

Uint8List _attachmentJpegHeader(int side) {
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
  return header;
}

// Signature (8) + chunk length/type (8) + IHDR data (13) + CRC (4).
const _pngHeaderLength = 33;

/// The 1×1 PNG cut after its complete IHDR, with neither IDAT nor IEND.
Uint8List truncatedAttachmentPng() =>
    Uint8List.fromList(kTinyPng.sublist(0, _pngHeaderLength));

/// The same PNG with its IEND intact but its only IDAT removed: the chunk
/// envelope and dimensions can be read, but there are no pixels to decode.
Uint8List attachmentPngWithoutPixels() => Uint8List.fromList([
  ...kTinyPng.take(_pngHeaderLength),
  ...kTinyPng.skip(kTinyPng.length - 12), // Empty IEND with type and CRC.
]);

/// PNG signature and complete, CRC-checked IHDR for a 10000×10000 image.
/// No IDAT: the dimensions alone are enough to reject this file.
Uint8List oversizedAttachmentPngHeader() =>
    base64Decode('iVBORw0KGgoAAAANSUhEUgAAJxAAACcQCAIAAAA1LPVw');
