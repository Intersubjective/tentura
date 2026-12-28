import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:tentura/ui/widget/linear_pi_active.dart';

import '../tentura_tokens.dart';
import 'tentura_filter_pane_layout.dart';
import 'tentura_top_bar_control.dart';
import '../tentura_text.dart';

/// Top-bar role. Both tones paint on the surface colour so the brand colour
/// stays reserved for actions and selection (UI review #195); [primary] marks
/// a home-tab root and keeps its own value so callers state intent.
enum TenturaTopBarTone { primary, surface }

enum TenturaTopBarAlignment {
  content,
  fullWidth,

  /// Over the content column of a [TenturaFilterPaneLayout] body.
  besideFilterPane,

  /// No horizontal screen padding: a custom [TenturaTopBar.row] owns its
  /// insets so split headers can share the body's pane edges.
  edgeToEdge,
}

class TenturaTopBar extends StatelessWidget implements PreferredSizeWidget {
  factory TenturaTopBar.of(
    BuildContext context, {
    required Widget title,
    TenturaTopBarTone tone = TenturaTopBarTone.surface,
    TenturaTopBarAlignment alignment = TenturaTopBarAlignment.content,
    Widget? leading,
    List<Widget>? actions,
    PreferredSizeWidget? bottom,
    Widget? progress,
    bool centerTitle = false,
    bool? leadingIsIcon,
    bool? trailingIsIcon,
    Widget? row,
    Widget? account,
    double? minimumToolbarHeight,
    double? contentMaxWidth,
    Key? key,
  }) {
    assert(
      row == null || (leading == null && actions == null && !centerTitle),
      'Custom rows own their leading/actions/title alignment.',
    );
    final tt = context.tt;
    // Keep the scaled toolbar on the same whole logical pixels as the token.
    final scaledHeight = MediaQuery.textScalerOf(
      context,
    ).scale(tt.appBarHeight).ceilToDouble();
    // A caller can supply a minimum measured from already-scaled text.
    final minimumHeight = math.max(tt.appBarHeight, minimumToolbarHeight ?? 0);
    return TenturaTopBar._(
      key: key,
      title: title,
      tone: tone,
      alignment: alignment,
      leading: leading,
      actions: actions,
      bottom: bottom,
      progress: progress,
      centerTitle: centerTitle,
      leadingIsIcon: leadingIsIcon ?? leading != null,
      trailingIsIcon: trailingIsIcon ?? (actions?.isNotEmpty ?? false),
      row: row,
      account: account,
      toolbarHeight: math.max(scaledHeight, minimumHeight),
      screenHPadding: tt.screenHPadding,
      contentMaxWidth: contentMaxWidth ?? tt.contentMaxWidth,
      iconTextGap: tt.iconTextGap,
      iconEdgeCompensation: _iconEdgeCompensation(tt),
    );
  }

  const TenturaTopBar._({
    required this.title,
    required this.tone,
    required this.alignment,
    required this.centerTitle,
    required this.leadingIsIcon,
    required this.trailingIsIcon,
    required this.toolbarHeight,
    required this.screenHPadding,
    required this.iconTextGap,
    required this.iconEdgeCompensation,
    this.leading,
    this.actions,
    this.bottom,
    this.progress,
    this.row,
    this.account,
    this.contentMaxWidth,
    super.key,
  });

  final Widget title;
  final TenturaTopBarTone tone;
  final TenturaTopBarAlignment alignment;
  final Widget? leading;
  final List<Widget>? actions;
  final PreferredSizeWidget? bottom;
  final Widget? progress;
  final bool centerTitle;
  final bool leadingIsIcon;
  final bool trailingIsIcon;
  final Widget? row;

  /// The account entry (an avatar icon button), always last and always at
  /// the same spot: its glyph sits on the screen gutter whether the bar has
  /// [actions] or a custom [row], so it does not shift between screens.
  final Widget? account;
  final double toolbarHeight;
  final double screenHPadding;

  /// Width of the column the bar shares with the body below it
  /// ([TenturaTopBarAlignment.content]); the page's content column if unset.
  final double? contentMaxWidth;
  final double iconTextGap;
  final double iconEdgeCompensation;

  @override
  Size get preferredSize => Size.fromHeight(
    toolbarHeight +
        (bottom?.preferredSize.height ?? 0) +
        (progress != null ? LinearPiActive.height : 0),
  );

  static Widget loadingBar(
    BuildContext context,
    bool isLoading, {
    TenturaTopBarTone tone = TenturaTopBarTone.surface,
  }) {
    return LinearPiActive.builder(context, isLoading);
  }

  static double _iconEdgeCompensation(TenturaTokens tt) =>
      (kMinInteractiveDimension - tt.iconSize) / 2;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = scheme.surface;
    final fg = scheme.onSurface;

