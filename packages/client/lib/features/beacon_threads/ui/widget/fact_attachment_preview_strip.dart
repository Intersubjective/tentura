import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/room_message_attachment.dart';
import 'package:tentura/domain/entity/room_pending_upload.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_attachment_widgets.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/pending_attachments.dart';

/// Horizontal strip of pending uploads and/or existing fact attachments
/// (create composer + edit fact). Thumbs for images; chips for files.
class FactAttachmentPreviewStrip extends StatelessWidget {
  const FactAttachmentPreviewStrip({
    required this.existing,
    required this.pending,
    required this.onRemoveExisting,
    required this.onRemovePending,
    this.enabled = true,
    super.key,
  });

  final List<RoomMessageAttachment> existing;
  final List<({Uint8List bytes, String fileName, String mimeType})> pending;
  final ValueChanged<int> onRemoveExisting;
  final ValueChanged<int> onRemovePending;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    if (existing.isEmpty && pending.isEmpty) {
      return const SizedBox.shrink();
    }
    final tt = context.tt;
    final thumb = tt.avatarSize * 2;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var i = 0; i < existing.length; i++) ...[
            if (i > 0) SizedBox(width: tt.tightGap * 2),
            _existingPreview(context, existing[i], thumb, i),
          ],
          if (existing.isNotEmpty && pending.isNotEmpty)
            SizedBox(width: tt.tightGap * 2),
          for (var i = 0; i < pending.length; i++) ...[
            if (i > 0) SizedBox(width: tt.tightGap * 2),
            _pendingPreview(context, pending[i], thumb, i),
          ],
        ],
      ),
    );
  }

  Widget _existingPreview(
    BuildContext context,
    RoomMessageAttachment attachment,
    double size,
    int index,
  ) {
    final remove = enabled ? () => onRemoveExisting(index) : null;
    if (!attachment.isImage || attachment.imageId.isEmpty) {
      return _fileChip(context, attachment.fileName, remove);
    }
    return PendingAttachmentPreview(
      upload: RoomPendingUpload.saved(
        attachmentId: attachment.id,
        fileName: attachment.fileName,
        mimeType: attachment.mime,
      ),
      onRemove: remove,
      size: size,
      image: roomAttachmentPhoto(attachment, size: size),
    );
  }

  Widget _pendingPreview(
    BuildContext context,
    ({Uint8List bytes, String fileName, String mimeType}) attachment,
    double size,
    int index,
  ) {
    final (:bytes, :fileName, :mimeType) = attachment;
    final remove = enabled ? () => onRemovePending(index) : null;
    if (!mimeType.toLowerCase().startsWith('image/')) {
      return _fileChip(context, fileName, remove);
    }
    return PendingAttachmentPreview(
      upload: RoomPendingUpload(
        bytes: bytes,
        fileName: fileName,
        mimeType: mimeType,
      ),
      onRemove: remove,
      size: size,
      image: TenturaPhoto(
        image: MemoryImage(bytes),
        radius: TenturaRadii.cardDense,
        alignment: Alignment.center,
        gaplessPlayback: true,
      ),
    );
  }

  Widget _fileChip(
    BuildContext context,
    String fileName,
    VoidCallback? remove,
  ) => InputChip(
    label: Text(
      fileName.trim().isEmpty
          ? L10n.of(context)!.beaconRoomAttachmentUntitled
          : fileName,
      style: TenturaText.bodySmall(Theme.of(context).colorScheme.onSurface),
      overflow: TextOverflow.ellipsis,
    ),
    onDeleted: remove,
    deleteIcon: Icon(Icons.close, size: context.tt.iconSize),
  );
}
