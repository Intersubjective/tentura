import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:tentura_root/utils/attachment_mime.dart';
import 'package:tentura_root/utils/infer_image_mime_from_bytes.dart';
import 'package:tentura_root/utils/jpeg_frame_size.dart';

import 'package:tentura/data/repository/clipboard_image_repository.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/design_system/components/server_image_provider.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/room_pending_upload.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart' show showSnackBar;

/// Cmd+V on Apple platforms, Ctrl+V elsewhere (no Shift/Alt).
bool isPasteShortcutPressed() {
  final keyboard = HardwareKeyboard.instance;
  final isApple =
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.iOS;
  final primary = isApple ? keyboard.isMetaPressed : keyboard.isControlPressed;
  final other = isApple ? keyboard.isControlPressed : keyboard.isMetaPressed;
  return primary &&
      !other &&
      !keyboard.isShiftPressed &&
      !keyboard.isAltPressed;
}

enum AttachmentPickOutcome {
  added,
  noSelection,
  capacity,
  oversize,
  invalidImage,
  emptyFile,
  unsupported,
  readFailed,
}

/// Attachments picked for a message that is not sent yet: images from the
/// gallery, files, or an image pasted from the clipboard. Shared by the room
/// composer and the new-Post form, so both keep the same limits.
mixin PendingAttachmentsMixin<T extends StatefulWidget> on State<T> {
  /// In the order the user added them.
  final List<RoomPendingUpload> pendingUploads = [];

  // The host can stay mounted after sending. Each selection belongs to the
  // draft it started in, even if the picker or decoder finishes much later.
  int _draftGeneration = 0;

  bool _isCurrentDraft(int generation) =>
      mounted && _draftGeneration == generation;

  ImageRepository get attachmentImageRepository;

  ClipboardImageRepository get attachmentClipboardRepository;

  /// Called after [pendingUploads] gained or lost an item.
  void onPendingUploadsChanged() {}

  int get remainingAttachmentSlots =>
      kMaxRoomMessageAttachments - pendingUploads.length;

  void addPendingUpload(RoomPendingUpload upload) {
    setState(() => pendingUploads.add(upload));
    onPendingUploadsChanged();
  }

  void removePendingUpload(int index) {
    setState(() => pendingUploads.removeAt(index));
    onPendingUploadsChanged();
  }

  void clearPendingUploads() {
    setState(() {
      _draftGeneration++;
      pendingUploads.clear();
    });
    onPendingUploadsChanged();
  }

  void _snack(String message) {
    if (!mounted) {
      return;
    }
    showSnackBar(context, text: message);
  }

  bool get supportsImagePaste => attachmentClipboardRepository.isSupported;

  AttachmentPickOutcome _report(AttachmentPickOutcome outcome) {
    if (!mounted) return outcome;
    final l10n = L10n.of(context)!;
    final message = switch (outcome) {
      AttachmentPickOutcome.capacity => l10n.beaconRoomAttachmentsTooMany(
        kMaxRoomMessageAttachments,
      ),
      AttachmentPickOutcome.oversize => l10n.beaconRoomAttachmentTooLarge(
        kMaxRoomMessageAttachmentBytes ~/ (1024 * 1024),
      ),
      AttachmentPickOutcome.invalidImage =>
        l10n.beaconRoomAttachmentInvalidImage,
      AttachmentPickOutcome.emptyFile => l10n.beaconRoomAttachmentEmptyFile,
      AttachmentPickOutcome.unsupported =>
        l10n.beaconRoomAttachPasteImageUnsupported,
      AttachmentPickOutcome.readFailed =>
        l10n.beaconRoomAttachPasteImageReadFailed,
      _ => null,
    };
    if (message != null) _snack(message);
    return outcome;
  }

  Future<AttachmentPickOutcome> _tryAdd(
    int generation,
    RoomPendingUpload upload,
  ) async {
    if (!_isCurrentDraft(generation)) return AttachmentPickOutcome.noSelection;
    if (upload.bytes case final bytes?) {
      if (bytes.isEmpty) return AttachmentPickOutcome.emptyFile;
      if (bytes.length > kMaxRoomMessageAttachmentBytes) {
        return AttachmentPickOutcome.oversize;
      }
      if (upload.mimeType.startsWith('image/')) {
        final decodable = await _isDecodableImage(bytes);
        if (!_isCurrentDraft(generation)) {
          return AttachmentPickOutcome.noSelection;
        }
        if (!decodable) return AttachmentPickOutcome.invalidImage;
      }
    }
    if (remainingAttachmentSlots <= 0) return AttachmentPickOutcome.capacity;
    addPendingUpload(upload);
    return AttachmentPickOutcome.added;
  }

  /// file_picker 12 dropped `PlatformFile.extension`; derive from `name`.
  static String? _extensionFromFileName(String name) {
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) {
      return null;
    }
    return name.substring(dot + 1).trim();
  }

  Future<AttachmentPickOutcome> pickImageAttachments() async {
    if (remainingAttachmentSlots <= 0) {
      return _report(AttachmentPickOutcome.capacity);
    }
    final generation = _draftGeneration;
    final picks = await attachmentImageRepository.pickMultipleImages();
    return _addSelection(
      generation,
      picks,
      (p) => _tryAdd(
        generation,
        RoomPendingUpload(
          bytes: p.bytes,
          fileName: p.fileName,
          mimeType: inferImageMimeFromLeadingBytes(p.bytes) ?? 'image/jpeg',
        ),
      ),
    );
  }

  Future<AttachmentPickOutcome> _addSelection<Selection>(
    int generation,
    Iterable<Selection> selection,
    Future<AttachmentPickOutcome> Function(Selection) accept,
  ) async {
    if (!_isCurrentDraft(generation)) return AttachmentPickOutcome.noSelection;
    var result = AttachmentPickOutcome.noSelection;
    var slots = remainingAttachmentSlots;
    for (final item in selection) {
      if (slots <= 0 || remainingAttachmentSlots <= 0) {
        return _report(AttachmentPickOutcome.capacity);
      }
      final current = await accept(item);
      if (!_isCurrentDraft(generation)) {
        return AttachmentPickOutcome.noSelection;
      }
      if (current == AttachmentPickOutcome.added) slots--;
      if (result == AttachmentPickOutcome.noSelection ||
          result == AttachmentPickOutcome.added) {
        result = current;
      }
    }
    return _report(result);
  }

  /// Ctrl/Cmd+V also pastes text; only report image-specific feedback when
  /// the clipboard actually contains an image.
  Future<AttachmentPickOutcome> pasteImageAttachment({
    bool fromKeyboard = false,
  }) async {
    if (!supportsImagePaste) {
      return fromKeyboard
          ? AttachmentPickOutcome.unsupported
          : _report(AttachmentPickOutcome.unsupported);
    }
    if (!fromKeyboard && remainingAttachmentSlots <= 0) {
      return _report(AttachmentPickOutcome.capacity);
    }
    final generation = _draftGeneration;
    final ClipboardImageReadResult result;
    try {
      result = await attachmentClipboardRepository.readImage();
    } on Object catch (_) {
      if (!_isCurrentDraft(generation)) {
        return AttachmentPickOutcome.noSelection;
      }
      return fromKeyboard
          ? AttachmentPickOutcome.readFailed
          : _report(AttachmentPickOutcome.readFailed);
    }
    if (!_isCurrentDraft(generation)) return AttachmentPickOutcome.noSelection;
    if (result.upload case final upload?) {
      return _addSelection(
        generation,
        [upload],
        (item) => _tryAdd(generation, item),
      );
    }
    if (result.outcome == ClipboardImageReadOutcome.unsupported) {
      return fromKeyboard
          ? AttachmentPickOutcome.unsupported
          : _report(AttachmentPickOutcome.unsupported);
    }
    if (!fromKeyboard) {
      _snack(L10n.of(context)!.beaconRoomAttachPasteImageNotFound);
    }
    return AttachmentPickOutcome.noSelection;
  }

  Future<AttachmentPickOutcome> pickFileAttachments() async {
    if (remainingAttachmentSlots <= 0) {
      return _report(AttachmentPickOutcome.capacity);
    }
    final generation = _draftGeneration;
    final files = await FilePicker.pickFiles();
    return _addSelection(generation, files, (file) async {
      if (await file.length() > kMaxRoomMessageAttachmentBytes) {
        return AttachmentPickOutcome.oversize;
      }
      final bytes = await file.readAsBytes();
      return _tryAdd(
        generation,
        RoomPendingUpload(
          bytes: bytes,
          fileName: file.name,
          mimeType:
              inferImageMimeFromLeadingBytes(bytes) ??
              attachmentMimeFromExtension(
                _extensionFromFileName(file.name) ?? '',
              ),
        ),
      );
    });
  }
}

