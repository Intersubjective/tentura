import 'package:flutter/material.dart';

import '../tentura_spacing.dart';
import '../tentura_text.dart';
import '../tentura_tokens.dart';

/// Horizontal alignment of a row relative to its parent.
enum TenturaListRowInset {
  none,
  screen,
  indented,

  /// Content inset for rows whose ink fills a section card to its edges.
  card,

  /// A filter beside the content: the text starts under the page title, and
  /// the narrow pane gives a long label what it can at the end.
  filterPane,

  /// Keeps the Material 3 list alignment on existing lists.
  material,
}

/// A person or other list entry with independently optional content slots.
/// `TenturaMenuTile` is for navigation menus with a fixed icon and text
/// hierarchy, while this row accepts avatars and supporting content.
class TenturaListRow extends StatelessWidget {
  const TenturaListRow({
    required this.title,
    this.leading,
    this.subtitle,
    this.supporting,
    this.trailing,
    this.onTap,
    this.focusNode,
    this.selected = false,
    this.semanticsLabel,
    this.inset = TenturaListRowInset.screen,
    this.verticalPadding,
    this.minHeight,
    this.crossAxisAlignment = CrossAxisAlignment.center,
    super.key,
  }) : _person = false;

  /// A regular person entry. Pass a medium avatar (presence and self-aware
  /// variants are supported) and let the name inherit the title style.
  const TenturaListRow.person({
    required Widget this.leading,
    required this.title,
    this.subtitle,
    this.supporting,
    this.trailing,
    this.onTap,
    this.focusNode,
    this.selected = false,
    this.semanticsLabel,
    this.inset = TenturaListRowInset.screen,
    this.verticalPadding,
    this.minHeight,
    this.crossAxisAlignment = CrossAxisAlignment.center,
    super.key,
  }) : _person = true;

  final bool _person;

  final Widget title;
  final Widget? leading;
  final Widget? subtitle;
  final Widget? supporting;
  final Widget? trailing;
  final VoidCallback? onTap;

  /// Focus of the row itself, which needs [onTap].
  final FocusNode? focusNode;
  final bool selected;

  /// Replaces the spoken content of the row while leaving trailing controls
  /// individually accessible.
  final String? semanticsLabel;
  final TenturaListRowInset inset;
  final double? verticalPadding;
  final double? minHeight;

  /// Aligns the leading and trailing slots with multi-line content.
  final CrossAxisAlignment crossAxisAlignment;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final gutter = tt.screenHPadding;
    final horizontal = switch (inset) {
      TenturaListRowInset.none => EdgeInsetsDirectional.zero,
      TenturaListRowInset.screen => EdgeInsetsDirectional.symmetric(
        horizontal: gutter,
      ),
      TenturaListRowInset.indented => EdgeInsetsDirectional.only(
        start: 2 * gutter,
        end: gutter,
      ),
      TenturaListRowInset.card => EdgeInsetsDirectional.symmetric(
        horizontal: tt.cardPadding.horizontal / 2,
      ),
      TenturaListRowInset.filterPane => EdgeInsetsDirectional.only(
        start: gutter,
        end: tt.iconTextGap,
      ),
      TenturaListRowInset.material =>
        ListTileTheme.of(context).contentPadding ??
            const EdgeInsetsDirectional.only(start: 16, end: 24),
    };
    final leading = this.leading;
    final trailing = this.trailing;
    Widget contentSemantics(Widget child) =>
        semanticsLabel == null ? child : ExcludeSemantics(child: child);

    Widget layout(BoxConstraints constraints) => Row(
      crossAxisAlignment: crossAxisAlignment,
      children: [
        if (leading != null) ...[
          contentSemantics(leading),
          SizedBox(width: tt.avatarTextGap),
        ],
        Expanded(
          child: contentSemantics(
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DefaultTextStyle.merge(
                  style: _person
                      ? TenturaText.titleSmall(tt.text)
                      : TenturaText.bodyMedium(tt.text),
                  child: title,
                ),
                ?subtitle,
                ?supporting,
              ],
            ),
          ),
        ),
        if (trailing != null)
          ConstrainedBox(
            // Reserve room for the name when several trailing controls wrap.
            constraints: BoxConstraints(maxWidth: constraints.maxWidth * 2 / 3),
            child: trailing,
          ),
      ],
    );

    final row = ConstrainedBox(
      constraints: TenturaSpacing.interactiveMinConstraints.copyWith(
        minHeight: minHeight,
      ),
      child: Padding(
        padding: horizontal.add(
          EdgeInsets.symmetric(
            vertical: verticalPadding ?? (_person ? tt.rowGap : tt.tightGap),
          ),
        ),
        child: LayoutBuilder(builder: (_, constraints) => layout(constraints)),
      ),
    );
    final onTap = this.onTap;
    final interactiveRow = onTap == null
        ? row
        : InkWell(onTap: onTap, focusNode: focusNode, child: row);
    return Semantics(
      container: true,
      button: onTap == null ? null : true,
      selected: selected ? true : null,
      label: semanticsLabel,
      // A row that can be tapped keeps its Material when the selection
      // changes: adding one would rebuild the row and drop keyboard focus.
      child: onTap == null && !selected
          ? interactiveRow
          : Material(
              // Not MaterialType.transparency: it puts a ClipPath in each row.
              color: selected ? tt.selection : Colors.transparent,
              textStyle: DefaultTextStyle.of(context).style,
              child: interactiveRow,
            ),
    );
  }
}
