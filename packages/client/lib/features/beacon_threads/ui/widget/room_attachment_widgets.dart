import 'dart:async';

import 'package:blurhash_shader/blurhash_shader.dart';
import 'package:flutter/material.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/components/server_image_provider.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/room_message_attachment.dart';

import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/beacon_image.dart';
import 'package:tentura/ui/widget/tentura_fullscreen_image_viewer.dart';

String roomAttachmentImageUrl(RoomMessageAttachment a) =>
    serverImageUrl(authorId: a.imageAuthorId, imageId: a.imageId);

/// A square fact thumbnail. Callers pass an image attachment with an image ID.
Widget roomAttachmentPhoto(
  RoomMessageAttachment attachment, {
  required double size,
}) => SizedBox.square(
  dimension: size,
  child: TenturaPhoto.network(
    url: roomAttachmentImageUrl(attachment),
    radius: TenturaRadii.cardDense,
    fit: BoxFit.contain,
    alignment: Alignment.center,
    background: attachment.blurHash.isEmpty
        ? null
        : BlurHash(attachment.blurHash),
    frameBuilder: beaconImageFadeInFrame,
  ),
);

/// Letterboxed thumbnail for the composer’s quoted fact.
Widget roomAttachmentAlbumThumbnail(
  BuildContext context,
  RoomMessageAttachment a,
) {
  if (a.imageId.isEmpty) {
    return const Center(child: Icon(Icons.broken_image_outlined));
  }
  final url = roomAttachmentImageUrl(a);
  final bg = Theme.of(context).colorScheme.surfaceContainerHighest;
  final img = Image(
    image: serverImageProvider(url),
    fit: BoxFit.contain,
    errorBuilder: (_, _, _) => const Center(
      child: Icon(Icons.broken_image_outlined),
    ),
  );
  return ColoredBox(
    color: bg,
    child: Center(
      child: a.blurHash.isEmpty ? img : BlurHash(a.blurHash, child: img),
    ),
  );
}

/// Human-readable attachment size label (KB / MB).
String formatRoomAttachmentSize(int bytes) {
  if (bytes <= 0) {
    return '';
  }
  if (bytes < 1024) {
    return '$bytes B';
  }
  final kb = bytes / 1024;
  if (kb < 1024) {
    return '${kb.toStringAsFixed(kb >= 10 ? 0 : 1)} KB';
  }
  final mb = kb / 1024;
  return '${mb.toStringAsFixed(mb >= 10 ? 0 : 1)} MB';
}

/// Camera / picker file names ("IMG_1234.jpg", "image_picker_UUID.jpg",
/// "PXL_20261009_…") say nothing to a listener.
final _kMachineImageName = RegExp(
  '^(?:img|image|dsc|dscn|dcim|pxl|mvimg|photo|scaled|image_picker|'
  r'screenshot)?[\s_\-.]*[0-9a-f\s_\-.]*$',
  caseSensitive: false,
);
final _kDigit = RegExp(r'\d');

/// Screen-reader alt text for an image attachment (#416): "Photo: couch" for
/// a readable file name, plain "Photo" when there is none or it is a camera
/// or picker name.
String roomAttachmentImageAlt(L10n l10n, RoomMessageAttachment attachment) {
  var name = attachment.fileName.trim();
  final dot = name.lastIndexOf('.');
  if (dot > 0) name = name.substring(0, dot).trim();
  if (name.isEmpty ||
      (_kMachineImageName.hasMatch(name) && name.contains(_kDigit))) {
    return l10n.beaconRoomPhotoAlt;
  }
  return l10n.beaconRoomPhotoAltNamed(name);
}

/// Shared preview and fullscreen entry point for room attachments.
class RoomMessageInlineImageAlbum extends StatelessWidget {
  const RoomMessageInlineImageAlbum({
    required this.attachments,
    super.key,
  });

  final List<RoomMessageAttachment> attachments;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    return TenturaPhotoCollage.attachments(
      images: [
        for (final attachment in attachments)
          serverImageProvider(roomAttachmentImageUrl(attachment)),
      ],
      backgroundFor: (index) {
        final hash = attachments[index].blurHash;
        return hash.isEmpty ? null : BlurHash(hash);
      },
      labelFor: (index) => roomAttachmentImageAlt(l10n, attachments[index]),
      onOpenGallery: (index) => unawaited(
        openRoomAttachmentImageAlbum(context, attachments, index),
      ),
    );
  }
}

Future<void> openRoomAttachmentImageAlbum(
  BuildContext context,
  List<RoomMessageAttachment> items,
  int initialIndex,
) {
  final l10n = L10n.of(context);
  return TenturaFullscreenImageViewer.show(
    context,
    images: [
      for (final item in items)
        TenturaGalleryImage(
          url: roomAttachmentImageUrl(item),
          blurHash: item.blurHash,
          alt: l10n == null ? null : roomAttachmentImageAlt(l10n, item),
        ),
    ],
    initialIndex: initialIndex,
  );
}

/// Download chips for room files, with a filename that yields to the size.
///
/// Unlike the read-only [TenturaToneChip], these themed [ActionChip]s can
/// open a file and need a trailing label that stays visible.
class RoomFileAttachmentChips extends StatelessWidget {
  const RoomFileAttachmentChips({
    required this.files,
    required this.l10n,
    this.onOpenFileAttachment,
    super.key,
  });

  final List<RoomMessageAttachment> files;
  final L10n l10n;
  final Future<void> Function(RoomMessageAttachment attachment)?
  onOpenFileAttachment;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: TenturaSpacing.iconTextGap,
    runSpacing: TenturaSpacing.iconTextGap,
    children: [for (final file in files) _buildChip(context, file)],
  );

  Widget _buildChip(BuildContext context, RoomMessageAttachment file) {
    final size = formatRoomAttachmentSize(file.sizeBytes);
    final onOpen = onOpenFileAttachment;
    return ActionChip(
      avatar: const Icon(Icons.insert_drive_file_outlined, size: 22),
      label: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: context.tt.iconTextGap,
        children: [
          Flexible(
            child: Text(
              file.fileName.trim().isNotEmpty
                  ? file.fileName
                  : l10n.beaconRoomAttachmentUntitled,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (size.isNotEmpty) Text(size, maxLines: 1),
        ],
      ),
      onPressed: onOpen == null ? null : () => unawaited(onOpen(file)),
    );
  }
}

/// Images + files (fixed-height image album thumbnails + file chips).
class RoomPinnedStyleAttachments extends StatelessWidget {
  const RoomPinnedStyleAttachments({
    required this.attachments,
    required this.l10n,
    this.onOpenFileAttachment,
    super.key,
  });

  final List<RoomMessageAttachment> attachments;
  final L10n l10n;
  final Future<void> Function(RoomMessageAttachment attachment)?
  onOpenFileAttachment;

  @override
  Widget build(BuildContext context) {
    final imageAttachments = attachments
        .where((a) => a.isImage && a.imageId.isNotEmpty)
        .toList();
    final fileAttachments = attachments.where((a) => a.isFile).toList();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (imageAttachments.isNotEmpty)
          RoomMessageInlineImageAlbum(
            attachments: imageAttachments,
          ),
        if (fileAttachments.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(
              top: imageAttachments.isNotEmpty ? kSpacingSmall : 0,
            ),
            child: RoomFileAttachmentChips(
              files: fileAttachments,
              l10n: l10n,
              onOpenFileAttachment: onOpenFileAttachment,
            ),
          ),
      ],
    );
  }
}
