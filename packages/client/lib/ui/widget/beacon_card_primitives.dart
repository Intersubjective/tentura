import 'package:flutter/material.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/presenter/beacon_phase_presenter.dart';
import 'package:tentura/ui/widget/beacon_identity_tile.dart';
import 'package:tentura/ui/widget/self_aware_profile_avatar.dart';
import 'package:tentura/ui/widget/self_user_highlight.dart';

/// List-card layout tokens (inbox + My Work).
const double kBeaconCardBodyMinHeight = 104;
const double kBeaconCardHeaderIconSize = 40;
const double kBeaconCardMenuSlotWidth = kMinInteractiveDimension;
const double kBeaconCardMenuSlotHeight = kMinInteractiveDimension;
const double _kBeaconCardMinInlineTextWidth = 24;

/// Visual tie-in under the small metadata avatar; matches forwarder note bars.
const double kBeaconCardMetadataAttributionBarWidth = 2;
const double kBeaconCardMetadataAttributionBarHeight = 12;

/// Typography shared by [beaconCardMetadataStripSeparator] and My Work status.
TextStyle beaconCardMetadataStripTextStyle(ThemeData theme) {
  final scheme = theme.colorScheme;
  return theme.textTheme.bodySmall!.copyWith(
    height: 1.15,
    color: scheme.onSurfaceVariant,
    fontWeight: FontWeight.w500,
  );
}

/// Typography for the author + category row on list cards.
TextStyle beaconCardMetadataLineTextStyle(ThemeData theme) {
  final scheme = theme.colorScheme;
  return theme.textTheme.bodySmall!.copyWith(
    height: 1.15,
    // [outline] is for borders; on light surfaces it reads as illegible "ghost" text.
    color: scheme.onSurfaceVariant,
    fontWeight: FontWeight.w400,
  );
}

/// Typography for the updated-at line (My Work + inbox): secondary to
/// [beaconCardMetadataLineTextStyle] — faint slate in light, softened primary
/// in dark (avoids [TenturaTokens.textMuted] on card surfaces).
TextStyle beaconCardUpdatedLineTextStyle(ThemeData theme) {
  final tt = theme.extension<TenturaTokens>();
  final scheme = theme.colorScheme;
  final isDark = scheme.brightness == Brightness.dark;
  final color = isDark
      ? scheme.onSurface.withValues(alpha: 0.72)
      : (tt?.textFaint ?? scheme.onSurfaceVariant);
  return theme.textTheme.bodySmall!.copyWith(
    height: 1.15,
    color: color,
    fontWeight: FontWeight.w400,
  );
}

/// Middot gap between strip segments (`slot1 · slot2` style).
Widget beaconCardMetadataStripSeparator(ThemeData theme) {
  return Text(' · ', style: beaconCardMetadataStripTextStyle(theme));
}

/// Surface, shape, and optional tap target for beacon list cards.
///
/// The body owns the tap target; its state layer tints the whole surface.
/// Footer controls remain outside that target and handle their own input.
class BeaconCardShell extends StatefulWidget {
  const BeaconCardShell({
    required this.child,
    this.onTap,
    this.marker,
    this.footer,
    this.decisionPane,
    this.headerBand,
    this.muted = false,
    this.selected = false,
    this.attention = false,
    this.color,

    /// Overrides the body padding. By default the content shares the card inset.
    this.padding,
    this.bodyMinHeight = kBeaconCardBodyMinHeight,

    /// Screen-reader label for the card body tap target. Pass '' when the
    /// body's own visible text (the title) already names it (#416).
    this.tapSemanticsLabel,
    super.key,
  });

  final Widget child;
  final VoidCallback? onTap;

  /// Optional non-interactive status line between the card body and footer.
  final Widget? marker;

  /// Placed below [child], outside the card [InkWell] when [onTap] is set.
  final Widget? footer;

  /// A decision and its preview, beside the body at card widths of 720+.
  final Widget? decisionPane;

