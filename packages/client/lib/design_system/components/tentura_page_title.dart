import 'dart:math' as math;

import 'package:flutter/foundation.dart' show clampDouble;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../tentura_text.dart';
import '../tentura_tokens.dart';

/// The heading at the start of a page's scroll content.
///
/// TenturaSectionHeader uses an uppercase eyebrow. This heading keeps the
/// original title and uses the display scale.
class TenturaPageTitle extends StatelessWidget {
  const TenturaPageTitle({
    required this.title,
    this.subtitle,
    this.trailing,
    this.subtitleTrailing,
    this.reservedSubtitle,
    this.titleFocusNode,
    this.narrow = false,
    this.otherSubtitles = const [],
    super.key,
  }) : _inSliver = false;

  const TenturaPageTitle._sliver({
    required this.title,
    this.subtitle,
    this.trailing,
    this.subtitleTrailing,
    this.reservedSubtitle,
    this.titleFocusNode,
    super.key,
  }) : narrow = false,
       otherSubtitles = const [],
       _inSliver = true;

  static Widget sliver({
    required String title,
    String? subtitle,
    Widget? trailing,
    Widget? subtitleTrailing,
    String? reservedSubtitle,
    FocusNode? titleFocusNode,
    Key? key,
  }) => SliverToBoxAdapter(
    child: TenturaPageTitle._sliver(
      key: key,
      title: title,
      subtitle: subtitle,
      trailing: trailing,
      subtitleTrailing: subtitleTrailing,
      reservedSubtitle: reservedSubtitle,
      titleFocusNode: titleFocusNode,
    ),
  );

  final String title;
  final String? subtitle;
  final Widget? trailing;

  /// Laid out invisibly when [subtitle] is absent, so the summary line and
  /// [subtitleTrailing] wrap as they would with this text and content below
  /// the title (for example filter chips) does not jump.
  final String? reservedSubtitle;

  /// Texts that may take the place of [subtitle]: the summary keeps the height
  /// of the tallest.
  final List<String> otherSubtitles;

  /// Focuses the heading when the page has lost what was focused below it.
  final FocusNode? titleFocusNode;

  /// In a side pane: the heading takes the size it has in a toolbar, so that
  /// a long word does not break.
  final bool narrow;

  /// A control sharing the summary line when it fits, otherwise below it.
  final Widget? subtitleTrailing;

  /// Directly in a viewport, which repaints it on every scroll.
  final bool _inSliver;

  /// Reports when the initial heading leaves its vertical scroll viewport.
  /// The key measures the rendered height, including wrapping and text scale.
  static Widget watchScroll(
    BuildContext context, {
    required GlobalKey titleKey,
    required ValueChanged<bool> onScrolledOff,
    required Widget child,
  }) => NotificationListener<Notification>(
    onNotification: (notification) {
      final metrics = switch (notification) {
        ScrollNotification(depth: 0, :final metrics) => metrics,
        ScrollMetricsNotification(depth: 0, :final metrics) => metrics,
        _ => null,
      };
      if (metrics != null && metrics.axis == Axis.vertical) {
        final distance = metrics.pixels - metrics.minScrollExtent;
        void report() {
          if (!context.mounted) return;
          final heading = titleKey.currentContext?.findRenderObject();
          onScrolledOff(
            distance > 0 &&
                (heading is! RenderBox ||
                    (heading.hasSize && distance >= heading.size.height)),
          );
        }

        // ensureVisible and layout corrections may notify while another
        // render object is laying out. Measure the heading once layout ends.
        final binding = WidgetsBinding.instance;
        if (binding.schedulerPhase == SchedulerPhase.persistentCallbacks) {
          binding.addPostFrameCallback((_) => report());
        } else {
          report();
        }
      }
      return false;
    },
    child: child,
  );

