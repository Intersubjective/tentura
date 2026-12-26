import 'package:flutter/material.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../tentura_radii.dart';
import '../tentura_spacing.dart';
import '../tentura_tag_colors.dart';
import '../tentura_text.dart';
import '../tentura_tokens.dart';
import 'tentura_inset_box.dart';
import 'tentura_top_bar_control.dart';

const double _tagGlyphSize = 20;
const double _tagDotSize = 8;

enum PersonTagChipAppearance { standard, field }

Widget _tagDot(Color color, double size) => SizedBox.square(
  dimension: size,
  child: DecoratedBox(
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  ),
);

/// A tag glyph (a letter or emoji), boxed when used on its own.
class TagGlyph extends StatelessWidget {
  const TagGlyph({
    required this.glyph,
    required this.colorIndex,
    this.size = _tagGlyphSize,
    super.key,
  }) : _inChip = false,
       _largeText = false;

  const TagGlyph._chip({
    required this.glyph,
    required this.colorIndex,
    required bool largeText,
  }) : size = _tagGlyphSize,
       _inChip = true,
       _largeText = largeText;

  final String glyph;
  final int colorIndex;
  final double size;
  final bool _inChip;
  final bool _largeText;

  @override
  Widget build(BuildContext context) {
    final swatch = context.tagColors.swatchFor(colorIndex);
    if (_inChip) {
      return SizedBox(
        width: size,
        child: Center(
          heightFactor: 1,
          child: glyph.trim().isEmpty
              ? _tagDot(swatch.accent, _tagDotSize)
              : Text(
                  glyph,
                  style: _largeText
                      ? TenturaText.labelLarge(swatch.accent)
                      : TenturaText.labelMedium(swatch.accent),
                ),
        ),
      );
    }
    return SizedBox.square(
      dimension: size,
      child: DecoratedBox(
        decoration: BoxDecoration(color: swatch.accent, shape: BoxShape.circle),
        child: Center(
          child: Text(
            glyph,
            style: TenturaText.labelSmall(
              swatch.container,
            ).copyWith(fontSize: size * 0.55, height: 1),
          ),
        ),
      ),
    );
  }
}

/// Small ✦ for inherited own-tag membership (same mark as automatic tags).
class InheritedTagMarker extends StatelessWidget {
  const InheritedTagMarker({required this.color, super.key});

  final Color color;

  @override
  Widget build(BuildContext context) => RichText(
    textScaler: MediaQuery.textScalerOf(context),
    text: TextSpan(
      text: '✦',
      style: TenturaText.labelSmall(color),
    ),
  );
}

/// One of the viewer's own tags: coloured glyph or dot, name and optional ×.
///
/// The × is offered only when [onRemove] is set.
class PersonTagChip extends StatelessWidget {
  const PersonTagChip({
    required this.glyph,
    required this.name,
    required this.colorIndex,
    this.onRemove,
    this.onKeep,
    this.keepLabel,
    this.keepSemanticsLabel,
    this.showInheritedMarker = false,
    this.semanticsLabel,
    this.tooltipMessage,
    this.maxWidth,
    this.selected = false,
    this.compact = false,
    this.large = false,
    this.steadyWidth = false,
    this.maxNameLines = 1,
    this.appearance = PersonTagChipAppearance.standard,
    super.key,
  });

  final String glyph;
  final String name;
  final int colorIndex;
  final VoidCallback? onRemove;
  final VoidCallback? onKeep;
  final String? keepLabel;
  final String? keepSemanticsLabel;
  final bool showInheritedMarker;

  /// When set, replaces the default «{name}, tag» screen-reader label.
  final String? semanticsLabel;

  /// Tooltip for inherited chips; defaults to [semanticsLabel] when inherited.
  final String? tooltipMessage;
  final bool selected;

  /// Uses the compact private-tag row density instead of standalone targets.
  final bool compact;

  /// For a chip that is a control of the screen, beside ordinary text.
  final bool large;

  /// The check of a selected chip takes the glyph's place instead of adding to
  /// the width, so that the chips around it stay where they are.
  final bool steadyWidth;
  final PersonTagChipAppearance appearance;

  /// When set (e.g. in a wrapped tag list), the name ellipsizes after
  /// [maxNameLines] instead of overflowing the line.
  final double? maxWidth;
  final int maxNameLines;

  /// Natural width before clamping, for a read-only own-tag chip with no extras.
  static double readOnlyWidth(BuildContext context, String name) =>
      _readOnlyChromeWidth(context.tt) +
      TenturaTopBarControl.textWidth(
        context,
        name,
        TenturaText.labelMedium(Theme.of(context).colorScheme.onSurface),
      );

  static double _readOnlyChromeWidth(TenturaTokens tt) =>
      _tagGlyphSize + 2 * tt.iconTextGap + _chipPadding(tt).horizontal;

