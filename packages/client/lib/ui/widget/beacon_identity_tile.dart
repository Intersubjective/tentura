import 'package:flutter/material.dart';

import 'package:tentura/design_system/components/server_image_provider.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_identity.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/ui/util/capability_tag_presenter.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_image.dart';

/// Resolved request identity: cover photo, capability symbol, or neutral glyph.
class BeaconIdentityTile extends StatelessWidget {
  const BeaconIdentityTile({
    required this.beacon,
    this.size,
    this.semanticsIncludeTitle = true,
    this.placeholder,
    this.attachment,
    super.key,
  });

  final Beacon beacon;

  /// Composer preview: a Post photo and the fallback behind any photo.
  final ImageProvider<Object>? attachment;
  final Widget? placeholder;

  /// Sizing override for callers that place the tile in a fixed-size slot.
  final double? size;

  /// False where the title is printed beside the tile (card header rows):
  /// the tile then names only its capability, so the title is said once
  /// (#416).
  final bool semanticsIncludeTitle;

  @override
  Widget build(BuildContext context) {
    final identity = beacon.resolveIdentity(allowPhoto: true);
    final isCategory = identity is BeaconIdentitySymbol;
    final tileSize = size ?? (isCategory ? context.tt.categoryTileSize : 48);
    return TenturaIdentityTileFrame(
      size: tileSize,
      semanticsLabel: _semanticsLabel(context, identity),
      showFrame: !isCategory,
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

  String? _semanticsLabel(BuildContext context, BeaconIdentity identity) {
    final title = semanticsIncludeTitle ? beacon.title : null;
    if (identity is! BeaconIdentitySymbol) return title;
    final l10n = L10n.of(context);
    if (l10n == null) return title;
    final tag = identity.tag.labelOf(l10n);
    return title == null ? tag : '$title, $tag';
  }

  Widget _content(BuildContext context, BeaconIdentity identity, double size) =>
      switch (identity) {
        BeaconIdentityPhoto(:final image) => _photo(context, image, size),
        BeaconIdentitySymbol(:final tag) => TenturaCapabilityGlyph.category(
          tag: tag,
          size: size,
          finished: beacon.isFinished,
        ),
        BeaconIdentityNeutral() =>
          placeholder ?? BeaconIdentityNeutralGlyph(size: size),
      };

  /// Photo failure: thumb → full cover → symbol/neutral.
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

/// The neutral beacon identity: a campaign icon on a neutral tile.
class BeaconIdentityNeutralGlyph extends StatelessWidget {
  const BeaconIdentityNeutralGlyph({
    required this.size,
    this.finished = false,
    super.key,
  });

  final double size;
  final bool finished;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tt = context.tt;
    return ColoredBox(
      color: finished ? tt.finishedTile : scheme.surfaceContainerHighest,
      child: Center(
        child: Icon(
          Icons.campaign_outlined,
          size: size * 0.52,
          color: finished ? tt.onFinishedTile : scheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
