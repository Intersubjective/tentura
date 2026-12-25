import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../tentura_spacing.dart';
import '../tentura_text.dart';
import '../tentura_tokens.dart';
import '../tentura_tone.dart';
import 'tentura_status_text.dart';
import 'tentura_text_action.dart';

/// A surface with nothing on it: what it is, why it is empty, what to do.
///
/// One bare grey line ("Nothing to follow yet.") says the list is empty but
/// not what would ever appear there or how to get something onto it. This
/// widget carries the three parts an empty state owes the reader — a glyph,
/// a title and one explanatory line — plus an optional way out.
///
/// Use [inline] for a state embedded in an existing scroll view.
class TenturaEmptyState extends StatelessWidget {
  const TenturaEmptyState({
    required this.icon,
    required this.title,
    this.body,
    this.extraContent,
    this.actionLabel,
    this.actionIcon,
    this.onAction,
    this.secondaryActionLabel,
    this.onSecondaryAction,
    this.iconTone = TenturaTone.neutral,
    this.inline = false,
    this.layoutSlotHeight,
    this.illustrationBuilder,
    super.key,
  });

  static const titleKey = Key('tentura-empty-state-title');
  static const bodyKey = Key('tentura-empty-state-body');
  static const actionKey = Key('tentura-empty-state-action');

  final IconData icon;
  final String title;

  /// What would appear here and how it gets here. Never ellipsised.
  final String? body;

  /// Context shown below the explanation, such as a known author.
  final Widget? extraContent;

  final String? actionLabel;
  final IconData? actionIcon;
  final VoidCallback? onAction;
  final String? secondaryActionLabel;
  final VoidCallback? onSecondaryAction;
  final TenturaTone iconTone;
  final bool inline;

  /// Height the parent allots when it is smaller than [MediaQuery] height (for
  /// example below Home chrome and the assistant banner). Omit in unbounded
  /// parents such as a full-screen scaffold.
  final double? layoutSlotHeight;

  /// Optionally wraps the decorative glyph, for example to animate it.
  final Widget Function(Widget glyph)? illustrationBuilder;

  /// When the parent allots less than this height, drop the explanation and
  /// top-align so the primary action stays visible (#1597).
  static const _crampedSlotHeight = 320.0;

  static const _hideCopySlotHeight = 300.0;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final viewportHeight = MediaQuery.sizeOf(context).height;
    final slotHeight = layoutSlotHeight ?? viewportHeight;
    final shortViewport = !inline && viewportHeight < 420;
    final crampedSlot =
        !inline && layoutSlotHeight != null && slotHeight < _crampedSlotHeight;
    final hideCopy = crampedSlot && slotHeight < _hideCopySlotHeight;
    final primaryLabel = actionLabel;
    final primaryCallback = onAction;
    final primaryIcon = actionIcon;
    final secondaryLabel = secondaryActionLabel;
    final secondaryCallback = onSecondaryAction;
    final useCompactGlyph = inline || shortViewport;
    final glyph = shortViewport && !inline
        ? null
        : Icon(
            icon,
            size: useCompactGlyph ? tt.iconSize : tt.iconSize * 2,
            color: iconTone == TenturaTone.neutral
                ? tt.textFaint
                : tenturaToneColor(tt, iconTone),
          );
    final illustration = glyph == null
        ? null
        : illustrationBuilder?.call(glyph) ?? glyph;
    final padding = crampedSlot
        ? EdgeInsetsDirectional.fromSTEB(
            tt.screenHPadding,
            tt.tightGap,
            tt.screenHPadding,
            tt.tightGap,
          )
        : tt.cardPadding;
    final minContentHeight = inline || layoutSlotHeight == null
        ? 0.0
        : math.max<double>(0, slotHeight - padding.vertical);
    final alignStart = crampedSlot || shortViewport;
    final explanation = body != null && !crampedSlot ? body : null;
    final heading = hideCopy ? null : title;
    final content = ConstrainedBox(
      // A short viewport has width to spare: a wider measure saves lines so
      // the action stays above the fold (#1597).
      constraints: BoxConstraints(
        maxWidth: shortViewport
            ? TenturaSpacing.emptyStateMaxWidth * 2
            : TenturaSpacing.emptyStateMaxWidth,
        minHeight: minContentHeight,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: alignStart
            ? MainAxisAlignment.start
            : MainAxisAlignment.center,
        children: [
          if (illustration != null) ...[
            ExcludeSemantics(
              child: inline
                  ? DecoratedBox(
                      decoration: BoxDecoration(
                        color: tt.inset,
                        shape: BoxShape.circle,
                      ),
                      child: SizedBox.square(
                        dimension: tt.iconSize * 2,
                        child: Center(child: illustration),
                      ),
                    )
                  : illustration,
            ),
            SizedBox(height: shortViewport ? tt.tightGap : tt.rowGap),
          ],
          if (heading != null)
            Text(
              heading,
              key: titleKey,
              textAlign: TextAlign.center,
              style: inline
                  ? TenturaText.cardTitle(tt.text)
                  : TenturaText.titleSmall(tt.text),
            ),
          if (explanation != null) ...[
            SizedBox(height: tt.tightGap * 2),
            Text(
              explanation,
              key: bodyKey,
              textAlign: TextAlign.center,
              style: inline
                  ? TenturaText.bodyMedium(tt.textMuted)
                  : TenturaText.bodySmall(tt.textMuted),
            ),
          ],
          if (extraContent case final Widget content) ...[
            SizedBox(height: tt.rowGap),
            content,
          ],
          if (primaryLabel != null && primaryCallback != null) ...[
            SizedBox(height: shortViewport ? tt.rowGap : tt.sectionGap),
            if (primaryIcon == null)
              FilledButton.tonal(
                key: actionKey,
                onPressed: primaryCallback,
                child: Text(primaryLabel),
              )
            else
              FilledButton.tonalIcon(
                key: actionKey,
                onPressed: primaryCallback,
                icon: Icon(primaryIcon),
                label: Text(primaryLabel),
              ),
          ],
          if (secondaryLabel != null && secondaryCallback != null) ...[
            SizedBox(height: tt.rowGap),
            TenturaTextAction(
              label: secondaryLabel,
              onPressed: secondaryCallback,
            ),
          ],
        ],
      ),
    );
    final framed = inline
        ? Padding(padding: padding, child: content)
        : crampedSlot
        ? Padding(padding: padding, child: content)
        : SingleChildScrollView(padding: padding, child: content);
    return Align(
      alignment: inline ? Alignment.center : Alignment.topCenter,
      child: framed,
    );
  }
}
