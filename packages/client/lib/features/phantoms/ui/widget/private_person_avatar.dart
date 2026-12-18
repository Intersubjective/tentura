import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:tentura/app/di/phantom_actions.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';

/// An owner's Field photo, with the surface's usual avatar as its fallback.
class PrivatePersonAvatar extends StatelessWidget {
  const PrivatePersonAvatar({
    required this.objectKey,
    required this.size,
    required this.fallback,
    super.key,
  });

  /// Keep the private photo first, then show the emoji or the person's initials.
  factory PrivatePersonAvatar.phantom({
    required double size,
    required String displayName,
    String? objectKey,
    String? emoji,
    Color? backgroundColor,
    TenturaSwatch? initialsSwatch,
  }) {
    final glyph = emoji ?? '';
    return PrivatePersonAvatar(
      objectKey: objectKey,
      size: size,
      fallback: glyph.isEmpty && displayName.trim().isNotEmpty
          ? TenturaAvatar(
              profile: Profile(displayName: displayName),
              size: size,
              initialsSwatch: initialsSwatch,
            )
          : CircleAvatar(
              radius: size / 2,
              backgroundColor: backgroundColor,
              child: glyph.isEmpty
                  ? const Icon(Icons.person_outline)
                  : Text(glyph),
            ),
    );
  }

  final String? objectKey;
  final double size;
  final Widget fallback;

  @override
  Widget build(BuildContext context) {
    final key = objectKey;
    if (key == null) return fallback;
    return _PrivatePhoto(
      key: ValueKey(key),
      objectKey: key,
      size: size,
      fallback: fallback,
    );
  }
}

class _PrivatePhoto extends StatefulWidget {
  const _PrivatePhoto({
    required this.objectKey,
    required this.size,
    required this.fallback,
    super.key,
  });

  final String objectKey;
  final double size;
  final Widget fallback;

  @override
  State<_PrivatePhoto> createState() => _PrivatePhotoState();
}

class _PrivatePhotoState extends State<_PrivatePhoto> {
  late final _bytes = readPrivatePersonAvatar(widget.objectKey);

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: _bytes,
    builder: (context, snapshot) {
      final bytes = snapshot.data;
      if (bytes == null) return widget.fallback;
      return ClipOval(
        child: Image.memory(
          bytes,
          width: widget.size,
          height: widget.size,
          fit: BoxFit.cover,
          cacheWidth: (widget.size * MediaQuery.devicePixelRatioOf(context))
              .ceil(),
          errorBuilder: (_, _, _) => widget.fallback,
        ),
      );
    },
  );
}
