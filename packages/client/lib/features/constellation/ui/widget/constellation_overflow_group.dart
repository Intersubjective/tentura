import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../bloc/constellation_cubit.dart';

/// Measured size of [ConstellationOverflowGroup] for a [label] at the current
/// theme, tokens, and text scaler — matches the widget layout math.
Size constellationOverflowChipSize(BuildContext context, String label) {
  final tt = context.tt;
  final theme = Theme.of(context);
  final textScaler = MediaQuery.textScalerOf(context);
  final style = theme.textTheme.labelLarge;
  final key = (
    label,
    style,
    textScaler,
    Directionality.of(context),
    tt.screenHPadding,
    tt.iconSize,
    tt.iconTextGap,
    tt.tightGap,
  );
  return _chipSizeCache.putIfAbsent(key, () {
    if (_chipSizeCache.length >= _chipSizeCacheLimit) {
      _chipSizeCache.clear();
    }
    return _measureChip(context, label, tt, style, textScaler);
  });
}

const _chipSizeCacheLimit = 256;
final _chipSizeCache = <Object, Size>{};

Size _measureChip(
  BuildContext context,
  String label,
  TenturaTokens tt,
  TextStyle? style,
  TextScaler textScaler,
) {
  final textPainter = TextPainter(
    text: TextSpan(text: label, style: style),
    maxLines: 1,
    textDirection: Directionality.of(context),
    textScaler: textScaler,
  )..layout();
  final textWidth = textPainter.width;
  final textHeight = textPainter.height;
  final width =
      2 * tt.screenHPadding + tt.iconSize + tt.iconTextGap + textWidth;
  final height = math.max(
    kMinInteractiveDimension,
    textHeight + 2 * tt.tightGap,
  );
  return Size(width, height);
}

/// Hidden satellite ids for [authorId] that the label budget did not draw.
({int posts, int requests}) constellationOverflowHiddenSatelliteBreakdown(
  ConstellationCubit cubit,
  String authorId,
) {
  final plan = cubit.state.composition?.labelPlan;
  if (plan == null) return (posts: 0, requests: 0);
  final allIds = plan.layoutRequestsByAuthor[authorId] ?? const [];
  var posts = 0;
  var requests = 0;
  for (final id in allIds) {
    if (cubit.displayedRequestIds.contains(id)) continue;
    if (cubit.isPostId(id)) {
      posts++;
    } else {
      requests++;
    }
  }
  return (posts: posts, requests: requests);
}

/// Visible chip label and accessibility label for an author's overflow control.
({String chipLabel, String semanticsLabel}) constellationOverflowChipCopy({
  required ConstellationCubit cubit,
  required String authorId,
  required int hiddenCount,
  required bool expanded,
  required L10n l10n,
  String? authorName,
}) {
  final name = authorName ?? authorId;
  final breakdown = constellationOverflowHiddenSatelliteBreakdown(
    cubit,
    authorId,
  );
  final postsOnly = breakdown.posts > 0 && breakdown.requests == 0;
  if (expanded) {
    final chipLabel = postsOnly
        ? l10n.constellationFewerPosts
        : l10n.constellationFewerRequests;
    return (
      chipLabel: chipLabel,
      semanticsLabel: '$chipLabel, $name',
    );
  }
  if (postsOnly) {
    return (
      chipLabel: l10n.constellationMorePosts(hiddenCount),
      semanticsLabel: l10n.constellationMorePostsByAuthor(hiddenCount, name),
    );
  }
  return (
    chipLabel: l10n.constellationMoreRequests(hiddenCount),
    semanticsLabel: l10n.constellationMoreRequestsByAuthor(hiddenCount, name),
  );
}

Widget _overflowSurface(BuildContext context, Widget child) => DecoratedBox(
  decoration: ShapeDecoration(
    shape: const StadiumBorder(),
    shadows: TenturaShadows.floating(Theme.of(context).brightness),
  ),
  child: Material(
    color: context.tt.card,
    shape: StadiumBorder(side: BorderSide(color: context.tt.photoHairline)),
    child: child,
  ),
);

