import 'package:flutter/material.dart';

import '../tentura_spacing.dart';
import '../tentura_tokens.dart';
import 'tentura_vertical_hairline.dart';

/// A full-width header above primary and supporting content in one scroll.
/// The Post room uses [TenturaSupportingPaneLayout.independent] to keep its
/// interactive chat viewport independent from the details panel; the composers
/// use it so the settings stay in view beside a long text.
class TenturaSupportingPaneLayout extends StatelessWidget {
  const TenturaSupportingPaneLayout({
    required this.primarySlivers,
    required this.supportingSlivers,
    this.header,
    this.onRefresh,
    this.wrapPrimaryScroll,
    super.key,
  }) : _independent = false;

  const TenturaSupportingPaneLayout.independent({
    required this.primarySlivers,
    required this.supportingSlivers,
    super.key,
  }) : _independent = true,
       header = null,
       onRefresh = null,
       wrapPrimaryScroll = null;

  static const primaryKey = Key('tentura-supporting-layout-primary');
  static const supportingKey = Key('tentura-supporting-layout-supporting');

  final Widget? header;
  final List<Widget> primarySlivers;
  final List<Widget> supportingSlivers;
  final Future<void> Function()? onRefresh;
  final Widget Function(Widget)? wrapPrimaryScroll;
  final bool _independent;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        if (_independent && tenturaSupportingPanesFit(tt, width)) {
          return _independentPanes(tt);
        }
        final split = !_independent && _sharedPanesFit(context, width);
        final maxWidth = tt.contentMaxWidth ?? width;
        final scroll = CustomScrollView(
          key: primaryKey,
          physics: onRefresh == null
              ? null
              : const AlwaysScrollableScrollPhysics(),
          slivers: [
            ?header,
            if (split)
              _columns(context, constraints.constrainWidth(maxWidth))
            else ...[
              ...primarySlivers,
              ...supportingSlivers,
            ],
          ],
        );
        final watchedScroll = wrapPrimaryScroll?.call(scroll) ?? scroll;
        final refresh = onRefresh;
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: refresh == null
                ? watchedScroll
                : RefreshIndicator.adaptive(
                    onRefresh: refresh,
                    child: watchedScroll,
                  ),
          ),
        );
      },
    );
  }

  Widget _columns(BuildContext context, double width) {
    final gap = context.tt.sectionGap;
    const minSupporting = TenturaSpacing.sharedSupportingMinWidth;
    final supporting = SliverMainAxisGroup(slivers: supportingSlivers);
    final columns = [
      SliverCrossAxisExpanded(
        flex: 2,
        sliver: SliverMainAxisGroup(slivers: primarySlivers),
      ),
      SliverConstrainedCrossAxis(
        maxExtent: gap,
        sliver: const SliverToBoxAdapter(child: SizedBox.shrink()),
      ),
      if ((width - gap) / 3 < minSupporting)
        SliverConstrainedCrossAxis(maxExtent: minSupporting, sliver: supporting)
      else
        SliverCrossAxisExpanded(flex: 1, sliver: supporting),
    ];
    return SliverCrossAxisGroup(
      slivers: Directionality.of(context) == TextDirection.ltr
          ? columns
          : columns.reversed.toList(),
    );
  }

  Widget _independentPanes(TenturaTokens tt) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      // [TenturaSupportingPaneScope] has already widened the column to both
      // panes, so the top bar above shares these edges.
      constraints: BoxConstraints(
        maxWidth: tt.contentMaxWidth ?? double.infinity,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: CustomScrollView(key: primaryKey, slivers: primarySlivers),
          ),
          SizedBox(width: tt.sectionGap),
          const TenturaVerticalHairline(),
          SizedBox(width: tt.sectionGap),
          SizedBox(
            width: TenturaSpacing.supportingPaneWidth,
            child: CustomScrollView(
              key: supportingKey,
              slivers: supportingSlivers,
            ),
          ),
        ],
      ),
    ),
  );
}

/// Whether [width] holds a primary pane of at least
/// [TenturaSpacing.supportingPrimaryMinWidth] beside the supporting pane.
bool tenturaSupportingPanesFit(TenturaTokens tt, double width) =>
    width >=
    TenturaSpacing.supportingPrimaryMinWidth +
        TenturaSpacing.supportingPaneWidth +
        tt.sectionGap * 2;

/// Width of a supporting pane with a form in [width] that
/// [tenturaSupportingPanesFit]: what the primary pane can spare, up to
/// [TenturaSpacing.formPaneMaxWidth].
double tenturaFormPaneWidth(TenturaTokens tt, double width) =>
    (width - TenturaSpacing.supportingPrimaryMinWidth - tt.sectionGap * 2)
        .clamp(
          TenturaSpacing.supportingPaneWidth,
          TenturaSpacing.formPaneMaxWidth,
        );

// Measure the available pane before applying the content cap. Large text
// needs more room for both columns, even on an expanded window.
bool _sharedPanesFit(BuildContext context, double width) {
  final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
  return width >=
      (TenturaSpacing.sharedSupportingMinWidth * 3 + context.tt.sectionGap) *
          scale;
}

/// Sets the same content cap for the split body and its app bar.
class TenturaSupportingPaneScope extends StatefulWidget {
  const TenturaSupportingPaneScope({
    required this.builder,
    this.splitContentMaxWidth = TenturaSpacing.otherProfileContentMaxWidth,
    super.key,
  }) : _independent = false;

  /// Without [splitContentMaxWidth] the supporting pane is added to the
  /// ordinary content column.
  const TenturaSupportingPaneScope.independent({
    required this.builder,
    this.splitContentMaxWidth,
    super.key,
  }) : _independent = true;

  final WidgetBuilder builder;
  final double? splitContentMaxWidth;
  final bool _independent;

  @override
  State<TenturaSupportingPaneScope> createState() =>
      _TenturaSupportingPaneScopeState();
}

class _TenturaSupportingPaneScopeState
    extends State<TenturaSupportingPaneScope> {
  ThemeData? _wideTheme;

  // Reuse the theme across rebuilds so scroll positions are not replaced.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateTheme();
  }

  @override
  void didUpdateWidget(TenturaSupportingPaneScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.splitContentMaxWidth != oldWidget.splitContentMaxWidth) {
      _updateTheme();
    }
  }

  void _updateTheme() {
    final tt = context.tt;
    final primary = tt.contentMaxWidth;
    final width =
        widget.splitContentMaxWidth ??
        (primary == null
            ? null
            : primary + TenturaSpacing.supportingPaneWidth + tt.sectionGap * 2);
    if (width == null) {
      _wideTheme = null;
      return;
    }
    final theme = Theme.of(context);
    _wideTheme = theme.copyWith(
      extensions: [
        tt.copyWith(contentMaxWidth: width, refreshContentMaxWidth: true),
        ...theme.extensions.values.where((e) => e is! TenturaTokens),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final theme = _wideTheme;
      final width = constraints.maxWidth;
      final split = widget._independent
          ? tenturaSupportingPanesFit(context.tt, width)
          : _sharedPanesFit(context, width);
      if (theme == null || !split) return widget.builder(context);
      return Theme(
        data: theme,
        child: Builder(builder: widget.builder),
      );
    },
  );
}
