import 'package:flutter/material.dart';

import 'tentura_spacing.dart';
import 'tentura_theme.dart';
import 'tentura_tokens.dart';
import 'tentura_window_class.dart';

/// Applies the current window class to theme density and title styles.
class TenturaResponsiveScope extends StatelessWidget {
  const TenturaResponsiveScope({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final base = theme.extension<TenturaTokens>();
    if (base == null) {
      return child;
    }
    final wc = context.windowClass;
    final tokens = base.applyWindowClass(wc);
    final themed = Theme(
      data: theme.copyWith(
        textTheme: theme.textTheme.merge(
          TenturaTheme.baseTextTheme(
            onSurface: theme.colorScheme.onSurface,
            onSurfaceVariant: theme.colorScheme.onSurfaceVariant,
            windowClass: wc,
          ),
        ),
        extensions: [
          ...theme.extensions.values.where((e) => e is! TenturaTokens),
          tokens,
        ],
      ),
      child: child,
    );
    // Do not cap layout width here: a centered
    // ConstrainedBox clips full-bleed shells (home rail, graph canvas) on web.
    // Screens that need a centered column use [TenturaTokens.contentMaxWidth]
    // locally (see credentials_screen.dart).
    return themed;
  }
}

/// Centers [child] when [maxWidth] or [TenturaTokens.contentMaxWidth] is set for the current
/// [WindowClass]. Use on standalone routes; not on home shell / graph canvas.
class TenturaContentColumn extends StatelessWidget {
  const TenturaContentColumn({required this.child, this.maxWidth, super.key});

  final Widget child;
  final double? maxWidth;

  @override
  Widget build(BuildContext context) {
    final maxW = maxWidth ?? context.tt.contentMaxWidth;
    if (maxW == null) {
      return child;
    }
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxW),
        child: child,
      ),
    );
  }
}

/// Caps the content column, the app bar over it and the chat column inside
/// [child] at [TenturaSpacing.readingMaxWidth]: a screen of running text needs
/// shorter lines than one of cards and forms.
class TenturaReadingScope extends StatefulWidget {
  const TenturaReadingScope({required this.child, super.key});

  final Widget child;

  @override
  State<TenturaReadingScope> createState() => _TenturaReadingScopeState();
}

class _TenturaReadingScopeState extends State<TenturaReadingScope> {
  late ThemeData _theme;

  // Reuse the theme across rebuilds so scroll positions are not replaced.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final theme = Theme.of(context);
    final tt = context.tt;
    const width = TenturaSpacing.readingMaxWidth;
    _theme = theme.copyWith(
      extensions: [
        tt.copyWith(
          // Uncapped on compact, where the window is narrower anyway.
          contentMaxWidth: tt.contentMaxWidth == null ? null : width,
          refreshContentMaxWidth: true,
          chatWideWidth: width,
          chatColumnMaxWidth: width,
        ),
        ...theme.extensions.values.where((e) => e is! TenturaTokens),
      ],
    );
  }

  @override
  Widget build(BuildContext context) =>
      Theme(data: _theme, child: widget.child);
}

/// Where a wide [TenturaChatColumn] sits inside its pane.
///
/// Centered by default. A chat beside a list (Material 3 list-detail) starts
/// at the list's edge instead, so the eye goes list → messages without a gap.
class TenturaChatColumnScope extends InheritedWidget {
  const TenturaChatColumnScope({
    required this.alignment,
    required super.child,
    super.key,
  });

  final AlignmentGeometry alignment;

  static AlignmentGeometry of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<TenturaChatColumnScope>()
          ?.alignment ??
      Alignment.topCenter;

  @override
  bool updateShouldNotify(TenturaChatColumnScope oldWidget) =>
      oldWidget.alignment != alignment;
}

/// Centers room-chat surfaces only after the chat panel reaches wide mode.
///
/// Unlike [TenturaContentColumn], regular-width chat stays full panel width so
/// compact and tablet layouts preserve the existing mobile-first behavior.
/// [TenturaChatColumnScope] moves the wide column off center.
class TenturaChatColumn extends StatelessWidget {
  const TenturaChatColumn({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.maxWidth.isFinite ||
            constraints.maxWidth < tt.chatWideWidth) {
          return child;
        }
        return Align(
          alignment: TenturaChatColumnScope.of(context),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: tt.chatColumnMaxWidth),
            child: child,
          ),
        );
      },
    );
  }
}

/// Expands [child] to the full viewport width.
///
/// Kept for graph routes; a no-op when the app root is already full width.
class TenturaFullBleed extends StatelessWidget {
  const TenturaFullBleed({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}
