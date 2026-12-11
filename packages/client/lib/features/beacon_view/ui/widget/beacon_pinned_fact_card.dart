import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_fact_card.dart';
import 'package:tentura/domain/entity/room_message_attachment.dart';
import 'package:tentura/features/beacon_threads/ui/widget/fact_origin_line.dart';
import 'package:tentura/features/beacon_threads/ui/widget/fact_provenance_line.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_attachment_widgets.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_file_attachment_open.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_pinned_fact_visibility_mark.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/tentura_selection_area.dart';
import 'package:tentura/ui/widget/url_link_annotations.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_trailing_meta_layout.dart';

/// Full-width pinned-fact card for the facts sheet (intrinsic height).
class BeaconPinnedFactCard extends StatefulWidget {
  const BeaconPinnedFactCard({
    required this.fact,
    required this.l10n,
    this.isNew = false,
    this.onManage,
    this.showPointerManage = false,
    super.key,
  });

  final BeaconFactCard fact;
  final L10n l10n;
  final bool isNew;
  final VoidCallback? onManage;

  /// Show ⋮ on hover or keyboard focus for coordinators. Long-press still uses
  /// [onManage] for every viewer.
  final bool showPointerManage;

  @override
  State<BeaconPinnedFactCard> createState() => _BeaconPinnedFactCardState();
}

class _BeaconPinnedFactCardState extends State<BeaconPinnedFactCard> {
  var _hovering = false;

  @override
  Widget build(BuildContext context) {
    final fact = widget.fact;
    final l10n = widget.l10n;
    final onManage = widget.onManage;
    final scheme = Theme.of(context).colorScheme;
    final tt = context.tt;
    final images = _imageAttachments(fact);
    final files = _fileAttachments(fact);
    final hasText = fact.factText.trim().isNotEmpty;
    final desktopSelection = tenturaDesktopSelectionEnabledFor(
      Theme.of(context),
    );

    // Desktop: secondary tap or ⋮ opens manage so text stays selectable.
    // Touch: whole card (incl. attachment-only) opens manage; nested image
    // GestureDetectors still open the album.
    final touchTapEnabled = onManage != null && !desktopSelection;
    final showManageControl =
        widget.showPointerManage && (desktopSelection || _hovering);

    return Material(
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.4),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(TenturaRadii.cardDense),
        side: BorderSide(color: tt.outlineVariant),
      ),
      clipBehavior: Clip.hardEdge,
      child: MouseRegion(
        onEnter: (_) {
          if (!_hovering) setState(() => _hovering = true);
        },
        onExit: (_) {
          if (_hovering) setState(() => _hovering = false);
        },
        child: Stack(
          children: [
            InkWell(
              onLongPress: onManage,
              onTap: touchTapEnabled ? onManage : null,
              onSecondaryTap: desktopSelection ? onManage : null,
              child: Padding(
                padding: tt.cardPadding,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: RoomPinnedFactVisibilityMark(
                            visibility: fact.visibility,
                            compact: true,
                          ),
                        ),
                        if (widget.isNew)
                          TenturaStatusText(
                            l10n.beaconPinnedFactNewBadge,
                            tone: TenturaTone.info,
                          ),
                      ],
                    ),
                    SizedBox(height: tt.rowGap / 2),
                    if (images.isNotEmpty) _FactCardImageZone(images: images),
                    if (images.isNotEmpty) SizedBox(height: tt.rowGap),
                    if (hasText)
                      TenturaSelectionArea(
                        child: Text.rich(
                          buildRoomMessageAnnotatedBodySpan(
                            data: fact.factText,
                            textStyle: TenturaText.bodyMedium(scheme.onSurface),
                            annotations: buildUrlAnnotations(
                              linkColor: tt.info,
                            ),
                          ),
                          maxLines: 6,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    if (hasText) SizedBox(height: tt.rowGap),
                    for (var i = 0; i < files.length; i++) ...[
                      if (i > 0) SizedBox(height: tt.rowGap / 2),
                      _FactCardFileRow(attachment: files[i], l10n: l10n),
                    ],
                    if (files.isNotEmpty) SizedBox(height: tt.rowGap),
                    FactProvenanceLine(fact: fact),
                    FactOriginLine(fact: fact),
                  ],
                ),
              ),
            ),
            if (showManageControl && onManage != null)
              Positioned(
                top: 0,
                right: 0,
                child: _FactManageButton(
                  tooltip: l10n.beaconRoomFactManageSheetTitle,
                  onPressed: onManage,
                  hovering: _hovering,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

List<RoomMessageAttachment> _imageAttachments(BeaconFactCard fact) =>
    fact.attachments.where((a) => a.isImage && a.imageId.isNotEmpty).toList();

List<RoomMessageAttachment> _fileAttachments(BeaconFactCard fact) =>
    fact.attachments.where((a) => a.isFile).toList();

class _FactManageButton extends StatefulWidget {
  const _FactManageButton({
    required this.tooltip,
    required this.onPressed,
    required this.hovering,
  });

  final String tooltip;
  final VoidCallback onPressed;
  final bool hovering;

  @override
  State<_FactManageButton> createState() => _FactManageButtonState();
}

class _FactManageButtonState extends State<_FactManageButton> {
  var _focused = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final visible = widget.hovering || _focused;
    return Focus(
      canRequestFocus: false,
      onFocusChange: (focused) => setState(() => _focused = focused),
      // Keep the button in Tab order while the card handles pointer input
      // through the area where the button will appear.
      child: IgnorePointer(
        ignoring: !visible,
        child: Opacity(
          opacity: visible ? 1 : 0,
          child: Material(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.88),
            shape: const StadiumBorder(),
            clipBehavior: Clip.antiAlias,
            child: IconButton(
              visualDensity: VisualDensity.compact,
              iconSize: context.tt.iconSize,
              tooltip: widget.tooltip,
              icon: const Icon(Icons.more_horiz),
              onPressed: widget.onPressed,
            ),
          ),
        ),
      ),
    );
  }
}

class _FactCardImageZone extends StatefulWidget {
  const _FactCardImageZone({required this.images});

