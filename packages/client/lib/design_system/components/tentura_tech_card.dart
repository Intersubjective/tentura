import 'package:flutter/material.dart';

import '../tentura_shadows.dart';
import '../tentura_tokens.dart';

/// Tonal record card with no border or elevation by default.
class TenturaTechCard extends StatelessWidget {
  const TenturaTechCard({
    required this.child,
    super.key,
    this.isOwned = false,
    this.onTap,
    this.excludeTapSemantics = false,
    this.padding,
    this.showShadow = false,
    this.floating = false,
    this.surfaceOverride,
    this.borderOverride,
    this.radius,
  }) : _attention = false,
       _sliver = false;

  /// Highlights a decision awaiting the viewer.
  const TenturaTechCard.attention({
    required this.child,
    super.key,
    this.onTap,
    this.padding,
    this.surfaceOverride,
  }) : _attention = true,
       isOwned = false,
       showShadow = false,
       floating = false,
       excludeTapSemantics = false,
       borderOverride = null,
       radius = null,
       _sliver = false;

  /// Paints one card behind a sliver without building all its rows at once.
  /// Rows own their ink and padding, as there is no box Material around them.
  const TenturaTechCard.sliver({required Widget sliver, super.key})
    : child = sliver,
      _sliver = true,
      _attention = false,
      isOwned = false,
      onTap = null,
      excludeTapSemantics = false,
      padding = null,
      showShadow = false,
      floating = false,
      surfaceOverride = null,
      borderOverride = null,
      radius = null;

  final Widget child;
  final bool isOwned;
  final VoidCallback? onTap;

  /// The caller exposes the tap on its own labeled semantics node.
  final bool excludeTapSemantics;
  final EdgeInsetsGeometry? padding;
  final bool showShadow;

  /// Use the shared floating elevation for overlay chrome.
  final bool floating;
  final bool _attention;
  final bool _sliver;

  /// When non-null, used instead of [TenturaTokens.card] for the card fill.
  final Color? surfaceOverride;

  /// When non-null, draws a hairline in this color.
  final Color? borderOverride;

  /// When non-null, used instead of [TenturaTokens.cardRadius].
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final surface =
        surfaceOverride ?? (_attention ? tt.attentionContainer : tt.card);
    final corners = BorderRadius.circular(radius ?? tt.cardRadius);
    if (_sliver) {
      return DecoratedSliver(
        decoration: BoxDecoration(color: surface, borderRadius: corners),
        sliver: child,
      );
    }
    final borderColor =
        borderOverride ?? (isOwned ? tt.info.withValues(alpha: 0.3) : null);
    final content = Padding(padding: padding ?? tt.cardPadding, child: child);
    final card = Material(
      color: surface,
      textStyle: _attention
          ? Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: tt.onAttentionContainer,
            )
          : null,
      shadowColor: showShadow && !floating
          ? Colors.black.withValues(alpha: 0.04)
          : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: corners,
        side: borderColor == null
            ? BorderSide.none
            : BorderSide(color: borderColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: onTap == null
          ? content
          : InkWell(
              onTap: onTap,
              excludeFromSemantics: excludeTapSemantics,
              child: content,
            ),
    );
    if (!floating) return card;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: corners,
        boxShadow: TenturaShadows.floating(Theme.of(context).brightness),
      ),
      child: card,
    );
  }
}

/// Same visuals as [TenturaTechCard] but without [InkWell] (non-tappable content).
class TenturaTechCardStatic extends StatelessWidget {
  const TenturaTechCardStatic({
    required this.child,
    super.key,
    this.isOwned = false,
    this.padding,
    this.showShadow = false,
    this.surfaceOverride,
    this.borderOverride,
    this.radius,
  });

  final Widget child;
  final bool isOwned;
  final EdgeInsetsGeometry? padding;
  final bool showShadow;

  /// When non-null, used instead of [TenturaTokens.card] for the card fill.
  final Color? surfaceOverride;

  /// When non-null, draws a hairline in this color.
  final Color? borderOverride;

  /// When non-null, used instead of [TenturaTokens.cardRadius].
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final effectivePadding = padding ?? tt.cardPadding;
    final borderColor =
        borderOverride ?? (isOwned ? tt.info.withValues(alpha: 0.3) : null);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: surfaceOverride ?? tt.card,
        borderRadius: BorderRadius.circular(radius ?? tt.cardRadius),
        border: borderColor == null ? null : Border.all(color: borderColor),
        boxShadow: showShadow
            ? const [
                BoxShadow(
                  color: Color(0x0A000000),
                  blurRadius: 2,
                  offset: Offset(0, 1),
                ),
              ]
            : null,
      ),
      child: Padding(
        padding: effectivePadding,
        child: child,
      ),
    );
  }
}