  static Widget toolbarTitle(BuildContext context, String? title) {
    if (title == null) return const SizedBox.shrink();
    final style = TenturaText.titleLarge(
      Theme.of(context).colorScheme.onSurface,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final text = Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        );
        if (!constraints.hasBoundedWidth) return text;
        return FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: text,
        );
      },
    );
  }

  double _tallest(BuildContext context, TextStyle style, double maxWidth) {
    final painter = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.maybeLocaleOf(context),
    );
    var height = 0.0;
    for (final text in otherSubtitles) {
      painter
        ..text = TextSpan(
          text: text,
          style: DefaultTextStyle.of(context).style.merge(style),
        )
        ..layout(maxWidth: maxWidth);
      height = math.max(height, painter.height);
    }
    painter.dispose();
    return height;
  }

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final subtitle = this.subtitle;
    final trailing = this.trailing;
    final subtitleTrailing = this.subtitleTrailing;
    final text = subtitle ?? reservedSubtitle;
    final summaryStyle = TenturaText.bodySmall(
      Theme.of(context).colorScheme.onSurfaceVariant,
    );
    var summary = text == null
        ? null
        : Text(
                text,
                // A side pane is too narrow for one line.
                maxLines: subtitleTrailing == null && !narrow ? 1 : null,
                overflow: subtitleTrailing == null && !narrow
                    ? TextOverflow.ellipsis
                    : null,
                style: summaryStyle,
              )
              as Widget;
    if (subtitle == null && summary != null) {
      summary = Visibility(
        visible: false,
        maintainSize: true,
        maintainAnimation: true,
        maintainState: true,
        child: summary,
      );
    }
    if (otherSubtitles.isNotEmpty) {
      final shown = summary;
      summary = LayoutBuilder(
        builder: (context, constraints) => ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: _tallest(context, summaryStyle, constraints.maxWidth),
          ),
          child: shown,
        ),
      );
    }
    if (_inSliver && summary != null) {
      summary = _FadeAtViewportTop(child: summary);
    }
    final titleText = Text(
      title,
      style: narrow
          ? TenturaText.titleLarge(Theme.of(context).colorScheme.onSurface)
          : TenturaText.pageTitle(context),
    );
    final heading = Semantics(
      header: true,
      child: switch (titleFocusNode) {
        null => titleText,
        final focusNode => Focus(
          focusNode: focusNode,
          skipTraversal: true,
          child: titleText,
        ),
      },
    );
    return Padding(
      padding: EdgeInsets.symmetric(vertical: tt.rowGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (trailing == null)
            heading
          else
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: tt.iconTextGap,
                runSpacing: tt.tightGap,
                children: [heading, trailing],
              ),
            ),
          if (summary != null || subtitleTrailing != null) ...[
            SizedBox(height: tt.tightGap),
            if (subtitleTrailing == null)
              ?summary
            else if (summary == null)
              Align(
                alignment: narrow
                    ? AlignmentDirectional.centerStart
                    : AlignmentDirectional.centerEnd,
                child: subtitleTrailing,
              )
            else
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: tt.iconTextGap,
                  runSpacing: tt.tightGap,
                  children: [summary, subtitleTrailing],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// Fades its child out as the top edge of the scroll view cuts into it, so a
/// page that comes to rest there shows no slivers of a text line.
class _FadeAtViewportTop extends SingleChildRenderObjectWidget {
  const _FadeAtViewportTop({required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderFadeAtViewportTop();
}

class _RenderFadeAtViewportTop extends RenderProxyBox {
  /// Gone once half the height is cut off.
  static const _goneAt = 0.5;

  @override
  bool get alwaysNeedsCompositing => child != null;

  double get _opacity {
    final viewport = RenderAbstractViewport.maybeOf(this);
    if (viewport == null || size.isEmpty) return 1;
    final cut = -localToGlobal(Offset.zero, ancestor: viewport).dy;
    return clampDouble(1 - cut / (size.height * _goneAt), 0, 1);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final opacity = _opacity;
    if (opacity == 0) {
      layer = null;
    } else {
      layer = context.pushOpacity(
        offset,
        Color.getAlphaFromOpacity(opacity),
        super.paint,
        oldLayer: layer as OpacityLayer?,
      );
    }
  }
}
