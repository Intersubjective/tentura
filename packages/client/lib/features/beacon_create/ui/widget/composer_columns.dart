import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

/// Decides whether a Post or Request composer has room for its settings beside
/// the text, and widens the column and the app bar over it when it does.
class ComposerColumns extends StatelessWidget {
  const ComposerColumns({
    required this.twoColumns,
    required this.builder,
    super.key,
  });

  /// False on a step with one column of its own (the recipients).
  final bool twoColumns;

  final Widget Function(BuildContext context, {required bool split}) builder;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final tt = context.tt;
      final split =
          twoColumns && tenturaSupportingPanesFit(tt, constraints.maxWidth);
      return TenturaSupportingPaneScope.independent(
        // The same scope on both steps keeps the form mounted between them.
        splitContentMaxWidth: twoColumns
            ? TenturaSpacing.composerContentMaxWidth
            : tt.contentMaxWidth,
        builder: (context) => builder(context, split: split),
      );
    },
  );
}

/// The composer's body inside [ComposerColumns]: what is written, then its
/// settings under it or, when [split], beside it.
class ComposerPanes extends StatelessWidget {
  const ComposerPanes({
    required this.split,
    required this.primary,
    required this.supporting,
    super.key,
  });

  final bool split;
  final List<Widget> primary;
  final List<Widget> supporting;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    Widget pane(
      List<Widget> children, {
      bool start = true,
      bool end = true,
      bool top = true,
      bool bottom = true,
    }) => SliverPadding(
      padding: EdgeInsetsDirectional.only(
        start: start ? tt.screenHPadding : 0,
        end: end ? tt.screenHPadding : 0,
        top: top ? tt.rowGap : 0,
        bottom: bottom ? tt.rowGap : 0,
      ),
      // Not a lazy list: a field scrolled out of view keeps its focus.
      sliver: SliverToBoxAdapter(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
    return TenturaSupportingPaneLayout.independent(
      primarySlivers: [pane(primary, end: !split, bottom: split)],
      supportingSlivers: [pane(supporting, start: !split, top: split)],
    );
  }
}