  static EdgeInsets _chipPadding(TenturaTokens tt) => EdgeInsets.symmetric(
    horizontal: tt.tightGap * 2,
    vertical: tt.tightGap,
  );

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final fieldSwatch = appearance == PersonTagChipAppearance.field
        ? context.tagColors.swatchFor(colorIndex)
        : null;
    final labelColor = fieldSwatch?.onContainer ?? scheme.onSurface;
    final labelStyle = large
        ? TenturaText.labelLarge(labelColor)
        : TenturaText.labelMedium(labelColor);
    final onRemove = this.onRemove;
    final onKeep = this.onKeep;
    final maxWidth = this.maxWidth;
    final selected = this.selected;
    final chipSemantics =
        semanticsLabel ??
        L10n.of(context)?.peopleTagsPersonChipSemantics(name) ??
        '$name, tag';
    final namePart = Text(
      name,
      maxLines: maxWidth == null ? null : maxNameLines,
      overflow: maxWidth == null ? null : TextOverflow.ellipsis,
      style: labelStyle,
    );
    final labelRow = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (selected && !steadyWidth) ...[
          Icon(Icons.check, size: 16, color: scheme.primary),
          SizedBox(width: tt.tightGap),
        ],
        // The Field row keeps the tag's own glyph (Field R3 04c); its B2
        // appearance changes only the container and label colours.
        if (selected && steadyWidth)
          SizedBox(
            width: _tagGlyphSize,
            child: Icon(Icons.check, size: 16, color: scheme.primary),
          )
        else
          TagGlyph._chip(
            glyph: glyph,
            colorIndex: colorIndex,
            largeText: large,
          ),
        SizedBox(width: tt.iconTextGap),
        if (maxWidth != null) Flexible(child: namePart) else namePart,
        if (showInheritedMarker) ...[
          SizedBox(width: tt.iconTextGap),
          InheritedTagMarker(color: scheme.onSurface),
        ],
        SizedBox(width: tt.iconTextGap),
      ],
    );
    final labelSemantics = Semantics(
      container: true,
      label: chipSemantics,
      excludeSemantics: true,
      child: labelRow,
    );
    Widget actionTarget(Widget child) => ConstrainedBox(
      constraints: TenturaSpacing.interactiveMinConstraints,
      child: Center(widthFactor: 1, heightFactor: 1, child: child),
    );
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (maxWidth != null)
          Flexible(child: labelSemantics)
        else
          labelSemantics,
        if (onKeep != null)
          Semantics(
            button: true,
            label: keepSemanticsLabel ?? keepLabel,
            excludeSemantics: true,
            child: InkResponse(
              onTap: onKeep,
              radius: 14,
              child: actionTarget(
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: tt.tightGap),
                  child: Text(
                    keepLabel ?? '',
                    style: labelStyle,
                  ),
                ),
              ),
            ),
          ),
        if (onRemove != null)
          Semantics(
            button: true,
            label: MaterialLocalizations.of(context).deleteButtonTooltip,
            excludeSemantics: true,
            child: InkResponse(
              onTap: onRemove,
              radius: 14,
              child: actionTarget(
                Icon(Icons.close, size: 16, color: scheme.onSurface),
              ),
            ),
          ),
      ],
    );
    final decoration = BoxDecoration(
      color: fieldSwatch?.container ?? (isDark ? tt.chipInCard : tt.inset),
      borderRadius: BorderRadius.circular(TenturaRadii.tag),
      border: selected
          ? Border.all(color: scheme.primary, width: 2)
          : isDark && fieldSwatch == null
          ? Border.all(color: tt.chipInCardBorder)
          : null,
    );
    final content = ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: large ? tt.largeTagHeight : tt.tagHeight,
      ),
      child: Padding(
        padding: compact
            ? EdgeInsets.symmetric(horizontal: tt.tightGap * 2)
            : _chipPadding(tt),
        child: row,
      ),
    );
    // A compact chip with actions keeps its short painted look while the
    // whole 48 dp height stays inside the chip, so it is hit-tested.
    Widget chip = compact && (onRemove != null || onKeep != null)
        ? Stack(
            children: [
              Positioned.fill(
                top: (kMinInteractiveDimension - tt.tagHeight) / 2,
                bottom: (kMinInteractiveDimension - tt.tagHeight) / 2,
                child: DecoratedBox(decoration: decoration),
              ),
              content,
            ],
          )
        : DecoratedBox(decoration: decoration, child: content);
    if (maxWidth != null) {
      chip = ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: chip,
      );
    }
    final tip = tooltipMessage ?? semanticsLabel;
    if (tip != null && tip.isNotEmpty) {
      return Tooltip(message: tip, child: chip);
    }
    return chip;
  }
}

