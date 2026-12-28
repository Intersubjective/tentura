import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:image/image.dart' as img;
import 'package:tentura/consts.dart';
import 'package:tentura/domain/entity/image_picked.dart';
import 'package:tentura_root/domain/contact_import_limits.dart';

import 'contact_file_parser.dart';

enum ContactImportFileLimit implements Exception { size, count }

const kContactFileMaxMegabytes = 5;
const _maxFileBytes = kContactFileMaxMegabytes * 1024 * 1024;

typedef ContactFile = ({
  List<ImportedContact> contacts,
  bool ignoredCapabilities,
});

Future<ContactFile?> pickContactFile() async {
  final files = await FilePicker.pickFiles(
    type: FileType.custom,
    allowedExtensions: ['vcf', 'csv'],
  );
  final file = files.singleOrNull;
  if (file == null) return null;
  if (await file.length() > _maxFileBytes) throw ContactImportFileLimit.size;
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in file.readAsByteStream()) {
    if (bytes.length + chunk.length > _maxFileBytes) {
      throw ContactImportFileLimit.size;
    }
    bytes.add(chunk);
  }

  final extension = file.name.split('.').last.toLowerCase();
  final content = bytes.takeBytes();
  const maxContacts = kContactImportMaxRows + 1;
  final contacts = switch (extension) {
    'vcf' => parseVCard(content, maxContacts: maxContacts, validateFile: true),
    'csv' => parseGoogleContactsCsv(
      content,
      maxContacts: maxContacts,
      validateFile: true,
    ),
    _ => throw const FormatException('Unsupported contact file'),
  };
  if (contacts.length > kContactImportMaxRows) {
    throw ContactImportFileLimit.count;
  }
  return (
    contacts: ImportedContact.mergeByEmail(contacts),
    ignoredCapabilities: extension == 'csv' && hasCapabilityColumn(content),
  );
}

ImagePicked? prepareContactAvatar(Uint8List bytes) {
  const maxDimension = 4096;
  final decoder = img.findDecoderForData(bytes);
  // The EXR decoder constructs its framebuffers during startDecode.
  if (decoder == null || decoder is img.ExrDecoder) return null;
  final info = decoder.startDecode(bytes);
  if (info == null || info.width > maxDimension || info.height > maxDimension) {
    return null;
  }
  final photo = decoder.decodeFrame(0);
  if (photo == null) return null;
  final resized = photo.width > kImageMaxDimension
      ? img.copyResize(photo, width: kImageMaxDimension)
      : photo;
  final bounded = resized.height > kImageMaxDimension
      ? img.copyResize(resized, height: kImageMaxDimension)
      : resized;
  return ImagePicked(bytes: img.encodeJpg(bounded), fileName: 'contact.jpg');
}
