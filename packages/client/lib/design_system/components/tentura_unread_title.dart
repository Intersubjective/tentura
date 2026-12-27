import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../tentura_tokens.dart';
import 'tentura_unread_dot.dart';

/// A title with the [TenturaUnreadDot] right after the text of its first line:
/// the one place where rows and cards say that something in them is unread.
///
/// The dot's place is kept while there is none, so that reading does not wrap
/// the title anew; beside a menu it is the empty edge of the menu's target. The title stays one [Text], found and spoken as before.
/// [TenturaUnreadDot] alone has no place of its own; [TenturaListRow] and the
/// cards take this as their title.
class TenturaUnreadTitle extends StatelessWidget {
  const TenturaUnreadTitle({
    required this.title,
    required this.unread,
    this.dotKey,
    this.dotLabel,
    this.menuReserve = 0,
    super.key,
  });

  final Text title;

  /// Null for a title that never has the mark: no place is kept for it.
  final bool? unread;
  final Key? dotKey;

  /// Spoken for the dot, where the row does not say it itself.
  final String? dotLabel;

  /// Width at the end of the first line that belongs to a control lying over
  /// the title's box (a card's menu); the next lines run under it. Only for a
  /// plain [Text], not [Text.rich].
  final double menuReserve;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final tt = context.tt;
      // A menu's icon stands in the middle of its 48 px target: the dot fits
      // between them, and a narrow card's title loses no width to it.
      final slot = unread == null || menuReserve > 0
          ? 0.0
          : tt.iconTextGap + tt.unreadDotSize;
      final style = DefaultTextStyle.of(context).style.merge(title.style);
      final painter =
          TextPainter(
            text: TextSpan(
              text: title.data,
              style: style,
              children: [?title.textSpan],
            ),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            locale: Localizations.maybeLocaleOf(context),
          )..layout(
            maxWidth: math.max(0, constraints.maxWidth - slot - menuReserve),
          );
      final firstLine = painter.computeLineMetrics().firstOrNull;
      final firstLineEnd = painter
          .getLineBoundary(const TextPosition(offset: 0))
          .end;
      painter.dispose();

      final Widget text = menuReserve > 0
          ? _besideMenu(firstLineEnd)
          : Padding(
              padding: EdgeInsetsDirectional.only(end: slot),
              child: title,
            );
      if (!(unread ?? false) || firstLine == null) return text;
      return Stack(
        clipBehavior: Clip.none,
        children: [
          text,
          PositionedDirectional(
            start: firstLine.width + tt.iconTextGap,
            top: (firstLine.height - tt.unreadDotSize) / 2,
            child: Semantics(
              key: dotKey,
              label: dotLabel,
              container: dotLabel != null,
              child: const TenturaUnreadDot(),
            ),
          ),
        ],
      );
    },
  );

  /// The space at the end of the first line is widened by [menuReserve], so the
  /// next word wraps as if the line were that much shorter; a plain [Text] can
  /// only be narrowed as a whole.
  Widget _besideMenu(int firstLineEnd) {
    final data = title.data!;
    final firstLine = data.substring(0, firstLineEnd).characters;
    if (firstLineEnd >= data.length || firstLine.isEmpty) return title;
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: firstLine.skipLast(1).string),
          TextSpan(
            text: firstLine.last,
            style: (title.style ?? const TextStyle()).copyWith(
              letterSpacing: menuReserve,
            ),
          ),
          TextSpan(text: data.substring(firstLineEnd)),
        ],
      ),
      style: title.style,
      maxLines: title.maxLines,
      overflow: title.overflow,
    );
  }
}
