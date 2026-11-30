import 'dart:math';
import 'dart:ui' as ui;

import 'package:blurhash_shader/blurhash_shader.dart';
import 'package:flutter/material.dart';

import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/tentura_focus_semantics.dart';

import '../tentura_colors.dart';
import '../tentura_icons.dart';
import '../tentura_text.dart';
import '../tentura_tokens.dart';
import 'tentura_presence_dot.dart';

/// Canonical avatar size buckets (responsive via [TenturaTokens] except [big]).
enum TenturaAvatarSize {
  big,
  medium,
  small,
  tiny,
}

/// MeritRank sector threshold for rating arcs (matches root `kRatingSector`).
const int kAvatarRatingSector = 100 ~/ 4;

/// Fixed diameter for [TenturaAvatarSize.big] (profile hero).
///
/// 120 rather than 160: with initials (most people have no photo) a 160 disc
/// dominated the profile and pushed the actions below the fold (#210).
const double kTenturaAvatarBigSize = 120;

/// Largest avatar that still carries the MeritRank eye / mutual badge.
const double kTenturaAvatarBadgeMaxSize = 64;

/// Surface-coloured ring separating overlapped faces in a facepile.
const double kTenturaAvatarStackRing = 1.5;

/// Default list-row avatar diameter ([TenturaAvatarSize.medium] on compact).
const double kTenturaAvatarDefaultMedium = 40;

/// Unified circular profile avatar: identifier, optional MeritRank chrome,
/// self halo, author star, and capability overlay badge.
class TenturaAvatar extends StatelessWidget {
  const TenturaAvatar({
    required this.profile,
    super.key,
    this.sizeBucket = TenturaAvatarSize.medium,
    this.size,
    this.showAuthorStar = false,
    this.isSelf = false,
    this.withRating = false,
    bool? withContactBadge,
    this.overlayBadge,
    this.isOnline = false,
    this.boxFit = BoxFit.cover,
    this.imageBuilder,
    this.onTap,
  }) : withContactBadge = withContactBadge ?? withRating;

  const TenturaAvatar.big({
    required this.profile,
    super.key,
    this.showAuthorStar = false,
    this.isSelf = false,
    this.withRating = false,
    bool? withContactBadge,
    this.overlayBadge,
    this.isOnline = false,
    this.boxFit = BoxFit.cover,
    this.imageBuilder,
    this.onTap,
  }) : sizeBucket = TenturaAvatarSize.big,
       size = kTenturaAvatarBigSize,
       withContactBadge = withContactBadge ?? withRating;

  const TenturaAvatar.medium({
    required this.profile,
    super.key,
    this.size,
    this.showAuthorStar = false,
    this.isSelf = false,
    this.withRating = false,
    bool? withContactBadge,
    this.overlayBadge,
    this.isOnline = false,
    this.boxFit = BoxFit.cover,
    this.imageBuilder,
    this.onTap,
  }) : sizeBucket = TenturaAvatarSize.medium,
       withContactBadge = withContactBadge ?? withRating;

  const TenturaAvatar.small({
    required this.profile,
    super.key,
    this.size,
    this.showAuthorStar = false,
    this.isSelf = false,
    this.withRating = false,
    bool? withContactBadge,
    this.overlayBadge,
    this.isOnline = false,
    this.boxFit = BoxFit.cover,
    this.imageBuilder,
    this.onTap,
  }) : sizeBucket = TenturaAvatarSize.small,
       withContactBadge = withContactBadge ?? withRating;

  const TenturaAvatar.tiny({
    required this.profile,
    super.key,
    this.size,
    this.showAuthorStar = false,
    this.isSelf = false,
    this.withRating = false,
    bool? withContactBadge,
    this.overlayBadge,
    this.isOnline = false,
    this.boxFit = BoxFit.cover,
    this.imageBuilder,
    this.onTap,
  }) : sizeBucket = TenturaAvatarSize.tiny,
       withContactBadge = withContactBadge ?? withRating;

  final Profile profile;
  final TenturaAvatarSize sizeBucket;
  final double? size;
  final bool showAuthorStar;
  final bool isSelf;
  final bool withRating;
  final bool withContactBadge;
  final Widget? overlayBadge;
  final bool isOnline;
  final BoxFit boxFit;

  /// Builds a replacement image inside the avatar, using the usual image or
  /// initials as a fallback.
  final Widget Function(double size, Widget fallback)? imageBuilder;

  final VoidCallback? onTap;

