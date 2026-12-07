import 'package:flutter/material.dart';

import '../tentura_tokens.dart';

/// Tonal record card with no border or elevation by default.
class TenturaTechCard extends StatelessWidget {
  const TenturaTechCard({
    required this.child,
    super.key,
    this.isOwned = false,
    this.onTap,
    this.padding,
    this.showShadow = false,
    this.surfaceOverride,
    this.borderOverride,
    this.radius,
  }) : _attention = false;

  /// Highlights a decision awaiting the viewer.
  const TenturaTechCard.attention({
    required this.child,
    super.key,
    this.onTap,
    this.padding,
  }) : _attention = true,
       isOwned = false,
       showShadow = false,
       surfaceOverride = null,
       borderOverride = null,
       radius = null;

  final Widget child;
  final bool isOwned;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry? padding;
  final bool showShadow;
  final bool _attention;

  /// When non-null, used instead of [TenturaTokens.card] for the card fill.
  final Color? surfaceOverride;

  /// When non-null, draws a hairline in this color.
  final Color? borderOverride;

  /// When non-null, used instead of [TenturaTokens.cardRadius].
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final borderColor =
        borderOverride ?? (isOwned ? tt.info.withValues(alpha: 0.3) : null);
    final content = Padding(padding: padding ?? tt.cardPadding, child: child);
    return Material(
      color: surfaceOverride ?? (_attention ? tt.attentionContainer : tt.card),
      textStyle: _attention
          ? Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: tt.onAttentionContainer,
            )
          : null,
      shadowColor: showShadow
          ? Colors.black.withValues(alpha: 0.04)
          : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius ?? tt.cardRadius),
        side: borderColor == null
            ? BorderSide.none
            : BorderSide(color: borderColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: onTap == null ? content : InkWell(onTap: onTap, child: content),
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
