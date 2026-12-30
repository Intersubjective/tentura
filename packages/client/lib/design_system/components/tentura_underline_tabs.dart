import 'package:flutter/material.dart';

import 'tentura_count_badge.dart';
import 'tentura_unread_dot.dart';
import '../tentura_radii.dart';
import '../tentura_spacing.dart';
import '../tentura_text.dart';
import '../tentura_tokens.dart';

enum TenturaTabCountStyle { badge, plainText }

/// How the equal-width tabs of a row with icons are drawn (#609).
enum _TabLabelMode { iconAndLabel, labelOnly, iconOnly }

/// Icon size for tabs with [TenturaUnderlineTabs.icons] — matches HUD row icons
/// so the 48px pinned beacon bar stays valid across WindowClass.
const double _kTabIconSize = 20;

/// Underline tab row with a full-width divider and a label-width underline.
///
/// Optional [attentionIndex] + [attentionActive] pulse a soft highlight on that
/// tab (respects [MediaQuery.disableAnimationsOf] with a static highlight).
///
/// When [icons] is set and icon+text does not fit each equal slot, the row
/// first drops the icons and keeps the labels (#609); only when a label alone
/// does not fit either does it show icons only. Every flex tab takes the same
/// step, and badges are not part of that fit decision.
class TenturaUnderlineTabs extends StatefulWidget {
  const TenturaUnderlineTabs({
    required this.tabs,
    required this.selectedIndex,
    required this.onChanged,
    this.icons,
    this.badges,
    this.attentionBadgeTabs = const {},
    this.unreadBadgeTabs = const {},
    this.secondaryBadges,
    this.dots,
    this.dotSemanticsLabel,
    this.tabIds,
    this.attentionIndex,
    this.attentionActive = false,
    this.countStyle = TenturaTabCountStyle.badge,
    this.compactIconTabs = const {},
    this.wrapLabels = false,
    this.wrapTabs = false,
    super.key,
  });

  final List<String> tabs;
  final int selectedIndex;
  final ValueChanged<int> onChanged;

  /// Optional per-tab icons. Same length as [tabs] when non-null.
  final List<IconData>? icons;

  final List<int?>? badges;

  /// Tabs whose primary badge counts decisions awaiting the viewer.
  final Set<int> attentionBadgeTabs;

  /// Tabs whose primary badge counts unseen activity. Decision styling wins
  /// if a tab is also marked in [attentionBadgeTabs].
  final Set<int> unreadBadgeTabs;

  /// Optional per-tab second count. Same length as [tabs] when non-null;
  /// entries null or <=0 are hidden.
  final List<int?>? secondaryBadges;

  /// Optional per-tab attention dot (something to look at, no count). Same
  /// length as [tabs] when non-null; hidden while the tab shows a badge.
  final List<bool>? dots;

  /// Screen-reader text of a dot (e.g. «Plan: a step needs you»).
  final String? dotSemanticsLabel;

  /// Optional stable ids for test keys. Same length as [tabs] when non-null.
  final List<String>? tabIds;

  /// Tab index to emphasize when [attentionActive] is true.
  final int? attentionIndex;

  /// When true (with a valid [attentionIndex]), show pulse or static highlight.
  final bool attentionActive;

  /// How [badges] and [secondaryBadges] render. Defaults to [TenturaTabCountStyle.badge].
  final TenturaTabCountStyle countStyle;

  /// Indices rendered at a fixed compact width, icon-only, outside the
  /// equal-width distribution — for a secondary tab at the row's end.
  final Set<int> compactIconTabs;

  /// Allow scope labels in narrow sheets to use multiple lines.
  final bool wrapLabels;

  /// Start another row if the full tab labels cannot fit side by side.
  final bool wrapTabs;

  @override
  State<TenturaUnderlineTabs> createState() => _TenturaUnderlineTabsState();
}