  static Widget avatarPlaceholder({
    int? cacheHeight,
    int? cacheWidth,
    BoxFit? fit,
  }) => Image.asset(
    'images/placeholder/avatar.jpg',
    cacheHeight: cacheHeight,
    cacheWidth: cacheWidth,
    fit: fit,
  );

  static double resolveSize(BuildContext context, TenturaAvatarSize bucket) {
    final tt = context.tt;
    return switch (bucket) {
      TenturaAvatarSize.big => kTenturaAvatarBigSize,
      TenturaAvatarSize.medium => tt.avatarSize,
      TenturaAvatarSize.small => tt.metadataAvatarSize,
      TenturaAvatarSize.tiny => tt.avatarTinySize,
    };
  }

  double _effectiveSize(BuildContext context) =>
      size ?? resolveSize(context, sizeBucket);

  bool _allowsMeritDecorations(BuildContext context, double s) {
    return switch (sizeBucket) {
      TenturaAvatarSize.tiny => s >= context.tt.metadataAvatarSize,
      _ => true,
    };
  }

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final s = _effectiveSize(context);
    final cache = s.ceil();
    final meritOk = _allowsMeritDecorations(context, s);
    final paintRating = withRating && meritOk;
    // The glyph scales with the avatar; on a hero avatar it became the
    // heaviest thing on the page while the screen already says it in words.
    final paintContact =
        withContactBadge && meritOk && s <= kTenturaAvatarBadgeMaxSize;

    final initials = initialsForProfile(profile);
    final avatarCore = profile.hasNoAvatar
        ? ProfileAvatarInitials(
            lettering: initials,
            size: s,
            hueKey: profile.id,
          )
        : _Network(
            profile: profile,
            cacheSize: cache,
            initials: initials,
            size: s,
            boxFit: boxFit,
          );