/// A tag the app derives on its own: outlined chip with a ✦ mark, never
/// removable. The outline turns dashed while the tag is switched off.
class AutoTagChip extends StatelessWidget {
  const AutoTagChip({
    required this.name,
    this.leadingIcon,
    this.enabled = true,
    this.selected = false,
    this.large = false,
    this.steadyWidth = false,
    this.appearance = PersonTagChipAppearance.standard,
    super.key,
  }) : _connection = false;

  const AutoTagChip.connection({required this.name, super.key})
    : enabled = true,
      selected = false,
      large = false,
      steadyWidth = false,
      appearance = PersonTagChipAppearance.standard,
      leadingIcon = null,
      _connection = true;

  final String name;
  final IconData? leadingIcon;
  final bool _connection;
  final bool enabled;
  final bool selected;

  /// See [PersonTagChip.large].
  final bool large;

  /// See [PersonTagChip.steadyWidth].
  final bool steadyWidth;
  final PersonTagChipAppearance appearance;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final scheme = Theme.of(context).colorScheme;
    final field = appearance == PersonTagChipAppearance.field;
    // Selected wins (tag filters, 99ugy 04c); the Field appearance mutes the
    // unselected chip (B2 style).
    final foreground = selected
        ? scheme.primary
        : field || !enabled
        ? tt.textMuted
        : tt.text;
    final chipSemantics =
        L10n.of(context)?.peopleTagsAutoChipSemantics(name) ??
        '$name, automatic tag';
    if (_connection) {
      return Semantics(
        label: chipSemantics,
        excludeSemantics: true,
        child: SizedBox(
          height: tt.tagHeight,
          child: TenturaInsetBox(
            padding: EdgeInsets.symmetric(horizontal: tt.iconTextGap),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              widthFactor: 1,
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TenturaText.labelSmall(foreground),
              ),
            ),
          ),
        ),
      );
    }
    final textStyle = large
        ? TenturaText.labelLarge(foreground)
        : TenturaText.labelSmall(foreground);
    final outlineColor = selected ? scheme.primary : tt.border;
    final dashed = !enabled && !selected;
    final fill = field
        ? tt.inset
        : selected
        ? Color.alphaBlend(
            scheme.primary.withValues(alpha: 0.12),
            scheme.surfaceContainerHighest,
          )
        : null;
    return Semantics(
      label: chipSemantics,
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(
            field ? TenturaRadii.tag : TenturaRadii.avatar,
          ),
        ),
        child: CustomPaint(
          painter: field
              ? null
              : _TagOutlinePainter(
                  color: outlineColor,
                  dashed: dashed,
                  strokeWidth: selected
                      ? 2
                      : _TagOutlinePainter.defaultStrokeWidth,
                ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: large
                  ? tt.largeTagHeight
                  : field
                  ? tt.tagHeight
                  : 0,
            ),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: tt.iconTextGap * 2,
                  vertical: field ? 0 : tt.tightGap * 2 + 2,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (selected && !steadyWidth) ...[
                      Icon(Icons.check, size: 16, color: scheme.primary),
                      SizedBox(width: tt.tightGap),
                    ],
                    if (leadingIcon case final icon?)
                      Icon(icon, size: tt.iconSize, color: foreground)
                    else
                      Stack(
                        alignment: Alignment.center,
                        clipBehavior: Clip.none,
                        children: [
                          // RichText, not Text: one widget carries the mark.
                          Opacity(
                            opacity: selected && steadyWidth ? 0 : 1,
                            child: RichText(
                              textScaler: MediaQuery.textScalerOf(context),
                              text: TextSpan(
                                text: '✦',
                                style: textStyle,
                              ),
                            ),
                          ),
                          if (selected && steadyWidth)
                            Positioned.fill(
                              child: OverflowBox(
                                maxWidth: double.infinity,
                                maxHeight: double.infinity,
                                child: Icon(
                                  Icons.check,
                                  size: 16,
                                  color: scheme.primary,
                                ),
                              ),
                            ),
                        ],
                      ),
                    SizedBox(width: tt.iconTextGap),
                    Flexible(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textStyle,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Pill outline, one logical pixel wide and pixel-aligned; dashed on request.
class _TagOutlinePainter extends CustomPainter {
  const _TagOutlinePainter({
    required this.color,
    required this.dashed,
    this.strokeWidth = defaultStrokeWidth,
  });

  static const defaultStrokeWidth = 1.0;
  static const _dash = 4.0;
  static const _gap = 3.0;

  final Color color;
  final bool dashed;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    final rect = (Offset.zero & size).deflate(strokeWidth / 2);
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(rect.shortestSide / 2)),
      );
    if (!dashed) {
      canvas.drawPath(path, paint);
      return;
    }
    for (final metric in path.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += _dash + _gap) {
        canvas.drawPath(metric.extractPath(d, d + _dash), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_TagOutlinePainter old) =>
      old.color != color ||
      old.dashed != dashed ||
      old.strokeWidth != strokeWidth;
}