class _TenturaUnderlineTabsState extends State<TenturaUnderlineTabs>
    with SingleTickerProviderStateMixin {
  AnimationController? _attentionController;

  static const double _staticAttentionOpacity = 0.12;
  static const double _animatedAttentionOpacityMin = 0.06;
  static const double _animatedAttentionOpacityRange = 0.14;

  bool get _attentionTargetValid {
    final i = widget.attentionIndex;
    return i != null && i >= 0 && i < widget.tabs.length;
  }

  bool get _shouldShowAttention =>
      widget.attentionActive && _attentionTargetValid;

  void _syncAttentionAnimation() {
    if (!_shouldShowAttention) {
      _attentionController?.dispose();
      _attentionController = null;
      return;
    }

    final disableMotion = MediaQuery.disableAnimationsOf(context);
    if (disableMotion) {
      _attentionController?.dispose();
      _attentionController = null;
      return;
    }

    _attentionController ??= AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 850),
    );
    if (!_attentionController!.isAnimating) {
      _attentionController!.repeat(reverse: true);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAttentionAnimation();
  }

  @override
  void didUpdateWidget(TenturaUnderlineTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.attentionActive != widget.attentionActive ||
        oldWidget.attentionIndex != widget.attentionIndex ||
        oldWidget.tabs.length != widget.tabs.length) {
      _syncAttentionAnimation();
    }
  }

  @override
  void dispose() {
    _attentionController?.dispose();
    super.dispose();
  }

  /// Whether icon+label fits every equal slot, else whether the label alone
  /// does (#609: «Обсуждение» with its icon is wider than a quarter of a
  /// phone, so the row keeps its words and drops the icons first). Badges
  /// are ignored so count chips do not flip the whole row between modes.
  /// [TenturaUnderlineTabs.compactIconTabs] are always icon-only.
  _TabLabelMode _labelMode(BuildContext context, double maxWidth) {
    final icons = widget.icons;
    if (icons == null || icons.isEmpty || widget.tabs.isEmpty) {
      return _TabLabelMode.iconAndLabel;
    }
    final n = widget.tabs.length;
    final compact = widget.compactIconTabs;
    final compactCount = compact.where((i) => i >= 0 && i < n).length;
    final flexCount = n - compactCount;
    if (flexCount == 0) {
      return _TabLabelMode.iconAndLabel;
    }
    final tt = context.tt;
    final fixedTotal = compactCount * tt.tabCompactWidth;
    final slotWidth = (maxWidth - fixedTotal) / flexCount;
    var widestLabel = 0.0;
    for (var i = 0; i < n; i++) {
      if (compact.contains(i)) {
        continue;
      }
      final width = _labelWidth(context, i);
      if (width > widestLabel) widestLabel = width;
    }
    if (_kTabIconSize + tt.iconTextGap + widestLabel <= slotWidth) {
      return _TabLabelMode.iconAndLabel;
    }
    return widestLabel <= slotWidth
        ? _TabLabelMode.labelOnly
        : _TabLabelMode.iconOnly;
  }

  double _textWidth(BuildContext context, String text, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  double _labelWidth(BuildContext context, int index) => _textWidth(
    context,
    widget.tabs[index],
    // Always the selected weight: switching tabs must not move the slots.
    TenturaText.tabLabel(context.tt.text),
  );

  double _countWidth(BuildContext context, int count) {
    final tt = context.tt;
    if (widget.countStyle == TenturaTabCountStyle.plainText) {
      return _textWidth(
        context,
        '$count',
        TenturaText.withTabular(TenturaText.bodySmall(tt.text)),
      );
    }
    return TenturaCountBadge.widthFor(context, count);
  }

  /// [withCounts], the inline counts.
  double _contentWidth(
    BuildContext context,
    int i,
    _TabLabelMode mode, {
    bool withCounts = true,
  }) {
    final tt = context.tt;
    final showIcon =
        mode != _TabLabelMode.labelOnly &&
        widget.icons != null &&
        i < widget.icons!.length;
    final showLabel = mode != _TabLabelMode.iconOnly;
    var width = 0.0;
    if (showIcon) width += _kTabIconSize + (showLabel ? tt.iconTextGap : 0);
    if (showLabel) width += _labelWidth(context, i);
    final badge = widget.badges != null && i < widget.badges!.length
        ? widget.badges![i]
        : null;
    final secondary =
        widget.secondaryBadges != null && i < widget.secondaryBadges!.length
        ? widget.secondaryBadges![i]
        : null;
    final hasPrimary = badge != null && badge > 0;
    final hasSecondary = secondary != null && secondary > 0;
    if (!withCounts &&
        widget.countStyle == TenturaTabCountStyle.badge &&
        (hasPrimary || hasSecondary)) {
      // A badge never moves the slots; see [_stackedBadgeTabs].
    } else if (hasPrimary || hasSecondary) {
      width += tt.iconTextGap;
      if (hasPrimary) width += _countWidth(context, badge);
      if (hasPrimary && hasSecondary) width += tt.tightGap;
      if (hasSecondary) width += _countWidth(context, secondary);
    } else if (widget.dots != null &&
        i < widget.dots!.length &&
        widget.dots![i]) {
      width += tt.tightGap + tt.unreadDotSize;
    }
    // Sub-pixel slack, so a label that fits is never ellipsised by rounding.
    return width.ceilToDouble() + 1;
  }

  /// Flex factors for the non-compact tabs (#930). Equal slots while every
  /// label fits one; otherwise the width is shared by label, so a long label
  /// stays whole and the shorter tabs give up what they do not use. In a row
  /// that shows counts every tab has room for one, whether it is there or
  /// not: a count never moves the tabs. Without that much width the counts stack
  /// above their labels, see [_stackedBadgeTabs].
  ({List<int>? flexes, bool wraps}) _tabLayout(
    BuildContext context,
    double maxWidth,
    _TabLabelMode mode,
  ) {
    if (!maxWidth.isFinite) return (flexes: null, wraps: false);
    final n = widget.tabs.length;
    final compact = widget.compactIconTabs;
    final flexIndices = [
      for (var i = 0; i < n; i++)
        if (!compact.contains(i)) i,
    ];
    if (flexIndices.isEmpty) return (flexes: null, wraps: false);
    final available =
        maxWidth -
        compact.where((i) => i >= 0 && i < n).length *
            context.tt.tabCompactWidth;
    final slot = available / flexIndices.length;
    var needed = {
      for (final i in flexIndices)
        i: _contentWidth(context, i, mode, withCounts: false),
    };
    var total = needed.values.fold<double>(0, (a, b) => a + b);
    if (widget.wrapTabs && total > available) {
      return (flexes: null, wraps: true);
    }
    if (widget.badges != null &&
        widget.countStyle == TenturaTabCountStyle.badge) {
      final place = context.tt.iconTextGap + _countWidth(context, 9);
      if (total + place * flexIndices.length <= available) {
        needed = needed.map((i, w) => MapEntry(i, w + place));
        total += place * flexIndices.length;
      }
    }
    if (needed.values.every((w) => w <= slot)) {
      return (flexes: null, wraps: false);
    }
    final share = total < available
        ? (available - total) / flexIndices.length
        : 0.0;
    return (
      flexes: List.generate(n, (i) {
        final width = needed[i];
        return width == null
            ? 0
            : ((width + share) * 100).round().clamp(1, 1 << 30);
      }),
      wraps: false,
    );
  }

  /// Tabs whose count does not fit beside the label in their slot. Stacking
  /// keeps the count in its own tab without covering text.
  Set<int> _stackedBadgeTabs(
    BuildContext context,
    double maxWidth,
    _TabLabelMode mode,
    List<int>? flexes,
  ) {
    if (!maxWidth.isFinite || widget.countStyle != TenturaTabCountStyle.badge) {
      return const {};
    }
    final n = widget.tabs.length;
    final compact = widget.compactIconTabs;
    final flexIndices = [
      for (var i = 0; i < n; i++)
        if (!compact.contains(i)) i,
    ];
    final available =
        maxWidth -
        compact.where((i) => i >= 0 && i < n).length *
            context.tt.tabCompactWidth;
    final total = flexIndices.fold<int>(0, (a, i) => a + (flexes?[i] ?? 1));
    return {
      for (final i in flexIndices)
        if (_contentWidth(context, i, mode) >
            available * (flexes?[i] ?? 1) / total)
          i,
    };
  }

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final disableMotion = MediaQuery.disableAnimationsOf(context);
    final staticOpacity = _shouldShowAttention && disableMotion
        ? _staticAttentionOpacity
        : 0.0;
    final hasIcons = widget.icons != null && widget.icons!.isNotEmpty;

    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: tt.divider)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final mode = hasIcons
              ? _labelMode(context, constraints.maxWidth)
              : _TabLabelMode.iconAndLabel;
          final (:flexes, :wraps) = _tabLayout(
            context,
            constraints.maxWidth,
            mode,
          );
          final stackedBadges = wraps
              ? const <int>{}
              : _stackedBadgeTabs(context, constraints.maxWidth, mode, flexes);

          Widget tab(int index) {
            final compact = widget.compactIconTabs.contains(index);
            final cell = _buildTabCell(
              context,
              index: index,
              showLabel: !compact && mode != _TabLabelMode.iconOnly,
              showIcon: compact || mode != _TabLabelMode.labelOnly,
              badgeOverlay: compact,
              stackBadge: wraps || stackedBadges.contains(index),
              staticAttentionOpacity: index == widget.attentionIndex
                  ? staticOpacity
                  : 0.0,
            );
            return compact
                ? SizedBox(width: tt.tabCompactWidth, child: cell)
                : cell;
          }

          if (wraps) {
            return Wrap(
              alignment: WrapAlignment.spaceEvenly,
              crossAxisAlignment: WrapCrossAlignment.end,
              children: [
                for (var i = 0; i < widget.tabs.length; i++)
                  ConstrainedBox(
                    constraints: const BoxConstraints(
                      minWidth: kMinInteractiveDimension,
                    ),
                    child: tab(i),
                  ),
              ],
            );
          }
          return Row(
            crossAxisAlignment: widget.wrapLabels || stackedBadges.isNotEmpty
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.center,
            children: [
              for (var i = 0; i < widget.tabs.length; i++)
                if (widget.compactIconTabs.contains(i))
                  tab(i)
                else
                  Expanded(flex: flexes?[i] ?? 1, child: tab(i)),
            ],
          );
        },
      ),
    );
  }

  Widget _buildTabCell(
    BuildContext context, {
    required int index,
    required bool showLabel,
    required bool badgeOverlay,
    required double staticAttentionOpacity,
    bool showIcon = true,
    bool stackBadge = false,
  }) {
    final badge = widget.badges != null && index < widget.badges!.length
        ? widget.badges![index]
        : null;
    final secondaryBadge =
        widget.secondaryBadges != null && index < widget.secondaryBadges!.length
        ? widget.secondaryBadges![index]
        : null;
    final icon =
        showIcon && widget.icons != null && index < widget.icons!.length
        ? widget.icons![index]
        : null;
    final dot =
        widget.dots != null &&
        index < widget.dots!.length &&
        widget.dots![index];

    final useAnimatedAttention =
        _shouldShowAttention &&
        index == widget.attentionIndex &&
        _attentionController != null;

    Widget cell({required double attentionOpacity}) => _TabCell(
      key: widget.tabIds != null && index < widget.tabIds!.length
          ? ValueKey<String>(widget.tabIds![index])
          : null,
      label: widget.tabs[index],
      icon: icon,
      showLabel: showLabel,
      wrapLabel: widget.wrapLabels,
      badgeOverlay: badgeOverlay,
      stackBadge: stackBadge,
      semanticsIdentifier:
          widget.tabIds != null && index < widget.tabIds!.length
          ? widget.tabIds![index]
          : null,
      selected: index == widget.selectedIndex,
      onTap: () => widget.onChanged(index),
      badge: badge,
      attentionBadge: widget.attentionBadgeTabs.contains(index),
      unreadBadge: widget.unreadBadgeTabs.contains(index),
      secondaryBadge: secondaryBadge,
      dot: dot,
      dotSemanticsLabel: widget.dotSemanticsLabel,
      attentionBackgroundOpacity: attentionOpacity,
      countStyle: widget.countStyle,
    );

    if (!useAnimatedAttention) {
      return cell(attentionOpacity: staticAttentionOpacity);
    }

    final controller = _attentionController!;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final opacity =
            _animatedAttentionOpacityMin +
            controller.value * _animatedAttentionOpacityRange;
        return cell(attentionOpacity: opacity);
      },
    );
  }
}