    final buildImage = imageBuilder;
    Widget inner = ClipOval(
      child: Container(
        width: s,
        height: s,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: tt.border),
        ),
        child: buildImage == null
            ? avatarCore
            : LayoutBuilder(
                builder: (_, constraints) =>
                    buildImage(constraints.maxWidth, avatarCore),
              ),
      ),
    );

    if (paintRating || paintContact) {
      final scheme = Theme.of(context).colorScheme;
      inner = SizedBox.square(
        dimension: s,
        child: CustomPaint(
          painter: paintRating
              ? _RatingArcsPainter(
                  color: scheme.primary,
                  score: profile.score,
                )
              : null,
          foregroundPainter: paintContact
              ? _AvatarBadgePainter(
                  color: scheme.primary,
                  badgeFill: scheme.surface,
                  isMutuallyVisible: profile.isMutuallyVisible,
                  isMutualFriend: profile.isMutualFriend,
                )
              : null,
          child: paintRating
              ? Padding(
                  padding: EdgeInsets.all(s / 8),
                  child: inner,
                )
              : inner,
        ),
      );
    } else {
      inner = SizedBox.square(dimension: s, child: inner);
    }

    if (isSelf) {
      inner = _SelfHalo(size: s, child: inner);
    }

    if (showAuthorStar || overlayBadge != null || isOnline) {
      inner = Stack(
        clipBehavior: Clip.none,
        children: [
          inner,
          if (showAuthorStar) ProfileAuthorStarBadge(avatarSize: s),
          if (overlayBadge != null)
            Positioned(
              right: -1,
              bottom: -1,
              child: _OverlayBadge(size: s, child: overlayBadge!),
            ),
          if (isOnline)
            Positioned(
              right: 0,
              bottom: 0,
              child: TenturaPresenceDot(size: s * 0.28),
            ),
        ],
      );
    }

    if (onTap != null) {
      // #416: a tappable avatar is a button named after the person, not the
      // initials painted inside it.
      // #415: and it carries the focus state, so Tab shows on the web.
      final avatar = inner;
      inner = TenturaFocusSemantics(
        builder: (context, focused) => Semantics(
          container: true,
          button: true,
          label: openProfileLabel(context, profile),
          focused: focused,
          onTap: onTap,
          excludeSemantics: true,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: avatar,
            ),
          ),
        ),
      );
    }

    return inner;
  }

  /// Screen-reader name of an avatar that opens [profile]:
  /// "Name, open profile".
  static String openProfileLabel(BuildContext context, Profile profile) {
    final l10n = L10n.of(context);
    // #660: the name as shown ([Profile.shownName]), not the stored one.
    final name = profile.shownName.trim();
    if (l10n == null) {
      return name.isEmpty ? 'Open profile' : '$name, open profile';
    }
    return name.isEmpty
        ? l10n.avatarOpenProfileUnnamed
        : l10n.avatarOpenProfile(name);
  }

  /// Initials when there is no profile photo (also used by room mini avatars).
  ///
  /// When the second word is a dev/QA-style **`Q` + digits** label (e.g. `Bob
  /// Q1106`), the second glyph is the **last decimal digit** of that code so two
  /// people with the same first name + `Q…` pattern do not both show e.g. `BQ`
  /// (#1066). Letter runs use grapheme-safe clusters so leading emoji or combining
  /// marks are not cut on UTF-16 boundaries (#1093). This does not guarantee
  /// globally unique initials; the `hueKey` passed to [ProfileAvatarInitials]
  /// (usually the profile's user id) still drives the stable background colour and
  /// can collide across users.
  static String initialsForProfile(Profile profile) {
    final letter = RegExp(r'\p{L}', unicode: true);

    String upperEachGrapheme(String s) =>
        s.characters.map((g) => g.toUpperCase()).join();

    // Grapheme-safe extraction: never slice UTF-16 between surrogate halves;
    // skip leading emoji/symbols to the first letter; combine marks stay on letters.
    final leadingNonLetters = RegExp(r'^[^\p{L}]*', unicode: true);
    final letterCluster = RegExp(r'\p{L}[\p{M}]*', unicode: true);

    String? leadingLetterCluster(String word) {
      final after = word.replaceFirst(leadingNonLetters, '');
      if (after.isEmpty) {
        return null;
      }
      return letterCluster.firstMatch(after)?.group(0);
    }

    Iterable<String> letterClustersInWord(String word) sync* {
      var rest = word.replaceFirst(leadingNonLetters, '');
      while (rest.isNotEmpty) {
        final m = letterCluster.firstMatch(rest);
        if (m == null) {
          break;
        }
        yield m.group(0)!;
        rest = rest.substring(m.end).replaceFirst(leadingNonLetters, '');
      }
    }

    /// Visible / objective names: grapheme-aware letters; `Q`+digits second word
    /// uses the last digit (#1066).
    String fromOrdinaryVisibleName(String name) {
      final t = name.trim();
      if (t.isEmpty) {
        return '';
      }

      final tokens = t.split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
      if (tokens.length >= 2) {
        var firstIdx = -1;
        String? firstCluster;
        for (var i = 0; i < tokens.length; i++) {
          final c = leadingLetterCluster(tokens[i]);
          if (c != null) {
            firstIdx = i;
            firstCluster = c;
            break;
          }
        }
        if (firstCluster != null) {
          final firstU = upperEachGrapheme(firstCluster);
          for (var j = firstIdx + 1; j < tokens.length; j++) {
            final qMatch = _qTrailingDigits.firstMatch(tokens[j]);
            if (qMatch != null) {
              final digits = qMatch.group(1)!;
              if (digits.isNotEmpty) {
                return '$firstU${digits[digits.length - 1]}';
              }
            }
          }
          for (var j = firstIdx + 1; j < tokens.length; j++) {
            final c2 = leadingLetterCluster(tokens[j]);
            if (c2 != null) {
              return upperEachGrapheme('$firstCluster$c2');
            }
          }
          return firstU;
        }
      }

      final fromOneWord = letterClustersInWord(t).take(2).toList();
      if (fromOneWord.length >= 2) {
        return upperEachGrapheme('${fromOneWord[0]}${fromOneWord[1]}');
      }
      if (fromOneWord.length == 1) {
        return upperEachGrapheme(fromOneWord[0]);
      }

      final graphemes = t.characters.toList();
      if (graphemes.isEmpty) {
        return '';
      }
      if (graphemes.length == 1) {
        return upperEachGrapheme(graphemes.first);
      }
      return upperEachGrapheme('${graphemes[0]}${graphemes[1]}');
    }

    /// Contact alias: word-aware when the alias contains letters; if none, caller
    /// falls back to objective name (#1075).
    String fromContactAlias(String alias) {
      final trimmed = alias.trim();
      if (trimmed.isEmpty) {
        return '';
      }
      if (!letter.hasMatch(trimmed)) {
        return '';
      }
      return fromOrdinaryVisibleName(trimmed);
    }

    final trimmedContact = profile.contactName.trim();
    if (trimmedContact.isNotEmpty) {
      final fromAlias = fromContactAlias(trimmedContact);
      if (fromAlias.isNotEmpty) {
        return fromAlias;
      }
      final objective = fromOrdinaryVisibleName(profile.objectiveDisplayNameForViewer);
      return objective.isNotEmpty ? objective : '?';
    }

    final fromShown = fromOrdinaryVisibleName(profile.shownName);
    return fromShown.isNotEmpty ? fromShown : '?';
  }

  static final RegExp _qTrailingDigits = RegExp(r'^[Qq](\d+)$');
}