  /// Identity header that spans the full card width when [decisionPane] sits
  /// beside the body on wide layouts (#1653).
  final Widget? headerBand;

  /// Retained for existing callers; muting no longer changes the surface.
  final bool muted;

  /// Master–detail selection chrome. Does not shift layout.
  final bool selected;

  /// Uses the attention surface and its matching default content color.
  final bool attention;
  final Color? color;
  final EdgeInsetsGeometry? padding;

  /// Floor under the body. The default keeps list cards of one height; a card
  /// whose content already sets its height passes 0, or the floor shows as
  /// an empty band between the header and whatever follows it.
  final double bodyMinHeight;
  final String? tapSemanticsLabel;

  @override
  State<BeaconCardShell> createState() => _BeaconCardShellState();
}

class _BeaconCardShellState extends State<BeaconCardShell> {
  final _states = WidgetStatesController();

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addHighlightModeListener(_highlightModeChanged);
  }

  @override
  void didUpdateWidget(BeaconCardShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.onTap == null && widget.onTap != null) {
      // A newly mounted InkWell has no active interaction to restore.
      _states.value = <WidgetState>{};
    }
  }

  @override
  void dispose() {
    FocusManager.instance.removeHighlightModeListener(_highlightModeChanged);
    _states.dispose();
    super.dispose();
  }

  void _highlightModeChanged(FocusHighlightMode mode) {
    if (widget.onTap != null && _states.value.contains(WidgetState.focused)) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final theme = Theme.of(context);
    final marker = widget.marker;
    final footer = widget.footer;
    final onTap = widget.onTap;
    final direction = Directionality.of(context);
    final inset = tt.cardPadding;
    final isLtr = direction == TextDirection.ltr;
    final start = isLtr ? inset.left : inset.right;
    final end = isLtr ? inset.right : inset.left;
    final decisionPane = widget.decisionPane;
    final headerBand = widget.headerBand;
    final hasSupportingContent =
        marker != null || footer != null || decisionPane != null;
    Widget paddedChild(Widget child, {required bool last}) => Padding(
      padding:
          widget.padding ??
          EdgeInsetsDirectional.fromSTEB(
            start,
            headerBand == null ? inset.top : 0,
            end,
            last && !hasSupportingContent ? inset.bottom : 0,
          ),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: widget.bodyMinHeight),
        child: child,
      ),
    );
    Widget support(Widget child, {required bool last}) => Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        start,
        tt.rowGap,
        end,
        last ? inset.bottom : 0,
      ),
      child: child,
    );

    Widget wrapTappable(Widget content) => Semantics(
      selected: widget.selected,
      button: onTap != null ? true : null,
      label: onTap == null
          ? null
          : widget.tapSemanticsLabel ??
                L10n.of(context)?.openBeacon ??
                'Open request',
      child: onTap == null
          ? content
          : InkWell(
              onTap: onTap,
              mouseCursor: SystemMouseCursors.click,
              statesController: _states,
              overlayColor: const WidgetStatePropertyAll(
                Colors.transparent,
              ),
              splashFactory: NoSplash.splashFactory,
              child: content,
            ),
    );

    Widget tappableBodyFor(Widget child, {required bool last}) =>
        wrapTappable(paddedChild(child, last: last));

    final headerPadding = headerBand == null
        ? null
        : Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              start,
              inset.top,
              end,
              decisionPane == null ? 0 : tt.rowGap,
            ),
            child: headerBand,
          );

    final content = Stack(
      children: [
        if (onTap != null)
          Positioned.fill(
            child: IgnorePointer(
              child: ValueListenableBuilder<Set<WidgetState>>(
                valueListenable: _states,
                builder: (context, states, _) {
                  final color = states.contains(WidgetState.pressed)
                      ? theme.highlightColor
                      : states.contains(WidgetState.focused) &&
                            FocusManager.instance.highlightMode ==
                                FocusHighlightMode.traditional
                      ? theme.focusColor
                      : states.contains(WidgetState.hovered)
                      ? theme.hoverColor
                      : null;
                  return color == null
                      ? const SizedBox.shrink()
                      : Ink(
                          decoration: BoxDecoration(
                            color: color,
                            borderRadius: BorderRadius.circular(tt.cardRadius),
                          ),
                        );
                },
              ),
            ),
          ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (decisionPane == null)
              tappableBodyFor(
                headerBand == null
                    ? widget.child
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (headerPadding != null) headerPadding,
                          widget.child,
                        ],
                      ),
                last: marker == null && footer == null,
              )
            else
              LayoutBuilder(
                builder: (context, constraints) {
                  final last = marker == null && footer == null;
                  if (constraints.maxWidth < 720) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        tappableBodyFor(
                          headerBand == null
                              ? widget.child
                              : Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (headerPadding != null) headerPadding,
                                    widget.child,
                                  ],
                                ),
                          last: last,
                        ),
                        support(decisionPane, last: last),
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (headerPadding != null) headerPadding,
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 3,
                            child: tappableBodyFor(widget.child, last: last),
                          ),
                          Expanded(
                            flex: 2,
                            child: Padding(
                              padding: EdgeInsetsDirectional.only(
                                top: headerBand == null ? inset.top : 0,
                                end: end,
                                bottom: last ? inset.bottom : 0,
                              ),
                              child: decisionPane,
                            ),
                          ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            if (marker != null) support(marker, last: footer == null),
            if (footer != null) support(footer, last: true),
          ],
        ),
      ],
    );

    if (widget.attention) {
      return TenturaTechCard.attention(
        padding: EdgeInsets.zero,
        surfaceOverride: widget.color,
        child: content,
      );
    }
    return TenturaTechCard(
      padding: EdgeInsets.zero,
      surfaceOverride: widget.color ?? (widget.selected ? tt.selection : null),
      child: content,
    );
  }
}

