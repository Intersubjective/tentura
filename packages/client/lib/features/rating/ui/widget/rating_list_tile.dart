import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/self_aware_profile_avatar.dart';
import 'package:tentura/ui/widget/self_user_highlight.dart';

import '../bloc/rating_cubit.dart';

/// Threshold on 0-100 scale for "support" (above = meaningful trust).
const _kSupportThreshold = 10.0;

enum _ReciprocityClass { mutual, oneWayOut, oneWayIn, none }

_ReciprocityClass _reciprocityClass(double direct, double reverse) {
  final dp = direct > _kSupportThreshold;
  final rp = reverse > _kSupportThreshold;
  if (dp && rp) return _ReciprocityClass.mutual;
  if (dp && !rp) return _ReciprocityClass.oneWayOut;
  if (!dp && rp) return _ReciprocityClass.oneWayIn;
  return _ReciprocityClass.none;
}

/// Gap between Rating columns — shared by the header and every row so the
/// labels stand over their tiles.
const double kRatingColumnGap = kSpacingSmall;

class RatingListTile extends StatelessWidget {
  const RatingListTile({
    required this.profile,
    super.key,
  });

  final Profile profile;

  static double _widestWord(
    BuildContext context,
    Iterable<String> words,
    TextStyle? style,
  ) => words
      .map(
        (word) => TenturaTopBarControl.textWidth(
          context,
          word,
          DefaultTextStyle.of(context).style.merge(style),
        ),
      )
      .fold(0, math.max);

  static double _heatmapAlpha(double score) {
    final v = score / 100;
    if (v <= 0) return 0.08;
    if (v >= 1) return 1;
    return v.clamp(0.08, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final tt = context.tt;
    final l10n = L10n.of(context)!;
    final direct = profile.score;
    final reverse = profile.rScore;
    final alphaDirect = _heatmapAlpha(direct);
    final alphaReverse = _heatmapAlpha(reverse);
    final reciprocity = _reciprocityClass(direct, reverse);
    // White on a pale tile ('1.0' at 8 % primary) was invisible: pick the
    // label colour from the tile as it is actually painted.
    Color scoreFg(double alpha) {
      final fill = Color.alphaBlend(
        colorScheme.primary.withValues(alpha: alpha),
        colorScheme.surface,
      );
      // Whichever ink contrasts more with the painted tile — in dark mode a
      // pale tile is near-black, where onPrimary (navy) vanished (#208).
      double contrast(Color a, Color b) {
        final la = a.computeLuminance();
        final lb = b.computeLuminance();
        return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
      }

      final candidates = [colorScheme.onSurface, colorScheme.onPrimary];
      return contrast(candidates[0], fill) >= contrast(candidates[1], fill)
          ? candidates[0]
          : candidates[1];
    }

    String badgeLabel;
    Color badgeFg;
    switch (reciprocity) {
      case _ReciprocityClass.mutual:
        badgeLabel = l10n.classMutual;
        badgeFg = colorScheme.primary;
      case _ReciprocityClass.oneWayOut:
        badgeLabel = l10n.classOneWayOut;
        badgeFg = tt.warn;
      case _ReciprocityClass.oneWayIn:
        badgeLabel = l10n.classOneWayIn;
        // Neutral, so it stays distinct from the brand "mutual" label.
        badgeFg = colorScheme.onSurfaceVariant;
      case _ReciprocityClass.none:
        badgeLabel = l10n.classNone;
        badgeFg = colorScheme.onSurfaceVariant;
    }

    final badgeStyle = TenturaText.status(badgeFg);

    const rowHeight = 56.0;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => context.read<RatingCubit>().showProfile(profile.id),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: kSpacingSmall),
        child: SizedBox(
          height: rowHeight,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Alter: avatar + name (double width)
              Expanded(
                flex: 4,
                child: Row(
                  children: [
                    SelfAwareAvatar(profile: profile, meritDebugChrome: true),
                    const SizedBox(width: kSpacingSmall),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          BlocBuilder<ProfileCubit, ProfileState>(
                            buildWhen: (p, c) => p.profile.id != c.profile.id,
                            builder: (context, state) {
                              final l10n = L10n.of(context)!;
                              final name = SelfUserHighlight.displayName(
                                l10n,
                                profile,
                                state.profile.id,
                              );
                              final style = SelfUserHighlight.nameStyle(
                                Theme.of(context),
                                textTheme.titleSmall,
                                SelfUserHighlight.profileIsSelf(
                                  profile,
                                  state.profile.id,
                                ),
                              );
                              return LayoutBuilder(
                                builder: (context, constraints) => Text(
                                  name,
                                  style: style,
                                  // A first word wider than the column would
                                  // break inside the word: ellipsize it on
                                  // one line instead (#1678).
                                  maxLines:
                                      _widestWord(
                                            context,
                                            name.split(' ').take(1),
                                            style,
                                          ) >
                                          constraints.maxWidth
                                      ? 1
                                      : 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: kRatingColumnGap),
              // Rank from you (heatmap) – rectangle filling the cell
              Expanded(
                flex: 2,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Container(
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(
                      horizontal: kSpacingSmall,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.primary.withValues(alpha: alphaDirect),
                      borderRadius: BorderRadius.circular(kBorderRadius),
                    ),
                    child: Text(
                      direct.toStringAsFixed(0),
                      style: textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w500,
                        color: scoreFg(alphaDirect),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: kRatingColumnGap),
              // Rank to you (heatmap) – rectangle filling the cell
              Expanded(
                flex: 2,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Container(
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(
                      horizontal: kSpacingSmall,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.primary.withValues(
                        alpha: alphaReverse,
                      ),
                      borderRadius: BorderRadius.circular(kBorderRadius),
                    ),
                    child: Text(
                      reverse.toStringAsFixed(0),
                      style: textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w500,
                        color: scoreFg(alphaReverse),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: kRatingColumnGap),
              // Class badge
              Expanded(
                flex: 2,
                child: Center(
                  // Plain status text, not a pill (design-system principle 2,
                  // UI review #208); wraps instead of truncating to "one-…".
                  // A word wider than the column shrinks rather than breaking
                  // inside («взаимн / о» at 320 px, #1678).
                  child: LayoutBuilder(
                    builder: (context, constraints) => FittedBox(
                      fit: BoxFit.scaleDown,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: math.max(
                            constraints.maxWidth,
                            _widestWord(
                              context,
                              badgeLabel.split(' '),
                              badgeStyle,
                            ),
                          ),
                        ),
                        child: Text(
                          badgeLabel,
                          style: badgeStyle,
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
