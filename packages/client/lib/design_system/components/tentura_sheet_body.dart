import 'package:flutter/material.dart';

import '../tentura_tokens.dart';

enum TenturaSheetFooterMode { pinned, scrolling }

/// Lays out the header, scrollable content and footer above the keyboard.
///
/// The adaptive sheet route supplies the safe area and height cap.
/// `UnfocusSheetBody` handles focus dismissal and can wrap this layout.
class TenturaSheetBody extends StatelessWidget {
  const TenturaSheetBody({
    required Widget child,
    this.header,
    this.footer,
    this.footerMode = TenturaSheetFooterMode.pinned,
    this.padding,
    super.key,
  }) : _content = child,
       _scrollViewBuilder = null;

  /// `scrollViewBuilder` inserts the supplied sliver into its CustomScrollView.
  /// That sliver includes the content padding and any scrolling footer.
  const TenturaSheetBody.sliver({
    required Widget sliver,
    required CustomScrollView Function(Widget sliver) this._scrollViewBuilder,
    this.header,
    this.footer,
    this.footerMode = TenturaSheetFooterMode.pinned,
    this.padding,
    super.key,
  }) : _content = sliver;

  final Widget? header;
  final Widget? footer;
  final TenturaSheetFooterMode footerMode;
  final EdgeInsetsGeometry? padding;
  final Widget _content;
  final CustomScrollView Function(Widget sliver)? _scrollViewBuilder;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final insets =
        padding ??
        EdgeInsetsDirectional.fromSTEB(
          tt.screenHPadding,
          0,
          tt.screenHPadding,
          tt.rowGap,
        );
    final scrollingFooter = footerMode == TenturaSheetFooterMode.scrolling
        ? footer
        : null;
    final pinnedFooter = footerMode == TenturaSheetFooterMode.pinned
        ? footer
        : null;

    final buildScrollView = _scrollViewBuilder;
    final content = buildScrollView == null
        ? SliverToBoxAdapter(child: _content)
        : _content;
    final sliver = SliverPadding(
      padding: insets,
      sliver: scrollingFooter == null
          ? content
          : SliverMainAxisGroup(
              slivers: [
                content,
                SliverToBoxAdapter(child: scrollingFooter),
              ],
            ),
    );
    final scrollView =
        buildScrollView?.call(sliver) ??
        CustomScrollView(shrinkWrap: true, slivers: [sliver]);

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?header,
          Flexible(child: scrollView),
          ?pinnedFooter,
        ],
      ),
    );
  }
}
