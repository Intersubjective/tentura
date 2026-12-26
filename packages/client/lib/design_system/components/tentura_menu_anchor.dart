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
    return MediaQuery(
      // The menu layout keeps clear of the view padding only.
      data: media.copyWith(
        padding:
            media.padding +
            EdgeInsets.symmetric(horizontal: context.tt.iconTextGap),
      ),
      child: MenuAnchor(
        controller: _controller,
        style: widget.style,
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
