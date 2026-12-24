import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart' show XFile;

import 'package:tentura/data/repository/clipboard_image_repository.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/image_picked.dart';
import 'package:tentura/domain/entity/room_pending_upload.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/pending_attachments.dart';

import '../features/beacon_create/fake_beacon_ports.dart' show kTinyPng;

/// Test data goes in through the public clipboard adapter, without requiring
/// a native clipboard. `isSupported` makes unsupported a capability, not a
/// synthetic picker exception.
class AttachmentFeedbackClipboard extends ClipboardImageRepository {
  AttachmentFeedbackClipboard({required bool supported})
    : super.withReader(
        () => throw StateError('The test supplies clipboard bytes'),
        isSupported: () => supported,
      );

  RoomPendingUpload? next;
  int reads = 0;

  @override
  Future<ClipboardImageReadResult> readImage() async {
    reads++;
    if (next case final upload?) return ClipboardImageReadResult.found(upload);
    return super.readImage();
  }
}

RoomPendingUpload feedbackPhoto(String name, {Uint8List? bytes}) =>
    RoomPendingUpload(
      bytes: bytes ?? Uint8List.fromList(kTinyPng),
      fileName: name,
      mimeType: 'image/png',
    );

/// The cases for which copy already exists use the product's localization.
/// Invalid and empty file feedback do not have l10n keys yet; match their
/// separate user-facing meanings in RU without prescribing entire sentences.
enum AttachmentRejection {
  capacity,
  oversize,
  invalidImage,
  emptyFile;

  Pattern message(L10n l10n) => switch (this) {
    capacity => l10n.beaconRoomAttachmentsTooMany(kMaxRoomMessageAttachments),
    oversize => l10n.beaconRoomAttachmentTooLarge(
      kMaxRoomMessageAttachmentBytes ~/ (1024 * 1024),
    ),
    invalidImage => RegExp(
      '(не удалось.{0,30}(декодировать|прочитать|открыть).{0,30}изображение|'
      '(поврежд[её]н|недопустим|некорректн|неверн).{0,30}изображение|'
      'изображение.{0,30}(поврежд[её]н|недопустим|некорректн)|'
      'не является изображением|не удалось распознать изображение)',
      caseSensitive: false,
    ),
    emptyFile => RegExp(
      '(файл.{0,20}(пуст|нулев)|пуст.{0,12}файл|0 байт)',
      caseSensitive: false,
    ),
  };

  RoomPendingUpload get upload => switch (this) {
    capacity => feedbackPhoto('extra.png'),
    oversize => RoomPendingUpload(
      bytes: Uint8List(kMaxRoomMessageAttachmentBytes + 1),
      fileName: 'oversize.pdf',
      mimeType: 'application/pdf',
    ),
    // Leave the PNG signature intact: a MIME sniff is not an image decode.
    invalidImage => feedbackPhoto(
      'truncated.png',
      bytes: Uint8List.fromList(kTinyPng.take(12).toList()),
    ),
    emptyFile => RoomPendingUpload(
      bytes: Uint8List(0),
      fileName: 'empty.pdf',
      mimeType: 'application/pdf',
    ),
  };
}

class AttachmentFeedbackImages extends ImageRepository {
  List<ImagePicked> next = [];

  @override
  Future<List<ImagePicked>> pickMultipleImages() async => next;
}

class AttachmentFeedbackFiles extends FilePickerPlatform {
  AttachmentFeedbackFiles._();

  RoomPendingUpload? next;

  factory AttachmentFeedbackFiles.install() {
    final previous = FilePickerPlatform.instance;
    final picker = AttachmentFeedbackFiles._();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);
    return picker;
  }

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
  }) async => [_FeedbackFile(next!)];
}

final class _FeedbackFile extends PlatformFile {
  _FeedbackFile(this.upload);

  final RoomPendingUpload upload;

  @override
  String get name => upload.fileName;

  @override
  Uri get uri => Uri.dataFromBytes(upload.bytes!, mimeType: upload.mimeType);

  @override
  XFile get xFile => XFile.fromData(upload.bytes!, name: name);

  @override
  Future<int> length() async => upload.bytes!.length;

  @override
  Future<Uint8List> readAsBytes() async => upload.bytes!;

  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(upload.bytes!);
}

extension AttachmentFeedbackSelection on AttachmentRejection {
  bool get usesPhotos =>
      this == AttachmentRejection.capacity ||
      this == AttachmentRejection.invalidImage;

  void prepare(AttachmentFeedbackImages images, AttachmentFeedbackFiles files) {
    if (!usesPhotos) {
      files.next = upload;
      return;
    }
    images.next = [
      if (this == AttachmentRejection.capacity)
        for (var index = 0; index < kMaxRoomMessageAttachments; index++)
          ImagePicked(
            bytes: Uint8List.fromList(kTinyPng),
            fileName: 'photo-$index.png',
          ),
      ImagePicked(bytes: upload.bytes!, fileName: upload.fileName),
    ];
  }
}

/// Test-only stateful surface that consumes the same picker API as the forms.
class AttachmentFeedbackPickerHost extends StatefulWidget {
  const AttachmentFeedbackPickerHost(this.images, this.clipboard);

  final ImageRepository images;
  final ClipboardImageRepository clipboard;

  @override
  State<AttachmentFeedbackPickerHost> createState() =>
      AttachmentFeedbackPickerHostState();
}

class AttachmentFeedbackPickerHostState
    extends State<AttachmentFeedbackPickerHost>
    with PendingAttachmentsMixin<AttachmentFeedbackPickerHost> {
  @override
  ImageRepository get attachmentImageRepository => widget.images;

  @override
  ClipboardImageRepository get attachmentClipboardRepository =>
      widget.clipboard;

  Future<AttachmentPickOutcome> pick({required bool photos}) =>
      photos ? pickImageAttachments() : pickFileAttachments();

  @override
  Widget build(BuildContext context) => const Scaffold();
}
