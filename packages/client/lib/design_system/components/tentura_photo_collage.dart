import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../tentura_colors.dart';
import '../tentura_radii.dart';
import '../tentura_spacing.dart';
import '../tentura_text.dart';
import 'tentura_photo.dart';

/// A list preview built from [TenturaPhoto]. Unlike the swipeable
/// `BeaconImageGallery`, this lays out several photos at once and leaves
/// gallery navigation to its caller.
class TenturaPhotoCollage extends StatelessWidget {
  const TenturaPhotoCollage({
    required this.images,
    required this.onOpenGallery,
    this.maxTiles = 3,
    this.totalCount,
    super.key,
  }) : assert(maxTiles > 0, 'A collage must allow at least one preview'),
       _attachmentLayout = false,
       backgroundFor = null,
       labelFor = null;

  /// Full-width media in posts and rooms: square pairs and a stacked third.
  /// The last visible photo doubles as the overflow control.
  const TenturaPhotoCollage.attachments({
    required this.images,
    required this.onOpenGallery,
    this.backgroundFor,
    this.labelFor,
    super.key,
  }) : maxTiles = 3,
       totalCount = null,
       _attachmentLayout = true;

  final bool _attachmentLayout;
  final Widget? Function(int index)? backgroundFor;
  final String Function(int index)? labelFor;

  final List<ImageProvider> images;
  final ValueChanged<int> onOpenGallery;
  final int maxTiles;

  /// Full photo count when [images] contains only a preview.
  final int? totalCount;

  static const _gap = TenturaSpacing.photoGap;
  static const _tileCorners = BorderRadius.all(
    Radius.circular(TenturaRadii.photoInner),
  );

  @override
  Widget build(BuildContext context) {
    if (images.isEmpty) return const SizedBox.shrink();
    final visible = math.min(images.length, maxTiles);
    final extra = (totalCount ?? images.length) - visible;
    final overflowIndex = extra <= 0
        ? null
        : _attachmentLayout
        ? visible - 1
        : visible;
    final tiles = visible + (!_attachmentLayout && extra > 0 ? 1 : 0);
    Widget tile(int index) =>
        _tile(context, index, visible, overflowIndex, extra);
    final Widget layout;
    if (_attachmentLayout && visible == 2) {
      layout = Row(
        children: [
          for (var index = 0; index < visible; index++) ...[
            if (index > 0) const SizedBox(width: _gap),
            Expanded(child: AspectRatio(aspectRatio: 1, child: tile(index))),
          ],
        ],
      );
    } else {
      layout = AspectRatio(
        aspectRatio: 16 / 9,
        child: _attachmentLayout && visible == 3
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(flex: 2, child: tile(0)),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsetsDirectional.only(start: _gap),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: tile(1)),
                          const SizedBox(height: _gap),
                          Expanded(child: tile(2)),
                        ],
                      ),
                    ),
                  ),
                ],
              )
            : _grid(tiles, tile),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(TenturaRadii.thumbnail),
      child: layout,
    );
  }

  Widget _grid(int tiles, Widget Function(int index) tile) => Column(
    children: [
      for (var start = 0; start < tiles; start += 2) ...[
        if (start > 0) const SizedBox(height: _gap),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: tile(start)),
              if (start + 1 < tiles) ...[
                const SizedBox(width: _gap),
                Expanded(child: tile(start + 1)),
              ],
            ],
          ),
        ),
      ],
    ],
  );

  Widget _tile(
    BuildContext context,
    int index,
    int visible,
    int? overflowIndex,
    int extra,
  ) {
    final overflow = index == overflowIndex;
    void open() => onOpenGallery(overflow ? visible : index);
    final tile = Stack(
      fit: StackFit.expand,
      children: [
        if (index < images.length)
          TenturaPhoto(
            image: images[index],
            radius: TenturaRadii.photoInner,
            background: backgroundFor?.call(index),
          ),
        if (overflow)
          ColoredBox(
            color: Theme.of(context).colorScheme.scrim.withValues(alpha: 0.65),
            child: Center(
              child: Text(
                '+$extra',
                style: TenturaText.sectionTitle(TenturaColorPalette.dark.text),
              ),
            ),
          ),
        Material(
          type: MaterialType.transparency,
          child: InkWell(onTap: open, borderRadius: _tileCorners),
        ),
      ],
    );
    if (!overflow) {
      final label = labelFor?.call(index);
      return label == null
          ? tile
          : Semantics(image: true, label: label, child: tile);
    }
    final l10n = L10n.of(context) ?? lookupL10n(const Locale('en'));
    return Semantics(
      button: true,
      label: l10n.photoCollageMore(extra),
      excludeSemantics: true,
      onTap: open,
      child: ClipRRect(borderRadius: _tileCorners, child: tile),
    );
  }
}
