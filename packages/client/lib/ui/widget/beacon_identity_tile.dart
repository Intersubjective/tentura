import 'package:flutter/material.dart';

import 'package:tentura/design_system/components/server_image_provider.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_identity.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/ui/widget/beacon_image.dart';

extension CoverIconGlyph on CoverIcon {
  IconData get glyph => switch (this) {
    CoverIcon.gear => Icons.settings,
    CoverIcon.sparkle => Icons.auto_awesome,
    CoverIcon.sun => Icons.wb_sunny,
    CoverIcon.heart => Icons.favorite,
    CoverIcon.music => Icons.music_note,
  };
}

extension CoverColorSwatch on CoverColor {
  TenturaTagSwatch swatch(BuildContext context) =>
      context.tagColors.swatchFor(switch (this) {
        CoverColor.blue => 5,
        CoverColor.green => 3,
        CoverColor.orange => 1,
        CoverColor.purple => 6,
        CoverColor.yellow => 2,
      });
}

/// Resolved request identity: cover photo, or the neutral tile with the
/// author's chosen icon and color.
class BeaconIdentityTile extends StatelessWidget {
  const BeaconIdentityTile({
    required this.beacon,
    this.size,
    this.semanticsIncludeTitle = true,
    this.attachment,
    super.key,
  });

  final Beacon beacon;

  /// Composer preview: a Post photo and the fallback behind any photo.
  final ImageProvider<Object>? attachment;

  /// Sizing override for callers that place the tile in a fixed-size slot.
  final double? size;

  /// False where the title is printed beside the tile (card header rows):
  /// the tile then has no label, so the title is said once (#416).
  final bool semanticsIncludeTitle;

  @override
  Widget build(BuildContext context) {
    final identity = beacon.resolveIdentity(allowPhoto: true);
    final tileSize = size ?? 48;
    return TenturaIdentityTileFrame(
      size: tileSize,
      semanticsLabel: semanticsIncludeTitle ? beacon.title : null,
      child: switch (attachment) {
        final photo? when beacon.canReadContent => Image(
          image: photo,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _content(context, identity, tileSize),
        ),
        _ => _content(context, identity, tileSize),
      },
    );
  }

  Widget _content(BuildContext context, BeaconIdentity identity, double size) =>
      switch (identity) {
        BeaconIdentityPhoto(:final image) => _photo(context, image, size),
        BeaconIdentityNeutral(:final icon, :final color) =>
          BeaconIdentityNeutralGlyph(
            size: size,
            icon: icon,
            color: color,
            finished: beacon.isFinished,
          ),
      };

  /// Photo failure: thumb → full cover → neutral.
  Widget _photo(BuildContext context, ImageEntity image, double size) {
    final cacheExtent = (size * MediaQuery.devicePixelRatioOf(context)).round();
    final bytes = image.imageBytes;
    if (bytes != null) {
      return Image.memory(
        bytes,
        fit: BoxFit.cover,
        width: size,
        height: size,
        cacheWidth: cacheExtent,
        cacheHeight: cacheExtent,
        errorBuilder: (_, _, _) => _photoErrorFallback(context, image, size),
      );
    }
    return Image(
      image: ResizeImage.resizeIfNeeded(
        cacheExtent,
        cacheExtent,
        serverImageProvider(beacon.urlForImage(image)),
      ),
      fit: BoxFit.cover,
      width: size,
      height: size,
      // #816: a token-coloured tile until the photo decodes.
      frameBuilder: beaconImageFadeInOverPlaceholder,
      errorBuilder: (_, _, _) => _photoErrorFallback(context, image, size),
    );
  }

  Widget _photoErrorFallback(
    BuildContext context,
    ImageEntity failed,
    double size,
  ) {
    final thumb = beacon.coverThumb;
    final cover = beacon.coverImage;
    if (thumb != null &&
        failed.key == thumb.key &&
        cover != null &&
        cover.key != thumb.key) {
      return _photo(context, cover, size);
    }
    return _content(context, beacon.resolveIdentity(allowPhoto: false), size);
  }
}

/// The neutral beacon identity: the chosen icon on the chosen color, by
/// default a campaign icon on a neutral tile.
class BeaconIdentityNeutralGlyph extends StatelessWidget {
  const BeaconIdentityNeutralGlyph({
    required this.size,
    this.icon,
    this.color,
    this.finished = false,
    super.key,
  });

  final double size;
  final CoverIcon? icon;
  final CoverColor? color;
  final bool finished;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tt = context.tt;
    final swatch = color?.swatch(context);
    return ColoredBox(
      color: finished
          ? tt.finishedTile
          : swatch?.container ?? scheme.surfaceContainerHighest,
      child: Center(
        child: Icon(
          icon?.glyph ?? Icons.campaign_outlined,
          size: size * 0.52,
          color: finished
              ? tt.onFinishedTile
              : swatch?.onContainer ?? scheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
