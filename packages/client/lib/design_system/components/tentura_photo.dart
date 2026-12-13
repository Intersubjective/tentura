import 'package:flutter/material.dart';

import '../tentura_tokens.dart';
import 'server_image_provider.dart';

/// Clips and frames a photo. `BeaconImage` supplies its own loading artwork
/// and sizing, which are media-adapter responsibilities.
class TenturaPhoto extends StatelessWidget {
  const TenturaPhoto({
    required this.image,
    required this.radius,
    super.key,
    this.fit = BoxFit.cover,
    this.alignment = defaultAlignment,
    this.background,
    this.frameBuilder,
    this.errorBuilder,
    this.gaplessPlayback = false,
  });

  TenturaPhoto.network({
    required String url,
    required double radius,
    Key? key,
    BoxFit fit = BoxFit.cover,
    AlignmentGeometry alignment = defaultAlignment,
    Widget? background,
    ImageFrameBuilder? frameBuilder,
    ImageErrorWidgetBuilder? errorBuilder,
    int? cacheExtent,
  }) : this(
         image: ResizeImage.resizeIfNeeded(
           cacheExtent,
           cacheExtent,
           serverImageProvider(url),
         ),
         radius: radius,
         key: key,
         fit: fit,
         alignment: alignment,
         background: background,
         frameBuilder: frameBuilder,
         errorBuilder: errorBuilder,
       );

  static const defaultAlignment = Alignment(0, -0.4);

  final ImageProvider image;
  final double radius;
  final BoxFit fit;
  final AlignmentGeometry alignment;
  final Widget? background;
  final ImageFrameBuilder? frameBuilder;
  final ImageErrorWidgetBuilder? errorBuilder;
  final bool gaplessPlayback;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final corners = BorderRadius.circular(radius);
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: corners,
        border: Border.all(color: tt.photoHairline),
      ),
      child: ClipRRect(
        borderRadius: corners,
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            Positioned.fill(child: background ?? ColoredBox(color: tt.inset)),
            Image(
              image: image,
              fit: fit,
              alignment: alignment,
              frameBuilder: frameBuilder,
              gaplessPlayback: gaplessPlayback,
              errorBuilder:
                  errorBuilder ??
                  (_, _, _) => Center(
                    child: Icon(
                      Icons.broken_image_outlined,
                      color: tt.icon,
                      size: 20,
                    ),
                  ),
            ),
          ],
        ),
      ),
    );
  }
}
