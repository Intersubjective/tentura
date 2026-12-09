import 'package:flutter/material.dart';

import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'tentura_avatar.dart';

/// Overlapping faces in reading order, with an optional overflow tile.
class TenturaAvatarStack extends StatelessWidget {
  const TenturaAvatarStack({
    required this.profiles,
    this.sizeBucket = TenturaAvatarSize.small,
    this.size,
    this.max = 3,
    this.overlap = 6,
    this.overflowCount,
    this.selfUserId,
    this.semanticsLabel,
    this.semanticsSuffix,
    this.faceBuilder,
    this.overlayBuilder,
    super.key,
  });

  final List<Profile> profiles;
  final TenturaAvatarSize sizeBucket;
  final double? size;
  final int max;
  final double overlap;

  /// Overrides the number of hidden profiles. Zero suppresses the tile.
  final int? overflowCount;
  final String? selfUserId;
  final String? semanticsLabel;
  final String? semanticsSuffix;

  /// Supplies a face for a square slot in place of the default ringed avatar.
  final Widget Function(BuildContext, Profile)? faceBuilder;

  /// Supplies markers positioned relative to the whole pile.
  final List<Widget> Function(double avatarSize, double pileWidth)?
  overlayBuilder;

  @override
  Widget build(BuildContext context) {
    final visible = profiles.take(max).toList(growable: false);
    final overflow = overflowCount ?? profiles.length - visible.length;
    final slotCount = visible.length + (overflow > 0 ? 1 : 0);
    if (slotCount == 0) return const SizedBox.shrink();

    final avatarSize = size ?? TenturaAvatar.resolveSize(context, sizeBucket);
    final step = avatarSize - overlap;
    final width = avatarSize + (slotCount - 1) * step;
    final selfIndex = visible.indexWhere(
      (profile) => profile.id.isNotEmpty && profile.id == selfUserId,
    );
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = L10n.of(context) ?? lookupL10n(const Locale('en'));

    Widget face(int index) => PositionedDirectional(
      start: index * step,
      child: SizedBox.square(
        dimension: avatarSize,
        child:
            faceBuilder?.call(context, visible[index]) ??
            TenturaAvatarStackRing(
              child: TenturaAvatar(
                profile: visible[index],
                sizeBucket: sizeBucket,
                size: size,
                isSelf: index == selfIndex,
              ),
            ),
      ),
    );

    final label =
        semanticsLabel ??
        l10n.facepileSemantics(visible.length, overflow > 0 ? overflow : 0);
    final suffix = semanticsSuffix;

    return Semantics(
      container: true,
      label: suffix == null ? label : '$label, $suffix',
      child: ExcludeSemantics(
        child: SizedBox(
          width: width,
          height: avatarSize,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              for (var i = 0; i < visible.length; i++)
                if (i != selfIndex) face(i),
              if (selfIndex >= 0) face(selfIndex),
              if (overflow > 0)
                PositionedDirectional(
                  start: visible.length * step,
                  child: Container(
                    width: avatarSize,
                    height: avatarSize,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: scheme.surfaceContainerHigh,
                      border: Border.all(color: scheme.surfaceContainerLowest),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      '+$overflow',
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurfaceVariant,
                        height: 1,
                      ),
                    ),
                  ),
                ),
              ...?overlayBuilder?.call(avatarSize, width),
            ],
          ),
        ),
      ),
    );
  }
}