class _Network extends StatelessWidget {
  const _Network({
    required this.profile,
    required this.cacheSize,
    required this.initials,
    required this.size,
    required this.boxFit,
  });

  final Profile profile;
  final int cacheSize;
  final String initials;
  final double size;
  final BoxFit boxFit;

  @override
  Widget build(BuildContext context) {
    final image = profile.image;
    final net = Image.network(
      profile.avatarUrl,
      errorBuilder: (context, error, stackTrace) => ProfileAvatarInitials(
        lettering: initials,
        size: size,
        hueKey: profile.id,
      ),
      // Only one cache dimension: both set would decode to a square and stretch.
      cacheWidth: cacheSize,
      fit: boxFit,
    );
    if (image?.blurHash.isEmpty ?? true) {
      return net;
    }
    return BlurHash(
      image!.blurHash,
      child: net,
    );
  }
}

/// Circular initials fallback when a profile has no photo (or network load fails).
///
/// With a [hueKey] (the user id) each person gets a stable colour from
/// [TenturaColorPalette.avatarHues], so a list of five people is scannable by
/// colour (UI review #198). Without one it uses the brand container.
class ProfileAvatarInitials extends StatelessWidget {
  const ProfileAvatarInitials({
    required this.lettering,
    required this.size,
    this.hueKey,
    super.key,
  });