/// Labelled expansion control for a person's request satellites hidden by the
/// label budget. A secondary tap on the author node may toggle the same state.
class ConstellationOverflowGroup extends StatefulWidget {
  const ConstellationOverflowGroup({
    required this.authorId,
    required this.authorName,
    required this.hiddenCount,
    this.textOnly = false,
    super.key,
  });

  final String authorId;
  final String authorName;
  final int hiddenCount;

  /// List rows use a text action; map overlays use the floating chip surface.
  final bool textOnly;

  @override
  State<ConstellationOverflowGroup> createState() =>
      _ConstellationOverflowGroupState();
}

class _ConstellationOverflowGroupState
    extends State<ConstellationOverflowGroup> {
  /// Expansion the chip last drew. The expanded set lives on the cubit, not in
  /// the state, so this is the only baseline `buildWhen` can compare against.
  bool? _shownExpanded;

  String get authorId => widget.authorId;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ConstellationCubit, ConstellationState>(
      buildWhen: (_, _) =>
          context.read<ConstellationCubit>().isSatelliteOverflowExpanded(
            authorId,
          ) !=
          _shownExpanded,
      builder: (context, state) => _buildChip(context),
    );
  }

  void _toggle(BuildContext context, ConstellationCubit cubit) {
    final state = cubit.state;
    cubit.toggleSatelliteOverflow(
      authorId,
      refitInsets: cubit.fieldCameraViewportInsets(
        context,
        contextPanelVisible:
            state.selectedPersonId != null || state.selectedRequestId != null,
      ),
    );
  }

  Widget _buildChip(BuildContext context) {
    final cubit = context.read<ConstellationCubit>();
    final expanded = cubit.isSatelliteOverflowExpanded(authorId);
    _shownExpanded = expanded;
    final hiddenCount = widget.hiddenCount;
    final authorName = widget.authorName;
    if (!expanded && hiddenCount <= 0) {
      return const SizedBox.shrink();
    }

    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final theme = Theme.of(context);
    final copy = constellationOverflowChipCopy(
      cubit: cubit,
      authorId: authorId,
      hiddenCount: hiddenCount,
      expanded: expanded,
      l10n: l10n,
      authorName: authorName,
    );
    final label = copy.chipLabel;
    final semanticsLabel = copy.semanticsLabel;
    final chipSize = constellationOverflowChipSize(context, label);

    final action = InkWell(
      onTap: () => _toggle(context, cubit),
      onSecondaryTap: () => _toggle(context, cubit),
      customBorder: const StadiumBorder(),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: tt.screenHPadding,
          vertical: tt.tightGap,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              expanded ? Icons.expand_less : Icons.expand_more,
              size: tt.iconSize,
              color: theme.colorScheme.primary,
            ),
            SizedBox(width: tt.iconTextGap),
            Flexible(
              child: Text(
                label,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.primary,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );

    return Semantics(
      button: true,
      expanded: expanded,
      identifier: 'constellation.overflow.$authorId',
      label: semanticsLabel,
      child: SizedBox(
        key: Key('constellation.overflow.$authorId'),
        width: chipSize.width,
        height: chipSize.height,
        child: widget.textOnly
            ? Material(type: MaterialType.transparency, child: action)
            : _overflowSurface(context, action),
      ),
    );
  }
}

/// «+N» marker next to the selected Post: members the server hid plus visible
/// members not placed because of the render cap. Not interactive.
class ConstellationPostOverflowChip extends StatelessWidget {
  const ConstellationPostOverflowChip({
    required this.postId,
    required this.hiddenCount,
    super.key,
  });

  final String postId;
  final int hiddenCount;

  @override
  Widget build(BuildContext context) {
    if (hiddenCount <= 0) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final label = '+$hiddenCount';
    final size = constellationOverflowChipSize(context, label);
    return Semantics(
      identifier: 'constellation.postOverflow.$postId',
      label: label,
      child: SizedBox(
        key: Key('constellation.postOverflow.$postId'),
        width: size.width,
        height: size.height,
        child: _overflowSurface(
          context,
          Center(
            child: Text(
              label,
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.primary,
              ),
              maxLines: 1,
            ),
          ),
        ),
      ),
    );
  }
}
