import 'package:flutter/material.dart';

import '../tentura_tokens.dart';

/// An avatar with an icon disc in its bottom-end slot. `TenturaPresenceDot`
/// sits in the same slot but has no icon and always means "online".
///
/// The disc is decorative: say what it means in text next to the avatar.
class TenturaAvatarBadge extends StatelessWidget {
  const TenturaAvatarBadge({
    required this.icon,
    required this.color,
    required this.child,
    super.key,
  }) : _compact = false;

  const TenturaAvatarBadge.compact({
    required this.icon,
    required this.color,
    required this.child,
    super.key,
  }) : _compact = true;

  static const double size = 18;
  static const double compactSize = 16;
  final bool _compact;

  final IconData icon;
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    children: [
      child,
      PositionedDirectional(
        end: -4,
        bottom: -4,
        child: TenturaBadgeDisc(
          icon: icon,
          color: color,
          size: _compact ? compactSize : size,
        ),
      ),
    ],
  );
}

/// The disc of [TenturaAvatarBadge] on its own, as the key to what it means.
class TenturaBadgeDisc extends StatelessWidget {
  const TenturaBadgeDisc({
    required this.icon,
    required this.color,
    this.size = TenturaAvatarBadge.size,
    super.key,
  });

  final IconData icon;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final surface = context.tt.surface;
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: surface, width: 2),
        ),
        child: Icon(icon, size: size - 7, color: surface),
      ),
    );
  }
}