Future<bool> _isDecodableImage(Uint8List bytes) async {
  try {
    // Even JPEG startDecode can allocate frame buffers. Check the cap from
    // the JPEG header before invoking its decoder.
    final isJpeg = inferImageMimeFromLeadingBytes(bytes) == 'image/jpeg';
    final decoder = isJpeg ? img.JpegDecoder() : img.findDecoderForData(bytes);
    if (decoder == null) return false;
    final size = switch (decoder) {
      img.JpegDecoder() => readJpegFrameSize(bytes),
      _ => switch (decoder.startDecode(bytes)) {
        img.DecodeInfo(:final width, :final height) => (
          width: width,
          height: height,
        ),
        null => null,
      },
    };
    const maxPixels = 64 * 1024 * 1024;
    if (size == null ||
        size.height <= 0 ||
        size.width <= 0 ||
        size.width > maxPixels ~/ size.height) {
      return false;
    }

    final input = (bytes: bytes, decoder: decoder);
    // Avoid starting a worker for icon-sized images. Bound both encoded
    // bytes and pixel count; a very small file can declare a large frame.
    if (bytes.length <= 1024 && size.width <= (64 * 64) ~/ size.height) {
      return _decodeImageFrame(input);
    }
    return await (kIsWeb
        ? _decodeBrowserImageFrame(bytes)
        : compute(_decodeImageFrame, input));
  } on Object catch (error) {
    if (error case img.ImageException() || FormatException() || RangeError()) {
      return false;
    }
    rethrow;
  }
}

