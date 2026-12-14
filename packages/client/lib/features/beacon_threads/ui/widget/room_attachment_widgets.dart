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

/// Inline PageView height for multi-image room messages, keyed to window class.
double roomMessageInlineImageAlbumHeight(BuildContext context) =>
    switch (context.windowClass) {
      WindowClass.compact => 180,
      WindowClass.regular => 220,
      WindowClass.expanded => 280,
    };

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

/// Letterboxed thumbnail for the inline image album (BoxFit.contain, no crop).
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

/// Inline image strip (fixed height): one or more thumbnails, BoxFit.contain.
class RoomMessageInlineImageAlbum extends StatefulWidget {
  const RoomMessageInlineImageAlbum({
    required this.attachments,
    super.key,
  });

  final List<RoomMessageAttachment> attachments;

  @override
  State<RoomMessageInlineImageAlbum> createState() =>
      _RoomMessageInlineImageAlbumState();
}

class _RoomMessageInlineImageAlbumState
    extends State<RoomMessageInlineImageAlbum> {
  late final PageController _pageController;
  var _currentPage = 0;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _goTo(int index) {
    _pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeInOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final items = widget.attachments;
    final albumHeight = roomMessageInlineImageAlbumHeight(context);

    final l10n = L10n.of(context)!;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(context.tt.cardRadius),
          child: SizedBox(
            height: albumHeight,
            width: double.infinity,
            child: items.length == 1
                ? Semantics(
                    image: true,
                    label: roomAttachmentImageAlt(l10n, items.first),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => unawaited(
                        openRoomAttachmentImageAlbum(context, items, 0),
                      ),
                      child: roomAttachmentAlbumThumbnail(
                        context,
                        items.first,
                      ),
                    ),
                  )
                : Stack(
                    alignment: Alignment.center,
                    children: [
                      PageView.builder(
                        controller: _pageController,
                        itemCount: items.length,
                        onPageChanged: (i) => setState(() => _currentPage = i),
                        itemBuilder: (ctx, index) {
                          final a = items[index];
                          return Semantics(
                            image: true,
                            label: roomAttachmentImageAlt(l10n, a),
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => unawaited(
                                openRoomAttachmentImageAlbum(
                                  context,
                                  items,
                                  index,
                                ),
                              ),
                              child: roomAttachmentAlbumThumbnail(ctx, a),
                            ),
                          );
                        },
                      ),
                      Positioned(
                        left: 0,
                        top: 0,
                        bottom: 0,
                        child: _RoomInlineImageNavButton(
                          icon: Icons.chevron_left,
                          tooltip: MaterialLocalizations.of(
                            context,
                          ).previousPageTooltip,
                          enabled: _currentPage > 0,
                          onPressed: () => _goTo(_currentPage - 1),
                          scheme: scheme,
                        ),
                      ),
                      Positioned(
                        right: 0,
                        top: 0,
                        bottom: 0,
                        child: _RoomInlineImageNavButton(
                          icon: Icons.chevron_right,
                          tooltip: MaterialLocalizations.of(
                            context,
                          ).nextPageTooltip,
                          enabled: _currentPage < items.length - 1,
                          onPressed: () => _goTo(_currentPage + 1),
                          scheme: scheme,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
        if (items.length > 1)
          Padding(
            padding: const EdgeInsets.only(top: kSpacingSmall),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '${_currentPage + 1}/${items.length}',
                  style: theme.textTheme.labelSmall,
                ),
                const SizedBox(width: kSpacingSmall),
                ...List.generate(
                  items.length,
                  (index) => Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: context.tt.albumGridGap,
                      vertical: context.tt.rowGap,
                    ),
                    child: GestureDetector(
                      onTap: () => _goTo(index),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        width: _currentPage == index ? 10 : 7,
                        height: _currentPage == index ? 10 : 7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _currentPage == index
                              ? theme.colorScheme.primary
                              : theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _RoomInlineImageNavButton extends StatelessWidget {
  const _RoomInlineImageNavButton({
    required this.icon,
    required this.tooltip,
    required this.enabled,
    required this.onPressed,
    required this.scheme,
  });

  final IconData icon;
  final String tooltip;
  final bool enabled;
  final VoidCallback onPressed;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Material(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.88),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: IconButton(
          tooltip: tooltip,
          icon: Icon(icon, size: 22),
          color: scheme.onSurfaceVariant,
          disabledColor: scheme.outlineVariant,
          onPressed: enabled ? onPressed : null,
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
          padding: EdgeInsets.zero,
        ),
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