/// Author + context on the first row; a second row with the primary decorative
/// bar and [updatedLine] on the same horizontal band, vertically centered
/// together. The name and [updatedLine] start at the same x (to the right of
/// the avatar / bar column).
///
/// [BeaconCardMetadataLine] resolves l10n + self-highlight; use it in list cards
/// (inbox, My Work). [BeaconCardMetadataBlock] is the layout primitive for tests.
class BeaconCardMetadataBlock extends StatelessWidget {
  const BeaconCardMetadataBlock({
    required this.author,
    required this.name,
    required this.nameStyle,
    required this.baseStyle,
    required this.updatedLineStyle,
    required this.category,
    required this.updatedLine,
    super.key,
  });

  final Profile author;
  final String name;
  final TextStyle nameStyle;
  final TextStyle baseStyle;
  final TextStyle updatedLineStyle;
  final String category;
  final String? updatedLine;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tt = context.tt;
    final metaAvatar = tt.metadataAvatarSize;
    final updated = updatedLine?.trim() ?? '';

    Widget authorLine() {
      return Text.rich(
        TextSpan(
          style: baseStyle,
          children: [
            TextSpan(text: name, style: nameStyle),
            if (kShowBeaconCardContextCategory) ...[
              TextSpan(text: ' · ', style: baseStyle),
              TextSpan(text: category),
            ],
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }

    Widget updatedText() {
      return Text(
        updated,
        style: updatedLineStyle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final omitFixedChrome =
            constraints.maxWidth.isFinite &&
            constraints.maxWidth <
                metaAvatar + tt.iconTextGap + _kBeaconCardMinInlineTextWidth;

        if (omitFixedChrome) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              authorLine(),
              if (updated.isNotEmpty) ...[
                SizedBox(height: tt.tightGap),
                updatedText(),
              ],
            ],
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                SelfAwareAvatar.small(
                  profile: author,
                ),
                SizedBox(width: tt.iconTextGap),
                Expanded(
                  child: authorLine(),
                ),
              ],
            ),
            if (updated.isNotEmpty) ...[
              SizedBox(height: tt.tightGap),
              Row(
                children: [
                  SizedBox(
                    width: metaAvatar,
                    child: Center(
                      child: ExcludeSemantics(
                        child: Container(
                          width: kBeaconCardMetadataAttributionBarWidth,
                          height: kBeaconCardMetadataAttributionBarHeight,
                          decoration: BoxDecoration(
                            color: scheme.primary.withValues(alpha: 0.45),
                            borderRadius: BorderRadius.circular(1),
                          ),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(width: tt.iconTextGap),
                  Expanded(
                    child: updatedText(),
                  ),
                ],
              ),
            ],
          ],
        );
      },
    );
  }
}

class BeaconCardMetadataLine extends StatelessWidget {
  const BeaconCardMetadataLine({
    required this.beacon,
    required this.updatedLine,
    super.key,
  });

