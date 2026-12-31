import 'package:flutter/material.dart';

import '../tentura_spacing.dart';
import '../tentura_text.dart';
import '../tentura_tokens.dart';
import '../tentura_tone.dart';
import 'tentura_status_text.dart';
import 'tentura_tech_card.dart';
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
    this.footer,
    this.iconTone = TenturaTone.neutral,
    this.inline = false,
    this.cardBacked = false,
    this.slotHeight,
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

  /// Something else to offer, below the actions. It brings its own top gap, so
  /// a widget that hides itself leaves none.
  final Widget? footer;
  final TenturaTone iconTone;
  final bool inline;

  /// Gives the copy a solid card surface over a patterned backdrop.
  final bool cardBacked;

  /// Height the parent has left for this state, when other chrome shares the
  /// screen with it (a banner, tabs, a bottom bar). When the full copy does
  /// not fit, the explanation and then the heading give way, so the action
  /// stays on screen (#1597).
  final double? slotHeight;

  /// Room the glyph, heading, explanation and action need on a phone.
  static const _fullCopyHeight = 320.0;

  /// Room the heading and the action need.
  static const _headingHeight = 130.0;

  /// Optionally wraps the decorative glyph, for example to animate it.
  final Widget Function(Widget glyph)? illustrationBuilder;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final viewportHeight = MediaQuery.sizeOf(context).height;
    final slot = slotHeight ?? double.infinity;
    final cramped = !inline && slot < _fullCopyHeight;
    final showHeading = !cramped || slot >= _headingHeight;
    final shortViewport = !inline && (cramped || viewportHeight < 420);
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
    final content = ConstrainedBox(
      // A short viewport has width to spare: a wider measure saves lines so
      // the action stays above the fold (#1597).
      constraints: BoxConstraints(
        maxWidth: shortViewport
            ? TenturaSpacing.emptyStateMaxWidth * 2
            : TenturaSpacing.emptyStateMaxWidth,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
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
          if (showHeading)
            Text(
              title,
              key: titleKey,
              textAlign: TextAlign.center,
              style: inline
                  ? TenturaText.cardTitle(tt.text)
                  : TenturaText.titleSmall(tt.text),
            ),
          if (body != null && !cramped) ...[
            SizedBox(height: tt.tightGap * 2),
            Text(
              body!,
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
          ?footer,
        ],
      ),
    );
    final surface = cardBacked
        ? TenturaTechCardStatic(child: content)
        : content;
    return Center(
      child: inline
          ? Padding(padding: tt.cardPadding, child: surface)
          : SingleChildScrollView(padding: tt.cardPadding, child: surface),
    );
  }
}
