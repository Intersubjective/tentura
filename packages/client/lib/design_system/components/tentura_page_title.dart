import 'package:flutter/material.dart';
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
    this.reserveSubtitleLine = false,
    super.key,
  });

  static Widget sliver({
    required String title,
    String? subtitle,
    Widget? trailing,
    Widget? subtitleTrailing,
    bool reserveSubtitleLine = false,
    Key? key,
  }) => SliverToBoxAdapter(
    child: TenturaPageTitle(
      key: key,
      title: title,
      subtitle: subtitle,
      trailing: trailing,
      subtitleTrailing: subtitleTrailing,
      reserveSubtitleLine: reserveSubtitleLine,
    ),
  );

  final String title;
  final String? subtitle;
  final Widget? trailing;

  /// Keeps one subtitle line of vertical space when [subtitle] is absent so
  /// content below the title (for example filter chips) does not jump.
  final bool reserveSubtitleLine;

  /// A control sharing the summary line when it fits, otherwise below it.
  final Widget? subtitleTrailing;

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

  static Widget toolbarTitle(BuildContext context, String? title) =>
      title == null
      ? const SizedBox.shrink()
      : Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TenturaText.titleLarge(
            Theme.of(context).colorScheme.onSurface,
          ),
        );

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final subtitle = this.subtitle;
    final trailing = this.trailing;
    final subtitleTrailing = this.subtitleTrailing;
    final subtitleStyle = TenturaText.bodySmall(
      Theme.of(context).colorScheme.onSurfaceVariant,
    );
    final summary = subtitle == null
        ? null
        : Text(
            subtitle,
            maxLines: subtitleTrailing == null ? 1 : null,
            overflow: subtitleTrailing == null ? TextOverflow.ellipsis : null,
            style: subtitleStyle,
          );
    final Widget? reservedSubtitleLine = reserveSubtitleLine && summary == null
        ? SizedBox(
            height:
                (subtitleStyle.height ?? 1) * (subtitleStyle.fontSize ?? 14),
          )
        : null;
    final subtitleLine = summary ?? reservedSubtitleLine;
    final heading = Semantics(
      header: true,
      child: Text(title, style: TenturaText.pageTitle(context)),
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
          if (summary != null ||
              reservedSubtitleLine != null ||
              subtitleTrailing != null) ...[
            SizedBox(height: tt.tightGap),
            if (subtitleTrailing == null)
              ?subtitleLine
            else if (subtitleLine == null)
              Align(
                alignment: AlignmentDirectional.centerEnd,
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
                  children: [subtitleLine, subtitleTrailing],
                ),
              ),
          ],
        ],
      ),
    );
  }
}
