import 'package:flutter/material.dart';
import 'package:readmore/readmore.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/room_message_mention_span.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_trailing_meta_layout.dart';
import 'package:tentura/ui/widget/tentura_selection_area.dart';

/// Message body with trailing inline metadata (timestamp) on the last line.
///
/// The whole body is shown unless [maxLines] folds it. With a [foldControl]
/// the control follows the text and the meta goes under it.
class RoomMessageTextBody extends StatelessWidget {
  const RoomMessageTextBody({
    required this.display,
    required this.dateLine,
    required this.bodyStyle,
    required this.metaStyle,
    required this.metrics,
    this.mentionAnnotations,
    this.explicitSpans = const [],
    this.explicitMentionStyle,
    this.textAlign = TextAlign.start,
    this.trailingGlyph,
    this.dateLineWidget,
    this.maxLines,
    this.foldControl,
    super.key,
  });

  final String display;
  final String dateLine;
  final TextStyle bodyStyle;
  final TextStyle metaStyle;
  final TrailingMetaMetrics metrics;
  final List<Annotation>? mentionAnnotations;
  final List<RoomMessageMentionSpan> explicitSpans;
  final TextStyle? Function(String userId)? explicitMentionStyle;
  final TextAlign textAlign;
  final Widget? trailingGlyph;

  /// Replaces the plain [dateLine] text when the line needs a richer widget
  /// (e.g. a tooltip on the edited suffix); [dateLine] still drives layout.
  final Widget? dateLineWidget;

  final int? maxLines;
  final Widget? foldControl;

  @override
  Widget build(BuildContext context) {
    final textDirection = Directionality.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final locale = Localizations.maybeLocaleOf(context);

    final body = buildRoomMessageBodySpanWithExplicitMentions(
      data: display,
      textStyle: bodyStyle,
      plainTextAnnotations: mentionAnnotations,
      explicitSpans: explicitSpans,
      explicitMentionStyle: explicitMentionStyle ?? (_) => bodyStyle,
    );
    final glyph = trailingGlyph;
    final date = dateLineWidget ?? Text(dateLine, style: metaStyle);
    final meta = glyph == null
        ? date
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              date,
              SizedBox(width: context.tt.tightGap),
              glyph,
            ],
          );

    Widget paragraph(InlineSpan span) => TenturaSelectionArea(
      child: Text.rich(
        span,
        style: bodyStyle,
        textAlign: textAlign,
        textDirection: textDirection,
        textScaler: textScaler,
        locale: locale,
        maxLines: maxLines,
        overflow: maxLines == null ? null : TextOverflow.ellipsis,
      ),
    );

    final control = foldControl;
    if (control != null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          paragraph(body),
          control,
          Align(alignment: AlignmentDirectional.centerEnd, child: meta),
        ],
      );
    }

    if (dateLine.isEmpty && dateLineWidget == null && glyph == null) {
      return paragraph(body);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: body,
          textAlign: textAlign,
          textDirection: textDirection,
          textScaler: textScaler,
          locale: locale,
        )..layout(maxWidth: constraints.maxWidth);
        final lastLine = painter.computeLineMetrics().lastOrNull;
        painter.dispose();
        final fitsInline =
            lastLine != null &&
            lastLine.width + metrics.reserveWidth <= constraints.maxWidth &&
            metrics.reserveHeight <= lastLine.height;

        return SizedBox(
          width: constraints.maxWidth,
          child: fitsInline
              ? Stack(
                  fit: StackFit.passthrough,
                  children: [
                    paragraph(body),
                    PositionedDirectional(end: 0, bottom: 0, child: meta),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    paragraph(body),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: meta,
                    ),
                  ],
                ),
        );
      },
    );
  }
}
