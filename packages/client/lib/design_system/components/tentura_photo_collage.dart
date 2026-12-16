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
  }) : assert(maxTiles > 0, 'A collage must allow at least one preview');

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
    final tiles = visible + (extra > 0 ? 1 : 0);

    return AspectRatio(
      aspectRatio: 16 / 9,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(TenturaRadii.thumbnail),
        child: Column(
          children: [
            for (var start = 0; start < tiles; start += 2) ...[
              if (start > 0) const SizedBox(height: _gap),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: _tile(context, start, visible, extra)),
                    if (start + 1 < tiles) ...[
                      const SizedBox(width: _gap),
                      Expanded(
                        child: _tile(context, start + 1, visible, extra),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _tile(BuildContext context, int index, int visible, int extra) {
    final overflow = index == visible;
    void open() => onOpenGallery(index);
    final tile = Stack(
      fit: StackFit.expand,
      children: [
        if (index < images.length)
          TenturaPhoto(image: images[index], radius: TenturaRadii.photoInner),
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
    if (!overflow) return tile;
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