bool _decodeImageFrame(({Uint8List bytes, img.Decoder decoder}) input) =>
    switch (input.decoder) {
      final img.JpegDecoder decoder => decoder.decode(input.bytes) != null,
      final decoder => decoder.decodeFrame(0) != null,
    };

// Web compute runs on the calling isolate. Use the async browser codec for
// larger images rather than inflating them in Dart on the UI event loop.
Future<bool> _decodeBrowserImageFrame(Uint8List bytes) async {
  try {
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 1);
    try {
      (await codec.getNextFrame()).image.dispose();
      return true;
    } finally {
      codec.dispose();
    }
  } on Exception {
    return false;
  }
}

/// A square attachment thumbnail with an optional remove button, or a file chip.
class PendingAttachmentPreview extends StatelessWidget {
  const PendingAttachmentPreview({
    required this.upload,
    required this.onRemove,
    this.size = 72,
    this.image,
    super.key,
  });

  final RoomPendingUpload upload;

  /// Null while sending: the attachment can no longer be removed.
  final VoidCallback? onRemove;

  /// Side of the square image thumbnail.
  final double size;

  /// Overrides the default photo for attachments with their own image content.
  final Widget? image;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isImage = upload.mimeType.toLowerCase().startsWith('image/');
    if (image == null && !isImage) {
      return InputChip(
        label: Text(
          upload.fileName.trim().isEmpty
              ? L10n.of(context)!.beaconRoomAttachmentUntitled
              : upload.fileName,
          style: theme.textTheme.labelMedium,
          overflow: TextOverflow.ellipsis,
        ),
        onDeleted: onRemove,
      );
    }
    final remove = onRemove;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        SizedBox.square(
          dimension: size,
          child:
              image ??
              ClipRRect(
                borderRadius: BorderRadius.circular(TenturaRadii.cardDense),
                child: switch (upload) {
                  PickedRoomUpload(:final bytes) => Image.memory(
                    bytes,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => Icon(
                      Icons.broken_image_outlined,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  SavedRoomUpload(:final imageUrl) =>
                    imageUrl == null
                        ? Icon(
                            Icons.broken_image_outlined,
                            color: theme.colorScheme.onSurfaceVariant,
                          )
                        : Image(
                            image: serverImageProvider(imageUrl),
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => Icon(
                              Icons.broken_image_outlined,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                },
              ),
        ),
        if (remove != null)
          Positioned(
            top: 0,
            right: 0,
            child: IconButton(
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 36, height: 36),
              style: IconButton.styleFrom(
                backgroundColor: theme.colorScheme.surface.withValues(
                  alpha: 0.92,
                ),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              tooltip: MaterialLocalizations.of(context).deleteButtonTooltip,
              iconSize: 20,
              onPressed: remove,
              icon: Icon(Icons.close, color: theme.colorScheme.onSurface),
            ),
          ),
      ],
    );
  }
}