  final Beacon beacon;
  final String? updatedLine;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final base = beaconCardMetadataLineTextStyle(theme);
    final updatedStyle = beaconCardUpdatedLineTextStyle(theme);
    return BlocBuilder<ProfileCubit, ProfileState>(
      buildWhen: (p, c) => p.profile.id != c.profile.id,
      builder: (context, state) {
        final isSelf = SelfUserHighlight.profileIsSelf(
          beacon.author,
          state.profile.id,
        );
        final name = SelfUserHighlight.displayName(
          l10n,
          beacon.author,
          state.profile.id,
        );
        final nameStyle = SelfUserHighlight.nameStyle(theme, base, isSelf);
        final category = beaconCardCategoryLabel(beacon, l10n);
        return BeaconCardMetadataBlock(
          author: beacon.author,
          name: name,
          nameStyle: nameStyle,
          baseStyle: base,
          updatedLineStyle: updatedStyle,
          category: category,
          updatedLine: updatedLine,
        );
      },
    );
  }
}

/// True iff `updatedAt` looks like a real edit (not the initial create).
///
/// We treat `updatedAt == createdAt` (or a tiny server-side delta) as "no update".
bool beaconHasRealUpdate(
  Beacon beacon, {
  Duration tolerance = const Duration(seconds: 2),
}) {
  final created = beacon.createdAt.toUtc();
  final updated = beacon.updatedAt.toUtc();
  return updated.isAfter(created.add(tolerance));
}

/// Identity tile, title, optional status subtitle, and trailing overflow.
class BeaconCardHeaderRow extends StatelessWidget {
  const BeaconCardHeaderRow({
    required this.beacon,
    required this.menu,
    this.titleMaxLines = 2,
    this.displayTitle,
    this.identitySize = kBeaconCardHeaderIconSize,
    this.leading,
    this.onTitleBlockTap,
    this.titleStyle,
    this.phaseStatus,
    this.statusSemanticsIdentifier,
    super.key,
  });

  final Beacon beacon;
  final Widget menu;
  final int titleMaxLines;

  /// Optional surface-specific label (Posts use their root excerpt).
  final String? displayTitle;

  /// Passed to [BeaconIdentityTile] (inbox / My Work list cards use 40px).
  final double identitySize;

  /// Replaces the identity tile (a Post row shows its author, #864).
  final Widget? leading;

  /// When set, the title [Text] opens detail without wrapping the menu.
  final VoidCallback? onTitleBlockTap;

  /// Optional title style. Default is `Theme.of(context).textTheme.titleSmall`
  /// (inbox / My Work). Beacon detail passes `titleMedium` so the page subject
  /// outranks section cards.
  final TextStyle? titleStyle;

  /// Operational STATUS under the title (dual-tone when slot2 is set).
  final BeaconPhaseStatusPresentation? phaseStatus;

  /// Stable automation/accessibility identifier for the operational status.
  final String? statusSemanticsIdentifier;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final resolvedTitleStyle =
        titleStyle ??
        theme.textTheme.titleSmall!.copyWith(
          color: scheme.onSurface,
        );