    final barIconTheme = IconThemeData(color: fg);
    // M3 IconButton ignores [IconTheme] when [IconButtonTheme.style] is null.
    // AppBar then does `iconButtonTheme.style?.copyWith(...)`, which stays null
    // and action icons fall back to onSurfaceVariant (black in light, pale in
    // dark). Seed a non-null style so both leading and actions pick up [fg].
    final barIconButtonTheme = IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: fg,
        disabledForegroundColor: fg.withValues(alpha: 0.38),
      ),
    );

    return IconButtonTheme(
      data: barIconButtonTheme,
      child: AppBar(
        backgroundColor: bg,
        foregroundColor: fg,
        iconTheme: barIconTheme,
        actionsIconTheme: barIconTheme,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        toolbarHeight: toolbarHeight,
        automaticallyImplyLeading: false,
        titleSpacing: 0,
        title: SizedBox(
          height: toolbarHeight,
          child: _aligned(
            _contentRow(context),
          ),
        ),
        bottom: _bottom(),
      ),
    );
  }

  Widget _contentRow(BuildContext context) {
    final account = this.account;
    if (account == null) return _baseRow(context);
    return Row(
      children: [
        Expanded(child: _baseRow(context)),
        Transform.translate(
          offset: Offset(iconEdgeCompensation, 0),
          child: account,
        ),
      ],
    );
  }

  Widget _baseRow(BuildContext context) {
    final customRow = row;
    if (customRow != null) {
      return customRow;
    }
    final toolbarLeading = leading == null
        ? null
        : Transform.translate(
            offset: Offset(leadingIsIcon ? -iconEdgeCompensation : 0, 0),
            child: leading,
          );
    // Do not wrap [title] in FittedBox: many callers pass a Row with Expanded
    // (inbox / threads), and FittedBox gives the child unbounded width.
    final middle = Padding(
      padding: EdgeInsetsDirectional.only(
        start: leading == null ? 0 : iconTextGap,
      ),
      child: centerTitle
          ? Center(child: title)
          : Align(
              alignment: AlignmentDirectional.centerStart,
              child: title,
            ),
    );

    // NavigationToolbar lays out trailing against the full width, so long
    // text actions can paint over leading. Cap trailing to the space after a
    // reserved leading slot; FittedBox.scaleDown shrinks labels to fit.
    return LayoutBuilder(
      builder: (context, constraints) {
        final leadingReserve = leading == null
            ? 0.0
            : kMinInteractiveDimension + iconTextGap;
        final trailingMax = (constraints.maxWidth - leadingReserve).clamp(
          0.0,
          double.infinity,
        );
        final actions = this.actions;
        final fittedActions = actions == null
            ? null
            : _fitActions(context, actions, trailingMax);
        return Row(
          children: [
            if (toolbarLeading != null) toolbarLeading,
            Expanded(child: middle),
            if (fittedActions != null)
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: trailingMax),
                child: Transform.translate(
                  offset: Offset(
                    trailingIsIcon && account == null
                        ? iconEdgeCompensation
                        : 0,
                    0,
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerEnd,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: fittedActions,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  List<Widget> _fitActions(
    BuildContext context,
    List<Widget> actions,
    double width,
  ) {
    if (!actions.any((action) => action is TenturaTopBarControl)) {
      return actions;
    }
    // Reserve room for the title and each tap target before offering extra
    // width to labels. The title can still ellipsize in the remaining space.
    final iconWidth = TenturaTopBarControl.collapsedWidth(context);
    final title = this.title;
    final titleWidth = switch (title) {
      Text(data: final text?, :final style) => TenturaTopBarControl.textWidth(
        context,
        text,
        style ??
            TenturaText.titleLarge(Theme.of(context).colorScheme.onSurface),
      ),
      _ => iconWidth,
    };
    var extra = width - titleWidth - iconWidth * actions.length;
    return actions.map((action) {
      if (action is! TenturaTopBarControl) return action;
      final fitted = action.fitWidth(context, iconWidth + extra);
      if (!fitted.collapsed) {
        extra -= action.labelledWidth(context) - iconWidth;
      }
      return fitted;
    }).toList();
  }

  PreferredSizeWidget? _bottom() {
    if (bottom == null && progress == null) {
      return null;
    }
    return PreferredSize(
      preferredSize: Size.fromHeight(
        (bottom?.preferredSize.height ?? 0) +
            (progress != null ? LinearPiActive.height : 0),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (bottom != null)
            _aligned(
              bottom!,
            ),
          ?progress,
        ],
      ),
    );
  }

  Widget _aligned(Widget child) {
    if (alignment == TenturaTopBarAlignment.edgeToEdge) {
      return child;
    }
    var current = child;
    if (alignment == TenturaTopBarAlignment.content &&
        contentMaxWidth != null) {
      current = Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: contentMaxWidth!),
          child: current,
        ),
      );
    }
    if (alignment == TenturaTopBarAlignment.besideFilterPane) {
      current = TenturaFilterPaneLayout(
        pane: const SizedBox.shrink(),
        content: current,
      );
    }
    return Padding(
      padding: EdgeInsetsDirectional.symmetric(
        horizontal: alignment == TenturaTopBarAlignment.besideFilterPane
            ? 0
            : screenHPadding,
      ),
      child: current,
    );
  }
}