class _TabCell extends StatelessWidget {
  const _TabCell({
    required this.label,
    required this.semanticsIdentifier,
    required this.selected,
    required this.onTap,
    required this.showLabel,
    required this.wrapLabel,
    this.badgeOverlay = false,
    this.stackBadge = false,
    this.icon,
    this.badge,
    this.attentionBadge = false,
    this.unreadBadge = false,
    this.secondaryBadge,
    this.dot = false,
    this.dotSemanticsLabel,
    this.attentionBackgroundOpacity = 0.0,
    this.countStyle = TenturaTabCountStyle.badge,
    super.key,
  });

  final String label;
  final IconData? icon;
  final bool showLabel;
  final bool wrapLabel;
  final bool badgeOverlay;
  final bool stackBadge;
  final String? semanticsIdentifier;
  final bool selected;
  final VoidCallback onTap;
  final int? badge;
  final bool attentionBadge;
  final bool unreadBadge;
  final int? secondaryBadge;
  final bool dot;
  final String? dotSemanticsLabel;
  final double attentionBackgroundOpacity;
  final TenturaTabCountStyle countStyle;

  TenturaCountBadge _primaryCountBadge(int count) {
    if (attentionBadge) return TenturaCountBadge.attention(count: count);
    if (unreadBadge) return TenturaCountBadge.unread(count: count);
    return TenturaCountBadge.neutral(count: count);
  }

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final scheme = Theme.of(context).colorScheme;
    final color = selected ? scheme.primary : scheme.onSurfaceVariant;
    final hasPrimaryBadge = badge != null && badge! > 0;
    final hasSecondaryBadge = secondaryBadge != null && secondaryBadge! > 0;
    final hasAnyBadge = hasPrimaryBadge || hasSecondaryBadge;
    final showAttention = attentionBackgroundOpacity > 0;
    final iconOnly = icon != null && !showLabel;

