import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../tentura_text.dart';
import '../tentura_tokens.dart';
import 'tentura_top_bar_control.dart';

/// A title followed by a filter and an optional trailing control. The trailing
/// control collapses first. The filter keeps its label if it fits beside the
/// shortened title. Collapsed labels remain available in tooltips.
class TenturaTitleFilterControls extends StatelessWidget {
  const TenturaTitleFilterControls({
    required this.title,
    this.showTitle = true,
    required this.filterLabel,
    required this.filterTooltip,
    required this.onFilterPressed,
    this.trailingControl,
    super.key,
  });

  final String title;

  /// Hide the title while its page heading is visible. Keep the same width
  /// budget for control labels across the title handoff.
  final bool showTitle;
  final String filterLabel;
  final String filterTooltip;
  final VoidCallback onFilterPressed;
  final ({String label, Widget Function(bool collapsed) builder})?
  trailingControl;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final tt = context.tt;
      final titleStyle = TenturaText.titleLarge(
        Theme.of(context).colorScheme.onSurface,
      );
      final titleWidth = TenturaTopBarControl.textWidth(
        context,
        title,
        titleStyle,
      );
      final iconWidth = TenturaTopBarControl.collapsedWidth(context);
      final filterWidth = math.max(
        iconWidth,
        TenturaTopBarControl.expandedWidth(context, filterLabel),
      );
      final trailing = trailingControl;
      final trailingWidth = trailing == null
          ? 0.0
          : TenturaTopBarControl.expandedWidth(context, trailing.label);
      final contentWidth = constraints.maxWidth - tt.iconTextGap;
      final collapseTrailing =
          trailing != null &&
          titleWidth + filterWidth + trailingWidth > contentWidth;
      // Allow the title to give up half its width to keep the filter readable.
      final collapseFilter =
          titleWidth / 2 +
              filterWidth +
              (collapseTrailing ? iconWidth : trailingWidth) >
          contentWidth;
      final filter = TenturaTopBarControl(
        label: filterLabel,
        icon: Icons.filter_list,
        trailingIcon: Icons.arrow_drop_down,
        tooltip: filterTooltip,
        collapsed: collapseFilter,
        onPressed: onFilterPressed,
      );
      return Row(
        children: [
          Expanded(
            child: Row(
              children: [
                if (showTitle) ...[
                  Flexible(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: titleStyle,
                    ),
                  ),
                  SizedBox(width: tt.iconTextGap),
                ],
                if (collapseFilter)
                  Flexible(child: filter)
                else
                  SizedBox(width: filterWidth, child: filter),
              ],
            ),
          ),
          if (trailing != null) trailing.builder(collapseTrailing),
        ],
      );
    },
  );
}
