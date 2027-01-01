import 'dart:math' as math;

import 'package:flutter/foundation.dart' show clampDouble;
import 'package:flutter/material.dart';

import '../tentura_responsive_scope.dart';
import '../tentura_spacing.dart';
import '../tentura_text.dart';
import '../tentura_tokens.dart';
import '../tentura_window_class.dart';
import 'tentura_count_badge.dart';
import 'tentura_filter_chip_row.dart';
import 'tentura_list_row.dart';
import 'tentura_page_title.dart';

/// A home list on a wide window: its filters in a column of their own, left of
/// the content (Requests, Posts, Activity, People).
///
/// The content stays in the middle of the available width and gives up some of
/// its own width when the gutter is too narrow for [pane].
/// It wants the whole width of the body, see [screenPadding].
/// [TenturaSupportingPaneLayout] keeps the wider column on the left and
/// [TenturaListDetailLayout] fills the window; neither centres the content.
class TenturaFilterPaneLayout extends StatefulWidget {
  const TenturaFilterPaneLayout({
    required this.pane,
    required this.content,
    super.key,
  });

  /// Null while there is no room for it ([fits]): the content then stands
  /// alone in its [TenturaContentColumn], with the filters above it.
  final Widget? pane;

  /// Keeps its state when the pane comes or goes with the window's width.
  final Widget content;

  /// Whether a screen body of [width], screen padding included, has room for
  /// both columns. Without it the filters stay above the content.
  static bool fits(BuildContext context, double width) =>
      context.windowClass == WindowClass.expanded &&
      _contentWidth(context, width) >= TenturaSpacing.filterPaneContentMinWidth;

  /// The sides of a screen body around this layout: none [besidePane], whose
  /// rows bring their own, so that the content can stay in the middle.
  static EdgeInsets screenPadding(
    BuildContext context, {
    required bool besidePane,
  }) => besidePane
      ? EdgeInsets.zero
      : EdgeInsets.symmetric(horizontal: context.tt.screenHPadding);

  /// The content is centred, so the pane, its gap and the little that keeps it
  /// off the edge cost the content the same on both sides.
  static double _contentWidth(BuildContext context, double width) {
    final tt = context.tt;
    return math.min(
      TenturaSpacing.requestsColumnMaxWidth,
      width - 2 * (tt.iconTextGap + _minPaneWidth(context) + tt.sectionGap),
    );
  }

  /// Enlarged text needs a wider pane.
  static double _minPaneWidth(BuildContext context) => math.max(
    TenturaSpacing.filterPaneMinWidth,
    MediaQuery.textScalerOf(context).scale(TenturaSpacing.filterPaneMinWidth),
  );

  @override
  State<TenturaFilterPaneLayout> createState() =>
      _TenturaFilterPaneLayoutState();
}

class _TenturaFilterPaneLayoutState extends State<TenturaFilterPaneLayout> {
  final _contentKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final content = KeyedSubtree(key: _contentKey, child: widget.content);
    final pane = widget.pane;
    if (pane == null) return TenturaContentColumn(child: content);
    return LayoutBuilder(
      builder: (context, constraints) {
        final contentWidth = TenturaFilterPaneLayout._contentWidth(
          context,
          constraints.maxWidth,
        );
        final gap = context.tt.sectionGap;
        final gutter = (constraints.maxWidth - contentWidth) / 2;
        final minWidth = TenturaFilterPaneLayout._minPaneWidth(context);
        final paneWidth = clampDouble(
          gutter - gap - context.tt.iconTextGap,
          minWidth,
          math.max(minWidth, TenturaSpacing.filterPaneWidth),
        );
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: math.max(0, gutter - gap - paneWidth)),
            SizedBox(width: paneWidth, child: pane),
            SizedBox(width: gap),
            SizedBox(width: contentWidth, child: content),
          ],
        );
      },
    );
  }
}