    Widget? iconWidget;
    if (icon != null) {
      iconWidget = Icon(icon, size: _kTabIconSize, color: color);
      if (badgeOverlay && hasAnyBadge) {
        final countPill = hasPrimaryBadge
            ? _primaryCountBadge(badge!)
            : TenturaCountBadge.neutral(count: secondaryBadge!);
        iconWidget = Stack(
          clipBehavior: Clip.none,
          children: [
            iconWidget,
            Positioned(top: -6, right: -10, child: countPill),
          ],
        );
      }
    }

    final dotWidget = dot && !hasAnyBadge
        ? Padding(
            padding: EdgeInsets.only(left: tt.tightGap),
            child: Semantics(
              label: dotSemanticsLabel,
              child: const TenturaUnreadDot(
                key: ValueKey<String>('tentura-tab-dot'),
              ),
            ),
          )
        : null;

    final counts = <Widget>[
      if (!badgeOverlay && hasPrimaryBadge)
        if (countStyle == TenturaTabCountStyle.plainText)
          Text(
            '${badge!}',
            style: TenturaText.withTabular(TenturaText.bodySmall(color)),
          )
        else
          _primaryCountBadge(badge!),
      if (!badgeOverlay && hasSecondaryBadge)
        if (countStyle == TenturaTabCountStyle.plainText)
          Text(
            '${secondaryBadge!}',
            style: TenturaText.withTabular(TenturaText.bodySmall(tt.textMuted)),
          )
        else
          TenturaCountBadge.neutral(count: secondaryBadge!),
    ];

