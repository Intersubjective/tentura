import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:flutter/material.dart';

import '../tentura_tokens.dart';

/// Open menus that are not routes, so Back can close them.
abstract final class TenturaOpenMenus {
  static final _closers = <VoidCallback>[];

  static void add(VoidCallback close) => _closers.add(close);

  static void remove(VoidCallback close) => _closers.remove(close);

  /// Closes the most recently opened menu; false when none is open.
  static bool closeTopmost() {
    if (_closers.isEmpty) return false;
    _closers.removeLast()();
    return true;
  }
}

/// [MenuAnchor] whose menu closes on browser and system Back and keeps a gap
/// to the side edges of the screen. Use it instead of a bare [MenuAnchor].
class TenturaMenuAnchor extends StatefulWidget {
  const TenturaMenuAnchor({
    required this.menuChildren,
    required this.builder,
    this.onOpen,
    this.onClose,
    this.style,
    super.key,
  });

  final List<Widget> menuChildren;
  final MenuAnchorChildBuilder builder;
  final VoidCallback? onOpen;
  final VoidCallback? onClose;
  final MenuStyle? style;

  @override
  State<TenturaMenuAnchor> createState() => _TenturaMenuAnchorState();
}

class _TenturaMenuAnchorState extends State<TenturaMenuAnchor> {
  final _controller = MenuController();

  @override
  void dispose() {
    TenturaOpenMenus.remove(_controller.close);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final gap = context.tt.iconTextGap;
    final Size(:width, :height) = media.size;
    return MediaQuery(
      // The menu has no margin of its own and its overlay takes the view
      // padding from the page, but its layout does keep off display features.
      data: media.copyWith(
        displayFeatures: [
          ...media.displayFeatures,
          for (final left in [0.0, width - gap])
            DisplayFeature(
              bounds: Rect.fromLTWH(left, 0, gap, height),
              type: DisplayFeatureType.cutout,
              state: DisplayFeatureState.unknown,
            ),
        ],
      ),
      child: MenuAnchor(
        controller: _controller,
        style: widget.style,
        // Otherwise the panel ignores the style's widths.
        crossAxisUnconstrained: widget.style?.maximumSize == null,
        menuChildren: widget.menuChildren,
        builder: (context, controller, child) => MediaQuery(
          data: media,
          child: widget.builder(context, controller, child),
        ),
        onOpen: () {
          TenturaOpenMenus.add(_controller.close);
          widget.onOpen?.call();
        },
        onClose: () {
          TenturaOpenMenus.remove(_controller.close);
          widget.onClose?.call();
        },
      ),
    );
  }
}