  final String lettering;
  final double size;
  final String? hueKey;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final key = hueKey;
    final swatch = key == null || key.isEmpty
        ? TenturaSwatch(
            container: scheme.secondaryContainer,
            onContainer: scheme.onSecondaryContainer,
          )
        : context.palette.avatarHueFor(key);
    // #808: a size that changes every frame means new FreeType work every
    // frame; see kForceSingleThreadedSkwasm (hook/build/versioned_web_assets.dart).
    final fontSize = size * 0.38;
    return ColoredBox(
      color: swatch.container,
      child: Center(
        child: Text(
          lettering,
          maxLines: 1,
          style: TenturaText.bodySmall(swatch.onContainer).copyWith(
            fontSize: fontSize,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

/// Bottom-right star badge for beacon author avatars (HUD, stacks, tiles).
class ProfileAuthorStarBadge extends StatelessWidget {
  const ProfileAuthorStarBadge({
    required this.avatarSize,
    super.key,
  });

  final double avatarSize;

  @override
  Widget build(BuildContext context) {
    final iconSize = avatarSize * 0.5;
    return Positioned(
      right: -2,
      bottom: -2,
      child: Icon(
        Icons.star_rounded,
        size: iconSize,
        color: Theme.of(context).colorScheme.primary,
      ),
    );
  }
}

class _SelfHalo extends StatelessWidget {
  const _SelfHalo({
    required this.size,
    required this.child,
  });

  final double size;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(child: child),
          IgnorePointer(
            child: CustomPaint(
              painter: _SelfAvatarRingPainter(
                color: color,
                strokeWidth: 2,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SelfAvatarRingPainter extends CustomPainter {
  _SelfAvatarRingPainter({
    required this.color,
    required this.strokeWidth,
  });

  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.shortestSide / 2 - strokeWidth / 2;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..isAntiAlias = true;
    canvas.drawCircle(c, r, paint);
  }

  @override
  bool shouldRepaint(covariant _SelfAvatarRingPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.strokeWidth != strokeWidth;
}

class _OverlayBadge extends StatelessWidget {
  const _OverlayBadge({
    required this.size,
    required this.child,
  });

  final double size;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final badgeSize = size * 0.44;
    final iconSize = size * 0.26;
    return Container(
      width: badgeSize,
      height: badgeSize,
      decoration: BoxDecoration(
        color: scheme.surface,
        shape: BoxShape.circle,
        border: Border.all(
          color: scheme.outlineVariant,
        ),
      ),
      alignment: Alignment.center,
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: IconTheme.merge(
          data: IconThemeData(size: iconSize),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: child,
          ),
        ),
      ),
    );
  }
}

class _RatingArcsPainter extends CustomPainter {
  _RatingArcsPainter({
    required this.color,
    required this.score,
  });

  final Color color;
  final double score;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(0, 0, size.width, size.height);
    final paint = Paint()
      ..color = color
      ..isAntiAlias = true
      ..strokeWidth = size.height / 12
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    for (var i = 0; i < 3; i++) {
      if (score > kAvatarRatingSector * (i + 1)) {
        canvas.drawArc(
          rect,
          _degreeToRadians(90 + 67.5 * i),
          _degreeToRadians(45),
          false,
          paint,
        );
      } else {
        break;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _RatingArcsPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.score != score;

  static double _degreeToRadians(double degree) => (pi / 180) * degree;
}

/// Bottom-right MeritRank eye or mutual-contact badge.
class _AvatarBadgePainter extends CustomPainter {
  _AvatarBadgePainter({
    required this.color,
    required this.badgeFill,
    required this.isMutuallyVisible,
    required this.isMutualFriend,
  });

  final Color color;
  final Color badgeFill;
  final bool? isMutuallyVisible;
  final bool isMutualFriend;

  @override
  void paint(Canvas canvas, Size size) {
    if (isMutualFriend) {
      _paintMutualContactBadge(canvas, size, color, badgeFill);
    } else {
      final eye = _eyeGlyph(isMutuallyVisible);
      if (eye != null) {
        _paintBottomRightIconGlyph(canvas, size, color, eye);
      }
    }
  }

  static void _paintMutualContactBadge(
    Canvas canvas,
    Size box,
    Color primary,
    Color discFill,
  ) {
    final slotLeft = box.height / 8;
    final slotTop = box.width / 1.5;
    final scale = box.height / 2 / 24;
    final iconSize = 24 * scale;

    final disc = Paint()
      ..isAntiAlias = true
      ..style = PaintingStyle.fill
      ..color = discFill;

    final ring = Paint()
      ..isAntiAlias = true
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = primary.withValues(alpha: 0.16);

    final link = Paint()
      ..isAntiAlias = true
      ..style = PaintingStyle.fill
      ..color = primary;
    final bar = RRect.fromRectAndRadius(
      const Rect.fromLTWH(7, 10.9, 10, 2.2),
      const Radius.circular(1.1),
    );

    canvas
      ..save()
      ..translate(slotLeft + box.width - iconSize, slotTop)
      ..scale(scale)
      ..drawCircle(const Offset(12, 12), 10, disc)
      ..drawCircle(const Offset(12, 12), 9.25, ring)
      ..drawRRect(bar, link)
      ..drawCircle(const Offset(7, 12), 3, link)
      ..drawCircle(const Offset(17, 12), 3, link)
      ..restore();
  }

  static void _paintBottomRightIconGlyph(
    Canvas canvas,
    Size box,
    Color color,
    IconData icon,
  ) {
    final builder =
        ui.ParagraphBuilder(
            ui.ParagraphStyle(
              fontFamily: icon.fontFamily,
              textAlign: TextAlign.right,
              fontSize: box.height / 2,
              maxLines: 1,
            ),
          )
          ..pushStyle(ui.TextStyle(color: color))
          ..addText(String.fromCharCode(icon.codePoint));
    final paragraph = builder.build()
      ..layout(ui.ParagraphConstraints(width: box.width));
    canvas.drawParagraph(
      paragraph,
      Offset(box.height / 8, box.width / 1.5),
    );
  }

  static IconData? _eyeGlyph(bool? isMutuallyVisible) {
    if (isMutuallyVisible == null) {
      return null;
    }
    return isMutuallyVisible ? TenturaIcons.eyeOpen : TenturaIcons.eyeClosed;
  }

  @override
  bool shouldRepaint(covariant _AvatarBadgePainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.badgeFill != badgeFill ||
      oldDelegate.isMutuallyVisible != isMutuallyVisible ||
      oldDelegate.isMutualFriend != isMutualFriend;
}

/// Wraps a facepile slot in a ring of [ringColor], drawn outside the avatar
/// so the stack keeps its geometry while overlapped faces stay separate.
class TenturaAvatarStackRing extends StatelessWidget {
  const TenturaAvatarStackRing({
    required this.child,
    this.ringColor,
    super.key,
  });

  final Widget child;

  /// Defaults to the card surface, which is where facepiles sit.
  final Color? ringColor;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    position: DecorationPosition.foreground,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      border: Border.all(
        color: ringColor ?? context.tt.surface,
        width: kTenturaAvatarStackRing,
        strokeAlign: BorderSide.strokeAlignOutside,
      ),
    ),
    child: child,
  );
}
