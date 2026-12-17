import 'package:flutter/material.dart';

import '../tentura_tokens.dart';
import 'tentura_count_badge.dart';

class TenturaPrimaryTabBar extends StatelessWidget
    implements PreferredSizeWidget {
  const TenturaPrimaryTabBar({
    required this.tabs,
    this.counts,
    this.controller,
    this.isScrollable = true,
    this.labelPadding,
    super.key,
  }) : assert(
         counts == null || counts.length == tabs.length,
         'Provide one count slot per tab.',
       );

  final List<Widget> tabs;

  /// Optional neutral counts by tab index. Null or nonpositive counts are hidden.
  final List<int?>? counts;
  final TabController? controller;
  final bool isScrollable;
  final EdgeInsetsGeometry? labelPadding;

  @override
  Size get preferredSize => const Size.fromHeight(kTextTabBarHeight);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // Tab-root bars render on surface (see [TenturaTopBarTone.primary]):
    // brand marks the selection, muted ink the rest.
    final selected = scheme.primary;
    final unselected = scheme.onSurfaceVariant;

    return TabBar(
      controller: controller,
      automaticIndicatorColorAdjustment: false,
      tabAlignment: isScrollable ? TabAlignment.start : TabAlignment.fill,
      isScrollable: isScrollable,
      labelPadding:
          labelPadding ?? EdgeInsets.symmetric(horizontal: context.tt.rowGap),
      labelColor: selected,
      unselectedLabelColor: unselected,
      indicatorColor: selected,
      dividerColor: Colors.transparent,
      indicatorSize: TabBarIndicatorSize.label,
      labelStyle: theme.textTheme.labelLarge?.copyWith(
        fontWeight: FontWeight.w600,
        color: selected,
      ),
      unselectedLabelStyle: theme.textTheme.labelLarge?.copyWith(
        fontWeight: FontWeight.w500,
        color: unselected,
      ),
      tabs: [
        for (final (index, tab) in tabs.indexed)
          if (counts?[index] case final count? when count > 0)
            _countedTab(context, tab, count)
          else
            tab,
      ],
    );
  }

  Widget _countedTab(BuildContext context, Widget tab, int count) {
    Widget labelWithCount(Widget? label) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (label != null) ...[
          Flexible(child: label),
          SizedBox(width: context.tt.tightGap),
        ],
        TenturaCountBadge.neutral(count: count),
      ],
    );

    return switch (tab) {
      Tab(
        :final text,
        :final child,
        :final icon,
        :final iconMargin,
        :final height,
      ) =>
        Tab(
          key: tab.key,
          icon: icon,
          iconMargin: iconMargin,
          height: height,
          child: labelWithCount(
            child ??
                (text == null
                    ? null
                    : Text(text, softWrap: false, overflow: TextOverflow.fade)),
          ),
        ),
      _ => Tab(child: labelWithCount(tab)),
    };
  }
}