/// Filters of one [TenturaFilterPane], under a [label] when there are several
/// kinds of them.
typedef TenturaFilterPaneGroup<T> = ({
  String? label,
  List<TenturaFilterChipItem<T>> items,
});

/// The filters beside the content: the page title and summary, then each
/// filter as a row, nothing behind a menu. Narrower windows show the same
/// filters as a [TenturaFilterChipRow] or tabs above the content.
class TenturaFilterPane<T extends Object> extends StatelessWidget {
  const TenturaFilterPane({
    required this.title,
    required this.groups,
    required this.selected,
    required this.onSelected,
    this.subtitle,
    this.reservedSubtitle,
    this.otherSubtitles = const [],
    this.subtitleTrailing,
    this.titleFocusNode,
    this.header,
    this.footer,
    this.itemKey,
    this.panePageTitle = false,
    super.key,
  });

  final String title;

  /// What the chosen filter shows. When it differs from filter to filter,
  /// [otherSubtitles] keeps the rows under it in place.
  final String? subtitle;

  /// The texts [subtitle] may change to.
  final List<String> otherSubtitles;

  /// Keeps the place of [subtitle] until it is known.
  final String? reservedSubtitle;
  final Widget? subtitleTrailing;
  final FocusNode? titleFocusNode;

  /// Between the title and the filters, e.g. a search field.
  final Widget? header;

  /// Under the filters: sorting, or an action on the whole list. It brings its
  /// own side padding.
  final Widget? footer;

  final List<TenturaFilterPaneGroup<T>> groups;

  /// Null when none of the filters describes what is shown.
  final T? selected;
  final ValueChanged<T> onSelected;
  final Key Function(T value)? itemKey;

  /// When true the pane heading uses [TenturaText.pageTitle] like the compact
  /// content column, not the smaller toolbar title.
  final bool panePageTitle;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final inset = EdgeInsets.symmetric(horizontal: tt.screenHPadding);
    return SingleChildScrollView(
      primary: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: inset,
            child: TenturaPageTitle(
              title: title,
              titleFocusNode: titleFocusNode,
              subtitle: subtitle,
              reservedSubtitle: reservedSubtitle,
              otherSubtitles: otherSubtitles,
              narrow: !panePageTitle,
              subtitleTrailing: subtitleTrailing,
            ),
          ),
          if (header case final header?)
            Padding(
              padding: EdgeInsets.only(bottom: tt.rowGap),
              child: header,
            ),
          for (final group in groups)
            TenturaFilterPaneRows(
              group: group,
              selected: selected,
              onSelected: onSelected,
              itemKey: itemKey,
            ),
          if (footer case final footer?) ...[
            SizedBox(height: tt.sectionGap),
            footer,
          ],
          SizedBox(height: tt.rowGap),
        ],
      ),
    );
  }
}

/// One [group] of filters as rows, for the filters of the pane itself and for
/// those a single filter adds under them ([TenturaFilterPane.footer]).
class TenturaFilterPaneRows<T extends Object> extends StatelessWidget {
  const TenturaFilterPaneRows({
    required this.group,
    required this.selected,
    required this.onSelected,
    this.itemKey,
    super.key,
  });

  final TenturaFilterPaneGroup<T> group;
  final T? selected;
  final ValueChanged<T> onSelected;
  final Key Function(T value)? itemKey;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final (:label, :items) = group;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (label != null)
          Padding(
            padding: EdgeInsets.fromLTRB(
              tt.screenHPadding,
              tt.rowGap,
              tt.screenHPadding,
              tt.tightGap,
            ),
            child: Text(label, style: TenturaText.labelLarge(tt.text)),
          ),
        for (final item in items)
          TenturaListRow(
            key: itemKey?.call(item.value),
            title: Text(item.label),
            inset: TenturaListRowInset.filterPane,
            trailing: item.count <= 0
                ? null
                : TenturaCountBadge.neutral(count: item.count),
            selected: selected == item.value,
            onTap: () => onSelected(item.value),
          ),
      ],
    );
  }
}
