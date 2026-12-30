import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart' show XFile;

class VCardContactPicker extends FilePickerPlatform {
  VCardContactPicker(this.names);

  final List<String> names;

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    void Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => [_VCardFile(names)];
}

final class _VCardFile extends PlatformFile {
  _VCardFile(List<String> names)
    : bytes = Uint8List.fromList(
        utf8.encode(
          [
            for (final (index, name) in names.indexed)
              'BEGIN:VCARD\r\nVERSION:3.0\r\nFN:$name\r\nTEL:+1202555010$index\r\nEND:VCARD\r\n',
          ].join(),
        ),
      );

  @override
  String get name => 'contacts.vcf';
  final Uint8List bytes;
  @override
  Uri get uri => Uri.dataFromBytes(bytes);
  @override
  XFile get xFile => XFile.fromData(bytes, name: name);
  @override
  Future<int> length() async => bytes.length;
  @override
  Future<Uint8List> readAsBytes() async => bytes;
  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(bytes);
}