  final List<RoomMessageAttachment> images;

  @override
  State<_FactCardImageZone> createState() => _FactCardImageZoneState();
}

class _FactCardImageZoneState extends State<_FactCardImageZone> {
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
    final tt = context.tt;
    final items = widget.images;
    final imageH = roomMessageInlineImageAlbumHeight(context);
    final materialL10n = MaterialLocalizations.of(context);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(TenturaRadii.cardDense),
          child: SizedBox(
            height: imageH,
            child: items.length == 1
                ? GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => unawaited(
                      openRoomAttachmentImageAlbum(context, items, 0),
                    ),
                    child: roomAttachmentAlbumThumbnail(context, items.first),
                  )
                : Stack(
                    alignment: Alignment.center,
                    children: [
                      PageView.builder(
                        controller: _pageController,
                        itemCount: items.length,
                        onPageChanged: (i) => setState(() => _currentPage = i),
                        itemBuilder: (ctx, index) {
                          return GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => unawaited(
                              openRoomAttachmentImageAlbum(
                                context,
                                items,
                                index,
                              ),
                            ),
                            child: roomAttachmentAlbumThumbnail(
                              ctx,
                              items[index],
                            ),
                          );
                        },
                      ),
                      Positioned(
                        left: 0,
                        top: 0,
                        bottom: 0,
                        child: _FactCardImageNavButton(
                          icon: Icons.chevron_left,
                          tooltip: materialL10n.previousPageTooltip,
                          enabled: _currentPage > 0,
                          onPressed: () => _goTo(_currentPage - 1),
                          scheme: scheme,
                          tt: tt,
                        ),
                      ),
                      Positioned(
                        right: 0,
                        top: 0,
                        bottom: 0,
                        child: _FactCardImageNavButton(
                          icon: Icons.chevron_right,
                          tooltip: materialL10n.nextPageTooltip,
                          enabled: _currentPage < items.length - 1,
                          onPressed: () => _goTo(_currentPage + 1),
                          scheme: scheme,
                          tt: tt,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
        if (items.length > 1) ...[
          SizedBox(height: tt.rowGap / 2),
          Text(
            '${_currentPage + 1}/${items.length}',
            style: theme.textTheme.labelSmall,
          ),
        ],
      ],
    );
  }
}

class _FactCardImageNavButton extends StatelessWidget {
  const _FactCardImageNavButton({
    required this.icon,
    required this.tooltip,
    required this.enabled,
    required this.onPressed,
    required this.scheme,
    required this.tt,
  });

  final IconData icon;
  final String tooltip;
  final bool enabled;
  final VoidCallback onPressed;
  final ColorScheme scheme;
  final TenturaTokens tt;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Material(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.88),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: IconButton(
          tooltip: tooltip,
          icon: Icon(icon, size: tt.iconSize),
          color: scheme.onSurfaceVariant,
          disabledColor: scheme.outlineVariant,
          onPressed: enabled ? onPressed : null,
          visualDensity: VisualDensity.compact,
          constraints: BoxConstraints(
            minWidth: tt.buttonHeight,
            minHeight: tt.buttonHeight,
          ),
        ),
      ),
    );
  }
}

class _FactCardFileRow extends StatelessWidget {
  const _FactCardFileRow({
    required this.attachment,
    required this.l10n,
  });

  final RoomMessageAttachment attachment;
  final L10n l10n;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final name = attachment.fileName.trim().isNotEmpty
        ? attachment.fileName
        : l10n.beaconRoomAttachmentUntitled;
    final size = formatRoomAttachmentSize(attachment.sizeBytes);
    final label = size.isEmpty ? name : '$name · $size';

    return InkWell(
      onTap: () => unawaited(openRoomFileAttachment(context, l10n, attachment)),
      child: Row(
        children: [
          Icon(
            Icons.insert_drive_file_outlined,
            color: scheme.onSurfaceVariant,
            size: context.tt.iconSize,
          ),
          SizedBox(width: context.tt.rowGap),
          Expanded(
            child: Text(
              label,
              style: TenturaText.bodyMedium(scheme.onSurfaceVariant),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}