    Widget titleBlock = Text(
      displayTitle ?? (beacon.title.isEmpty ? '—' : beacon.title),
      style: resolvedTitleStyle,
      maxLines: titleMaxLines,
      overflow: TextOverflow.ellipsis,
    );
    final onTap = onTitleBlockTap;
    if (onTap != null) {
      titleBlock = GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.translucent,
        child: titleBlock,
      );
    }

    final status = phaseStatus;
    final subtitle = status?.statusLine.trim() ?? '';
    Widget? statusText;
    if (status != null && subtitle.isNotEmpty) {
      statusText = TenturaStatusLine(
        slot1: status.slot1,
        slot2: status.slot2,
        slot1Tone: status.slot1Tone,
        slot2Tone: status.slot2Tone,
        overflow: TextOverflow.visible,
      );
      final statusIdentifier = statusSemanticsIdentifier;
      if (statusIdentifier != null) {
        statusText = Semantics(
          identifier: statusIdentifier,
          child: statusText,
        );
      }
    }
    final titleColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        titleBlock,
        if (subtitle.isNotEmpty && statusText != null) statusText,
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final omitFixedChrome =
            constraints.maxWidth.isFinite &&
            constraints.maxWidth <
                identitySize +
                    TenturaSpacing.iconTextGap +
                    kBeaconCardMenuSlotWidth +
                    _kBeaconCardMinInlineTextWidth;

        if (omitFixedChrome) {
          final showMenu =
              constraints.maxWidth.isFinite &&
              constraints.maxWidth >=
                  kBeaconCardMenuSlotWidth +
                      TenturaSpacing.iconTextGap +
                      _kBeaconCardMinInlineTextWidth;

          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: titleColumn),
              if (showMenu) ...[
                const SizedBox(width: TenturaSpacing.iconTextGap),
                SizedBox(
                  width: kBeaconCardMenuSlotWidth,
                  height: kBeaconCardMenuSlotHeight,
                  child: Align(
                    alignment: AlignmentDirectional.topEnd,
                    child: menu,
                  ),
                ),
              ],
            ],
          );
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            leading ??
                BeaconIdentityTile(
                  beacon: beacon,
                  size: identitySize,
                  semanticsIncludeTitle: false,
                ),
            const SizedBox(width: TenturaSpacing.iconTextGap),
            Expanded(child: titleColumn),
            SizedBox(
              width: kBeaconCardMenuSlotWidth,
              height: kBeaconCardMenuSlotHeight,
              child: Align(
                alignment: AlignmentDirectional.topEnd,
                child: menu,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Icon + child row for metadata strips (topic, help offers, insights).
///
/// Use [mainAxisSize] [MainAxisSize.max] with an [Expanded] child for a
/// full-width context line; default [MainAxisSize.min] fits [Wrap] children.
class BeaconCardMetaItem extends StatelessWidget {
  const BeaconCardMetaItem({
    required this.icon,
    required this.child,
    this.mainAxisSize = MainAxisSize.min,
    this.wrapText = false,
    this.iconSize,
    super.key,
  });

  final IconData icon;
  final Widget child;
  final MainAxisSize mainAxisSize;
  final bool wrapText;
  final double? iconSize;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: mainAxisSize,
      children: [
        Icon(
          icon,
          size: iconSize ?? (wrapText ? context.tt.inlineMetaIconSize : 16),
          color: scheme.onSurfaceVariant,
        ),
        SizedBox(width: context.tt.iconTextGap),
        if (wrapText || mainAxisSize == MainAxisSize.max)
          Flexible(child: child)
        else
          child,
      ],
    );
  }
}

String beaconCardCategoryLabel(Beacon beacon, L10n l10n) {
  final c = beacon.context.trim();
  return c.isEmpty ? l10n.inboxCategoryGeneral : c;
}