    const indicatorSpace = 6 + TenturaSpacing.tabIndicatorHeight;

    // Let the rendered label (or icon in compact mode) size the indicator.
    // Keep the indicator out of the Row's height so icons and counts align
    // with the label in both selected and inactive tabs.
    Widget withIndicator(Widget child) => selected
        ? Stack(
            clipBehavior: Clip.none,
            children: [
              child,
              Positioned(
                left: 0,
                right: 0,
                bottom: -indicatorSpace,
                height: TenturaSpacing.tabIndicatorHeight,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.primary,
                    borderRadius: TenturaRadii.tabIndicator,
                  ),
                ),
              ),
            ],
          )
        : child;

    final stackCounts = stackBadge && showLabel && counts.isNotEmpty;
    final tabLabel = withIndicator(
      Text(
        label,
        maxLines: wrapLabel ? null : 1,
        softWrap: wrapLabel,
        overflow: wrapLabel ? TextOverflow.clip : TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: TenturaText.tabLabel(color, selected: selected),
      ),
    );
    final labelContent = stackCounts
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Wrap(
                alignment: WrapAlignment.center,
                spacing: tt.tightGap,
                runSpacing: tt.tightGap,
                children: counts,
              ),
              SizedBox(height: tt.tightGap),
              tabLabel,
            ],
          )
        : tabLabel;

    Widget content = Padding(
      padding: const EdgeInsets.symmetric(vertical: indicatorSpace),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (iconWidget != null) ...[
            if (showLabel) iconWidget else withIndicator(iconWidget),
            if (showLabel) SizedBox(width: tt.iconTextGap),
          ],
          if (showLabel) Flexible(child: labelContent),
          // Inline counts sit right after their label, not at the slot edge.
          if (!stackCounts && counts.isNotEmpty) ...[
            SizedBox(width: tt.iconTextGap),
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: tt.tightGap,
              children: counts,
            ),
          ],
          ?dotWidget,
        ],
      ),
    );

    if (iconOnly) {
      content = Tooltip(message: label, child: content);
    }

    return Semantics(
      identifier: semanticsIdentifier,
      label: iconOnly ? label : null,
      button: true,
      selected: selected,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
        child: InkWell(
          onTap: onTap,
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              if (showAttention)
                Positioned.fill(
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: tt.rowGap,
                    ),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer.withValues(
                          alpha: attentionBackgroundOpacity,
                        ),
                        borderRadius: BorderRadius.circular(tt.buttonRadius),
                      ),
                    ),
                  ),
                ),
              content,
            ],
          ),
        ),
      ),
    );
  }
}
