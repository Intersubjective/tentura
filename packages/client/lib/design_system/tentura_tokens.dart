import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import 'tentura_colors.dart';
import 'tentura_radii.dart';
import 'tentura_spacing.dart';
import 'tentura_window_class.dart';

/// Tentura-specific tokens (operational UI) not covered well by [ColorScheme] alone.
@immutable
class TenturaTokens extends ThemeExtension<TenturaTokens> {
  const TenturaTokens({
    required this.bg,
    required this.card,
    required this.inset,
    required this.insetStrong,
    required this.frame,
    required this.navSurface,
    required this.navDivider,
    required this.paneBorder,
    required this.divider,
    required this.chipInCard,
    required this.chipInCardBorder,
    required this.photoHairline,
    required this.icon,
    required this.outline,
    required this.outlineVariant,
    required this.addTagOutline,
    required this.selection,
    required this.onSelection,
    required this.attention,
    required this.onAttention,
    required this.attentionContainer,
    required this.onAttentionContainer,
    required this.attentionInset,
    required this.attentionInsetBorder,
    required this.attentionCounter,
    required this.onAttentionCounter,
    required this.neutralCounter,
    required this.onNeutralCounter,
    required this.finishedTile,
    required this.onFinishedTile,
    required this.text,
    required this.textMuted,
    required this.textFaint,
    required this.graphEdgePath,
    required this.graphPhantomAccent,
    required this.info,
    required this.good,
    required this.goodContainer,
    required this.onGoodContainer,
    required this.warn,
    required this.danger,
    required this.skyBorder,
    required this.cardRadius,
    required this.buttonRadius,
    required this.avatarSize,
    required this.iconSize,
    required this.buttonHeight,
    required this.metadataAvatarSize,
    required this.avatarTinySize,
    required this.appBarHeight,
    required this.appBarTwoLineHeight,
    required this.bottomNavHeight,
    required this.contentMaxWidth,
    required this.chatWideWidth,
    required this.chatColumnMaxWidth,
    required this.bubbleMinWidth,
    required this.bubbleRadiusLarge,
    required this.bubbleRadiusSmall,
    required this.avatarGutter,
    required this.bubbleFarGutter,
    required this.mediaMaxWidth,
    required this.albumGridGap,
    required this.cardPadding,
    required this.cardGap,
    required this.screenHPadding,
    required this.bubbleRowTop,
    required this.rowGap,
    required this.sectionGap,
    required this.iconTextGap,
    required this.avatarTextGap,
    required this.tightGap,
    required this.listRowPadding,
    required this.searchBarHeight,
    required this.searchBarRadius,
    required this.unreadDotSize,
    required this.graphPersonContextWidth,
    required this.graphPersonContextCompactMaxHeightFraction,
    required this.graphLegendMaxHeightFractionCompact,
    required this.graphLegendMaxHeightFractionWide,
    required this.graphLabelMaxWidthPerson,
    required this.graphLabelMaxWidthRequest,
    required this.tabCompactWidth,
    required this.fieldTopChromeMaxFraction,
    required this.fieldFindResultsMaxHeight,
    required this.fieldSheetPeekFraction,
    required this.fieldSheetMinMapHeight,
    required this.fieldSheetDragHandleWidth,
    required this.fieldSheetDragHandleHeight,
    required this.fieldSheetDragHandleHitSize,
    required this.fieldUnreadGlowSpread,
    required this.fieldUnreadGlowAlphaDark,
    required this.fieldUnreadGlowAlphaLight,
    required this.fieldTagHullLiftElevation,
    this.avatarBigSize = _compactAvatarBigSize,
  });

  final Color bg;
  final Color card;
  final Color inset;
  final Color insetStrong;
  final Color frame;
  final Color navSurface;
  final Color navDivider;
  final Color paneBorder;
  final Color divider;
  final Color chipInCard;
  final Color chipInCardBorder;
  final Color photoHairline;
  final Color icon;
  final Color outline;
  final Color outlineVariant;
  final Color addTagOutline;
  final Color selection;
  final Color onSelection;
  final Color attention;
  final Color onAttention;
  final Color attentionContainer;
  final Color onAttentionContainer;
  final Color attentionInset;
  final Color attentionInsetBorder;
  final Color attentionCounter;
  final Color onAttentionCounter;
  final Color neutralCounter;
  final Color onNeutralCounter;
  final Color finishedTile;
  final Color onFinishedTile;
  Color get surface => card;
  Color get border => divider;
  Color get borderSubtle => divider;

  final Color text;
  final Color textMuted;
  final Color textFaint;

  /// Constellation / graph person-path edge stroke (tier-1/2/stub).
  final Color graphEdgePath;
  final Color graphPhantomAccent;

  /// Violet badge for the event that a Request has enough help.
  Color get eventEnoughHelp => graphPhantomAccent;

  /// Info / mine / edit (sky family).
  final Color info;
  final Color good;
  final Color goodContainer;
  final Color onGoodContainer;
  final Color warn;
  final Color danger;

  /// Bordered command button outline (sky-tinted).
  final Color skyBorder;

  /// Border tone for transient attention and changed-field emphasis.
  Color get attentionHighlight => attentionContainer;

  final double cardRadius;
  final double buttonRadius;
  final double avatarSize;
  final double avatarBigSize;
  final double iconSize;

  /// Minimum visual height. Components provide their own interactive target.
  final double buttonHeight;
  final double metadataAvatarSize;

  /// Small avatar diameter (facepiles, metadata rows). Alias for [metadataAvatarSize].
  double get avatarSizeSmall => metadataAvatarSize;

  final double avatarTinySize;
  final double appBarHeight;

  /// Toolbar height for a title that may wrap to two `titleLarge` lines.
  final double appBarTwoLineHeight;
  final double bottomNavHeight;

  // Minimum visual sizes shared by all window classes.
  double get buttonHPadding => 24;
  double get buttonHPaddingCompact => 16;
  double get filterChipHeight => 32;
  double get tagHeight => 24;

  /// A tag chip that is a control of the screen (Material 3 chip height).
  double get largeTagHeight => 32;
  double get statusPillHeight => 24;
  double get counterPillHeight => 20;
  double get counterPillMinWidth => 20;
  double get counterPillHPadding => 6;
  double get tabHeight => 48;
  double get railWidth => 88;
  double get extendedRailWidth => 220;
  Size get navIndicatorSize => const Size(56, 32);
  double get railFabSize => 56;
  double get activityRowThumbnailSize => 48;
  double get activityAuthorAvatarSize => 20;
  double get eventAvatarSize => 32;
  double get thumbnailSize => 64;
  double get categoryTileSize => 44;

  /// Leading media slot of Requests list cards: a cropped photo fills it, a
  /// [categoryTileSize] glyph sits centred in it.
  double get compactMediaSlotSize => 56;
  double get controlIconSize => 20;
  double get inlineMetaIconSize => 18;
  double get roomSystemIconSize => 14;
  double get listRowHeight => 72;
  double get settingRowHeight => 56;

  /// A wide opened Post or Request: the chat and its details side by side,
  /// one centred frame shared with the top bar over it.
  double get chatPanesMaxWidth =>
      TenturaSpacing.readingMaxWidth +
      TenturaSpacing.supportingPaneWidth +
      sectionGap * 2;

  double get listPaneWidth => TenturaSpacing.listPaneWidth;

  static const double _rowAvatarSize = 40;
  static const double _compactAvatarBigSize = 104;
  static const double _navigationIconSize = 24;
  static const double _buttonVisualHeight = 40;
  static const double _stackAvatarSize = 24;
  static const double _compactAppBarHeight = 56;
  static const double _twoLineAppBarHeight = 80;
  static const double _bottomNavigationHeight = 80;

  /// When non-null, root content is constrained (desktop / tablet). `null` = full width.
  final double? contentMaxWidth;

  /// Chat panel width at which room surfaces switch to a centered column.
  final double chatWideWidth;

  /// Max width for the centered room-chat column in wide chat mode.
  final double chatColumnMaxWidth;

  /// Minimum text/media content width for message bubbles.
  final double bubbleMinWidth;

  final double bubbleRadiusLarge;
  final double bubbleRadiusSmall;

  /// Incoming message avatar strip width, kept even when the avatar is hidden.
  final double avatarGutter;

  /// Far-side gutter for outgoing message bubbles.
  ///
  /// Compact uses [TenturaSpacing.screenH] so outgoing bubbles hug the right edge;
  /// regular/expanded keep the wider Telegram-style far margin (56) on the left side.
  final double bubbleFarGutter;

  /// Max content width for media and poll bubbles.
  final double mediaMaxWidth;

  /// Gap for compact album/grid media arrangements.
  final double albumGridGap;

  final EdgeInsets cardPadding;
  final double cardGap;
  final double screenHPadding;

  /// Gap between disconnected bubbles in the same list.
  final double bubbleRowTop;

  /// Gap between bubble and avatar / metadata in the list.
  final double rowGap;
  final double sectionGap;
  final double iconTextGap;
  final double avatarTextGap;

  /// Hairline nudge between tightly-related stacked lines. Fixed across classes.
  final double tightGap;

  /// Dense list-row padding (Updates feed). Start/end follow screen vs row gap.
  final EdgeInsets listRowPadding;

  final double searchBarHeight;
  final double searchBarRadius;

  /// Unread glyph badge diameter. Fixed across [WindowClass].
  final double unreadDotSize;

  /// Trust-graph person context panel width on regular/expanded layouts.
  final double graphPersonContextWidth;

  /// Max height fraction for the compact bottom person context card.
  final double graphPersonContextCompactMaxHeightFraction;

  /// Max height for an expanded graph/Field legend on a phone: scroll inside
  /// the cap so the map stays usable (#1042).
  final double graphLegendMaxHeightFractionCompact;

  /// Max height fraction for an expanded legend on regular and wide layouts.
  final double graphLegendMaxHeightFractionWide;

  /// Max outer width for a Constellation person label plate (viewport px at scale 1).
  final double graphLabelMaxWidthPerson;

  /// Max outer width for a Constellation Request label plate (viewport px at scale 1).
  final double graphLabelMaxWidthRequest;

  /// Fixed width for icon-only compact tabs at the end of a tab row.
  final double tabCompactWidth;

  /// Max height fraction for Field chrome above the map (notices, tags, tag view).
  final double fieldTopChromeMaxFraction;

  /// Max height for tag-view find results (about three dense list rows).
  final double fieldFindResultsMaxHeight;

  /// Field map context sheet peek height as a fraction of the map stack height.
  final double fieldSheetPeekFraction;

  /// Item previews have a header, an author and a footer at their first stop.
  double get fieldItemPreviewPeekFraction => 0.78;

  /// Minimum map strip kept visible when the Field context sheet is expanded.
  final double fieldSheetMinMapHeight;

  /// M3 drag-handle pill width on the Field context sheet (visual).
  final double fieldSheetDragHandleWidth;

  /// M3 drag-handle pill height on the Field context sheet (visual).
  final double fieldSheetDragHandleHeight;

  /// Touch/keyboard target around the Field context sheet drag handle.
  final double fieldSheetDragHandleHitSize;

  /// Ambient unread glow radius as a multiple of the node body radius (#256).
  final double fieldUnreadGlowSpread;

  /// Peak alpha of the unread glow sprite on dark theme ([BlendMode.plus]).
  final double fieldUnreadGlowAlphaDark;

  /// Peak alpha of the unread glow sprite on light theme (normal blend).
  final double fieldUnreadGlowAlphaLight;

  /// Shadow elevation (dp) of a tag hull a press and hold lifted (#1021);
  /// Material 3 elevation level 2.
  final double fieldTagHullLiftElevation;

  /// Light preset (compact density); colours from [TenturaColorPalette.light].
  static final TenturaTokens light = TenturaTokens.fromPalette(
    TenturaColorPalette.light,
  );

  /// Dark preset (compact density); colours from [TenturaColorPalette.dark].
  static final TenturaTokens dark = TenturaTokens.fromPalette(
    TenturaColorPalette.dark,
  );

  /// Compact-density tokens whose colours come from [p].
  factory TenturaTokens.fromPalette(TenturaColorPalette p) => TenturaTokens(
    bg: p.bg,
    card: p.card,
    inset: p.inset,
    insetStrong: p.insetStrong,
    frame: p.frame,
    navSurface: p.navSurface,
    navDivider: p.navDivider,
    paneBorder: p.paneBorder,
    divider: p.divider,
    chipInCard: p.chipInCard,
    chipInCardBorder: p.chipInCardBorder,
    photoHairline: p.photoHairline,
    icon: p.icon,
    outline: p.outline,
    outlineVariant: p.outlineVariant,
    addTagOutline: p.addTagOutline,
    selection: p.selection,
    onSelection: p.onSelection,
    attention: p.attention,
    onAttention: p.onAttention,
    attentionContainer: p.attentionContainer,
    onAttentionContainer: p.onAttentionContainer,
    attentionInset: p.attentionInset,
    attentionInsetBorder: p.attentionInsetBorder,
    attentionCounter: p.attentionCounter,
    onAttentionCounter: p.onAttentionCounter,
    neutralCounter: p.neutralCounter,
    onNeutralCounter: p.onNeutralCounter,
    finishedTile: p.finishedTile,
    onFinishedTile: p.onFinishedTile,
    text: p.text,
    textMuted: p.textMuted,
    textFaint: p.textFaint,
    graphEdgePath: p.graphEdgePath,
    graphPhantomAccent: p.graphPhantomAccent,
    info: p.info,
    good: p.good,
    goodContainer: p.goodContainer,
    onGoodContainer: p.onGoodContainer,
    warn: p.warn,
    danger: p.danger,
    skyBorder: p.brandBorder,
    cardRadius: TenturaRadii.card,
    buttonRadius: TenturaRadii.button,
    avatarSize: _rowAvatarSize,
    iconSize: _navigationIconSize,
    buttonHeight: _buttonVisualHeight,
    metadataAvatarSize: _stackAvatarSize,
    avatarTinySize: 18,
    appBarHeight: _compactAppBarHeight,
    appBarTwoLineHeight: _twoLineAppBarHeight,
    bottomNavHeight: _bottomNavigationHeight,
    contentMaxWidth: null,
    chatWideWidth: 840,
    chatColumnMaxWidth: 720,
    bubbleMinWidth: 160,
    bubbleRadiusLarge: 16,
    bubbleRadiusSmall: 6,
    avatarGutter: 40,
    bubbleFarGutter: 56,
    mediaMaxWidth: 520,
    albumGridGap: 4,
    cardPadding: TenturaSpacing.cardPaddingAll,
    cardGap: TenturaSpacing.cardGap,
    screenHPadding: TenturaSpacing.screenH,
    bubbleRowTop: 6,
    rowGap: TenturaSpacing.rowGap,
    sectionGap: TenturaSpacing.sectionGap,
    iconTextGap: TenturaSpacing.iconTextGap,
    avatarTextGap: TenturaSpacing.avatarTextGap,
    tightGap: TenturaSpacing.tight,
    listRowPadding: TenturaSpacing.listRowPadding,
    searchBarHeight: TenturaSpacing.searchBar,
    searchBarRadius: TenturaRadii.searchBar,
    unreadDotSize: TenturaSpacing.unreadDot,
    graphPersonContextWidth: 320,
    graphPersonContextCompactMaxHeightFraction: 0.42,
    graphLegendMaxHeightFractionCompact: 0.40,
    graphLegendMaxHeightFractionWide: 0.55,
    graphLabelMaxWidthPerson: 120,
    graphLabelMaxWidthRequest: 144,
    tabCompactWidth: TenturaSpacing.tabCompact,
    fieldTopChromeMaxFraction: 0.40,
    fieldFindResultsMaxHeight: 144,
    fieldSheetPeekFraction: 0.45,
    fieldSheetMinMapHeight: 144,
    fieldSheetDragHandleWidth: 32,
    fieldSheetDragHandleHeight: 4,
    fieldSheetDragHandleHitSize: 48,
    fieldUnreadGlowSpread: 2.15,
    fieldUnreadGlowAlphaDark: 0.34,
    fieldUnreadGlowAlphaLight: 0.48,
    fieldTagHullLiftElevation: 3,
  );

  /// Mine / secondary info on cards (sky-tinted border emphasis).
  Color get borderMine => skyBorder;

  /// Layout metrics for [windowClass], preserving the base colors and radii.
  TenturaTokens applyWindowClass(WindowClass windowClass) {
    final compact = windowClass == WindowClass.compact;
    final expanded = windowClass == WindowClass.expanded;
    return copyWith(
      avatarSize: _rowAvatarSize,
      avatarBigSize: compact ? _compactAvatarBigSize : 120,
      iconSize: _navigationIconSize,
      buttonHeight: _buttonVisualHeight,
      metadataAvatarSize: _stackAvatarSize,
      avatarTinySize: expanded ? 20 : 18,
      appBarHeight: compact ? _compactAppBarHeight : 64,
      appBarTwoLineHeight: _twoLineAppBarHeight,
      bottomNavHeight: _bottomNavigationHeight,
      contentMaxWidth: compact ? null : 720,
      refreshContentMaxWidth: true,
      chatWideWidth: 840,
      chatColumnMaxWidth: 720,
      bubbleMinWidth: 160,
      bubbleRadiusLarge: 16,
      bubbleRadiusSmall: 6,
      avatarGutter: 40,
      // In compact layouts the outgoing bubble aligns to the page gutter.
      bubbleFarGutter: compact ? TenturaSpacing.screenH : 56,
      mediaMaxWidth: expanded ? 640 : 520,
      albumGridGap: 4,
      cardPadding: TenturaSpacing.cardPaddingAll,
      cardGap: TenturaSpacing.cardGap,
      screenHPadding: switch (windowClass) {
        WindowClass.compact => TenturaSpacing.screenH,
        WindowClass.regular => 24,
        WindowClass.expanded => 32,
      },
      bubbleRowTop: 6,
      rowGap: TenturaSpacing.rowGap,
      sectionGap: TenturaSpacing.sectionGap,
      iconTextGap: TenturaSpacing.iconTextGap,
      avatarTextGap: TenturaSpacing.avatarTextGap,
      tightGap: TenturaSpacing.tight,
      listRowPadding: TenturaSpacing.listRowPadding,
      searchBarHeight: TenturaSpacing.searchBar,
      searchBarRadius: TenturaRadii.searchBar,
      unreadDotSize: TenturaSpacing.unreadDot,
      tabCompactWidth: compact
          ? TenturaSpacing.tabCompact
          : TenturaSpacing.tabCompactWide,
    );
  }

  @override
  TenturaTokens copyWith({
    Color? bg,
    Color? surface,
    Color? card,
    Color? inset,
    Color? insetStrong,
    Color? frame,
    Color? navSurface,
    Color? navDivider,
    Color? paneBorder,
    Color? divider,
    Color? chipInCard,
    Color? chipInCardBorder,
    Color? photoHairline,
    Color? icon,
    Color? outline,
    Color? outlineVariant,
    Color? addTagOutline,
    Color? selection,
    Color? onSelection,
    Color? attention,
    Color? onAttention,
    Color? attentionContainer,
    Color? onAttentionContainer,
    Color? attentionInset,
    Color? attentionInsetBorder,
    Color? attentionCounter,
    Color? onAttentionCounter,
    Color? neutralCounter,
    Color? onNeutralCounter,
    Color? finishedTile,
    Color? onFinishedTile,
    Color? border,
    Color? borderSubtle,
    Color? text,
    Color? textMuted,
    Color? textFaint,
    Color? graphEdgePath,
    Color? graphPhantomAccent,
    Color? info,
    Color? good,
    Color? goodContainer,
    Color? onGoodContainer,
    Color? warn,
    Color? danger,
    Color? skyBorder,
    Color? attentionHighlight,
    double? cardRadius,
    double? buttonRadius,
    double? avatarSize,
    double? avatarBigSize,
    double? iconSize,
    double? buttonHeight,
    double? metadataAvatarSize,
    double? avatarTinySize,
    double? appBarHeight,
    double? appBarTwoLineHeight,
    double? bottomNavHeight,
    double? contentMaxWidth,
    double? chatWideWidth,
    double? chatColumnMaxWidth,
    double? bubbleMinWidth,
    double? bubbleRadiusLarge,
    double? bubbleRadiusSmall,
    double? avatarGutter,
    double? bubbleFarGutter,
    double? mediaMaxWidth,
    double? albumGridGap,
    bool refreshContentMaxWidth = false,
    EdgeInsets? cardPadding,
    double? cardGap,
    double? screenHPadding,
    double? bubbleRowTop,
    double? rowGap,
    double? sectionGap,
    double? iconTextGap,
    double? avatarTextGap,
    double? tightGap,
    EdgeInsets? listRowPadding,
    double? searchBarHeight,
    double? searchBarRadius,
    double? unreadDotSize,
    double? graphPersonContextWidth,
    double? graphPersonContextCompactMaxHeightFraction,
    double? graphLegendMaxHeightFractionCompact,
    double? graphLegendMaxHeightFractionWide,
    double? graphLabelMaxWidthPerson,
    double? graphLabelMaxWidthRequest,
    double? tabCompactWidth,
    double? fieldTopChromeMaxFraction,
    double? fieldFindResultsMaxHeight,
    double? fieldSheetPeekFraction,
    double? fieldSheetMinMapHeight,
    double? fieldSheetDragHandleWidth,
    double? fieldSheetDragHandleHeight,
    double? fieldSheetDragHandleHitSize,
    double? fieldUnreadGlowSpread,
    double? fieldUnreadGlowAlphaDark,
    double? fieldUnreadGlowAlphaLight,
    double? fieldTagHullLiftElevation,
  }) {
    return TenturaTokens(
      bg: bg ?? this.bg,
      card: card ?? surface ?? this.card,
      inset: inset ?? this.inset,
      insetStrong: insetStrong ?? this.insetStrong,
      frame: frame ?? this.frame,
      navSurface: navSurface ?? this.navSurface,
      navDivider: navDivider ?? this.navDivider,
      paneBorder: paneBorder ?? this.paneBorder,
      divider: divider ?? border ?? borderSubtle ?? this.divider,
      chipInCard: chipInCard ?? this.chipInCard,
      chipInCardBorder: chipInCardBorder ?? this.chipInCardBorder,
      photoHairline: photoHairline ?? this.photoHairline,
      icon: icon ?? this.icon,
      outline: outline ?? this.outline,
      outlineVariant: outlineVariant ?? this.outlineVariant,
      addTagOutline: addTagOutline ?? this.addTagOutline,
      selection: selection ?? this.selection,
      onSelection: onSelection ?? this.onSelection,
      attention: attention ?? this.attention,
      onAttention: onAttention ?? this.onAttention,
      attentionContainer:
          attentionContainer ?? attentionHighlight ?? this.attentionContainer,
      onAttentionContainer: onAttentionContainer ?? this.onAttentionContainer,
      attentionInset: attentionInset ?? this.attentionInset,
      attentionInsetBorder: attentionInsetBorder ?? this.attentionInsetBorder,
      attentionCounter: attentionCounter ?? this.attentionCounter,
      onAttentionCounter: onAttentionCounter ?? this.onAttentionCounter,
      neutralCounter: neutralCounter ?? this.neutralCounter,
      onNeutralCounter: onNeutralCounter ?? this.onNeutralCounter,
      finishedTile: finishedTile ?? this.finishedTile,
      onFinishedTile: onFinishedTile ?? this.onFinishedTile,
      text: text ?? this.text,
      textMuted: textMuted ?? this.textMuted,
      textFaint: textFaint ?? this.textFaint,
      graphEdgePath: graphEdgePath ?? this.graphEdgePath,
      graphPhantomAccent: graphPhantomAccent ?? this.graphPhantomAccent,
      info: info ?? this.info,
      good: good ?? this.good,
      goodContainer: goodContainer ?? this.goodContainer,
      onGoodContainer: onGoodContainer ?? this.onGoodContainer,
      warn: warn ?? this.warn,
      danger: danger ?? this.danger,
      skyBorder: skyBorder ?? this.skyBorder,
      cardRadius: cardRadius ?? this.cardRadius,
      buttonRadius: buttonRadius ?? this.buttonRadius,
      avatarSize: avatarSize ?? this.avatarSize,
      avatarBigSize: avatarBigSize ?? this.avatarBigSize,
      iconSize: iconSize ?? this.iconSize,
      buttonHeight: buttonHeight ?? this.buttonHeight,
      metadataAvatarSize: metadataAvatarSize ?? this.metadataAvatarSize,
      avatarTinySize: avatarTinySize ?? this.avatarTinySize,
      appBarHeight: appBarHeight ?? this.appBarHeight,
      appBarTwoLineHeight: appBarTwoLineHeight ?? this.appBarTwoLineHeight,
      bottomNavHeight: bottomNavHeight ?? this.bottomNavHeight,
      contentMaxWidth: refreshContentMaxWidth
          ? contentMaxWidth
          : this.contentMaxWidth,
      chatWideWidth: chatWideWidth ?? this.chatWideWidth,
      chatColumnMaxWidth: chatColumnMaxWidth ?? this.chatColumnMaxWidth,
      bubbleMinWidth: bubbleMinWidth ?? this.bubbleMinWidth,
      bubbleRadiusLarge: bubbleRadiusLarge ?? this.bubbleRadiusLarge,
      bubbleRadiusSmall: bubbleRadiusSmall ?? this.bubbleRadiusSmall,
      avatarGutter: avatarGutter ?? this.avatarGutter,
      bubbleFarGutter: bubbleFarGutter ?? this.bubbleFarGutter,
      mediaMaxWidth: mediaMaxWidth ?? this.mediaMaxWidth,
      albumGridGap: albumGridGap ?? this.albumGridGap,
      cardPadding: cardPadding ?? this.cardPadding,
      cardGap: cardGap ?? this.cardGap,
      screenHPadding: screenHPadding ?? this.screenHPadding,
      bubbleRowTop: bubbleRowTop ?? this.bubbleRowTop,
      rowGap: rowGap ?? this.rowGap,
      sectionGap: sectionGap ?? this.sectionGap,
      iconTextGap: iconTextGap ?? this.iconTextGap,
      avatarTextGap: avatarTextGap ?? this.avatarTextGap,
      tightGap: tightGap ?? this.tightGap,
      listRowPadding: listRowPadding ?? this.listRowPadding,
      searchBarHeight: searchBarHeight ?? this.searchBarHeight,
      searchBarRadius: searchBarRadius ?? this.searchBarRadius,
      unreadDotSize: unreadDotSize ?? this.unreadDotSize,
      graphPersonContextWidth:
          graphPersonContextWidth ?? this.graphPersonContextWidth,
      graphPersonContextCompactMaxHeightFraction:
          graphPersonContextCompactMaxHeightFraction ??
          this.graphPersonContextCompactMaxHeightFraction,
      graphLegendMaxHeightFractionCompact:
          graphLegendMaxHeightFractionCompact ??
          this.graphLegendMaxHeightFractionCompact,
      graphLegendMaxHeightFractionWide:
          graphLegendMaxHeightFractionWide ??
          this.graphLegendMaxHeightFractionWide,
      graphLabelMaxWidthPerson:
          graphLabelMaxWidthPerson ?? this.graphLabelMaxWidthPerson,
      graphLabelMaxWidthRequest:
          graphLabelMaxWidthRequest ?? this.graphLabelMaxWidthRequest,
      tabCompactWidth: tabCompactWidth ?? this.tabCompactWidth,
      fieldTopChromeMaxFraction:
          fieldTopChromeMaxFraction ?? this.fieldTopChromeMaxFraction,
      fieldFindResultsMaxHeight:
          fieldFindResultsMaxHeight ?? this.fieldFindResultsMaxHeight,
      fieldSheetPeekFraction:
          fieldSheetPeekFraction ?? this.fieldSheetPeekFraction,
      fieldSheetMinMapHeight:
          fieldSheetMinMapHeight ?? this.fieldSheetMinMapHeight,
      fieldSheetDragHandleWidth:
          fieldSheetDragHandleWidth ?? this.fieldSheetDragHandleWidth,
      fieldSheetDragHandleHeight:
          fieldSheetDragHandleHeight ?? this.fieldSheetDragHandleHeight,
      fieldSheetDragHandleHitSize:
          fieldSheetDragHandleHitSize ?? this.fieldSheetDragHandleHitSize,
      fieldUnreadGlowSpread:
          fieldUnreadGlowSpread ?? this.fieldUnreadGlowSpread,
      fieldUnreadGlowAlphaDark:
          fieldUnreadGlowAlphaDark ?? this.fieldUnreadGlowAlphaDark,
      fieldUnreadGlowAlphaLight:
          fieldUnreadGlowAlphaLight ?? this.fieldUnreadGlowAlphaLight,
      fieldTagHullLiftElevation:
          fieldTagHullLiftElevation ?? this.fieldTagHullLiftElevation,
    );
  }

  static double? _lerpMaxWidth(double? a, double? b, double t) {
    if (a == null && b == null) return null;
    if (a == null) return b;
    if (b == null) return a;
    return lerpDouble(a, b, t);
  }

  @override
  TenturaTokens lerp(ThemeExtension<TenturaTokens>? other, double t) {
    if (other is! TenturaTokens) return this;
    Color blend(Color from, Color to) => Color.lerp(from, to, t) ?? from;
    return TenturaTokens(
      bg: Color.lerp(bg, other.bg, t)!,
      card: blend(card, other.card),
      inset: blend(inset, other.inset),
      insetStrong: blend(insetStrong, other.insetStrong),
      frame: blend(frame, other.frame),
      navSurface: blend(navSurface, other.navSurface),
      navDivider: blend(navDivider, other.navDivider),
      paneBorder: blend(paneBorder, other.paneBorder),
      divider: blend(divider, other.divider),
      chipInCard: blend(chipInCard, other.chipInCard),
      chipInCardBorder: blend(chipInCardBorder, other.chipInCardBorder),
      photoHairline: blend(photoHairline, other.photoHairline),
      icon: blend(icon, other.icon),
      outline: blend(outline, other.outline),
      outlineVariant: blend(outlineVariant, other.outlineVariant),
      addTagOutline: blend(addTagOutline, other.addTagOutline),
      selection: blend(selection, other.selection),
      onSelection: blend(onSelection, other.onSelection),
      attention: blend(attention, other.attention),
      onAttention: blend(onAttention, other.onAttention),
      attentionContainer: blend(attentionContainer, other.attentionContainer),
      onAttentionContainer: blend(
        onAttentionContainer,
        other.onAttentionContainer,
      ),
      attentionInset: blend(attentionInset, other.attentionInset),
      attentionInsetBorder: blend(
        attentionInsetBorder,
        other.attentionInsetBorder,
      ),
      attentionCounter: blend(attentionCounter, other.attentionCounter),
      onAttentionCounter: blend(onAttentionCounter, other.onAttentionCounter),
      neutralCounter: blend(neutralCounter, other.neutralCounter),
      onNeutralCounter: blend(onNeutralCounter, other.onNeutralCounter),
      finishedTile: blend(finishedTile, other.finishedTile),
      onFinishedTile: blend(onFinishedTile, other.onFinishedTile),
      text: Color.lerp(text, other.text, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      textFaint: Color.lerp(textFaint, other.textFaint, t)!,
      graphEdgePath: Color.lerp(graphEdgePath, other.graphEdgePath, t)!,
      graphPhantomAccent:
          Color.lerp(graphPhantomAccent, other.graphPhantomAccent, t) ??
          graphPhantomAccent,
      info: Color.lerp(info, other.info, t)!,
      good: Color.lerp(good, other.good, t)!,
      goodContainer:
          Color.lerp(goodContainer, other.goodContainer, t) ?? goodContainer,
      onGoodContainer:
          Color.lerp(onGoodContainer, other.onGoodContainer, t) ??
          onGoodContainer,
      warn: Color.lerp(warn, other.warn, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      skyBorder: Color.lerp(skyBorder, other.skyBorder, t)!,
      cardRadius: lerpDouble(cardRadius, other.cardRadius, t)!,
      buttonRadius: lerpDouble(buttonRadius, other.buttonRadius, t)!,
      avatarSize: lerpDouble(avatarSize, other.avatarSize, t)!,
      avatarBigSize:
          lerpDouble(avatarBigSize, other.avatarBigSize, t) ?? avatarBigSize,
      iconSize: lerpDouble(iconSize, other.iconSize, t)!,
      buttonHeight: lerpDouble(buttonHeight, other.buttonHeight, t)!,
      metadataAvatarSize: lerpDouble(
        metadataAvatarSize,
        other.metadataAvatarSize,
        t,
      )!,
      avatarTinySize: lerpDouble(avatarTinySize, other.avatarTinySize, t)!,
      appBarHeight: lerpDouble(appBarHeight, other.appBarHeight, t)!,
      appBarTwoLineHeight: lerpDouble(
        appBarTwoLineHeight,
        other.appBarTwoLineHeight,
        t,
      )!,
      bottomNavHeight: lerpDouble(bottomNavHeight, other.bottomNavHeight, t)!,
      contentMaxWidth: _lerpMaxWidth(contentMaxWidth, other.contentMaxWidth, t),
      chatWideWidth: lerpDouble(chatWideWidth, other.chatWideWidth, t)!,
      chatColumnMaxWidth: lerpDouble(
        chatColumnMaxWidth,
        other.chatColumnMaxWidth,
        t,
      )!,
      bubbleMinWidth: lerpDouble(bubbleMinWidth, other.bubbleMinWidth, t)!,
      bubbleRadiusLarge: lerpDouble(
        bubbleRadiusLarge,
        other.bubbleRadiusLarge,
        t,
      )!,
      bubbleRadiusSmall: lerpDouble(
        bubbleRadiusSmall,
        other.bubbleRadiusSmall,
        t,
      )!,
      avatarGutter: lerpDouble(avatarGutter, other.avatarGutter, t)!,
      bubbleFarGutter: lerpDouble(
        bubbleFarGutter,
        other.bubbleFarGutter,
        t,
      )!,
      mediaMaxWidth: lerpDouble(mediaMaxWidth, other.mediaMaxWidth, t)!,
      albumGridGap: lerpDouble(albumGridGap, other.albumGridGap, t)!,
      cardPadding: EdgeInsets.lerp(cardPadding, other.cardPadding, t)!,
      cardGap: lerpDouble(cardGap, other.cardGap, t)!,
      screenHPadding: lerpDouble(screenHPadding, other.screenHPadding, t)!,
      bubbleRowTop: lerpDouble(bubbleRowTop, other.bubbleRowTop, t)!,
      rowGap: lerpDouble(rowGap, other.rowGap, t)!,
      sectionGap: lerpDouble(sectionGap, other.sectionGap, t)!,
      iconTextGap: lerpDouble(iconTextGap, other.iconTextGap, t)!,
      avatarTextGap: lerpDouble(avatarTextGap, other.avatarTextGap, t)!,
      tightGap: lerpDouble(tightGap, other.tightGap, t)!,
      listRowPadding: EdgeInsets.lerp(listRowPadding, other.listRowPadding, t)!,
      searchBarHeight: lerpDouble(searchBarHeight, other.searchBarHeight, t)!,
      searchBarRadius: lerpDouble(searchBarRadius, other.searchBarRadius, t)!,
      unreadDotSize: lerpDouble(unreadDotSize, other.unreadDotSize, t)!,
      graphPersonContextWidth: lerpDouble(
        graphPersonContextWidth,
        other.graphPersonContextWidth,
        t,
      )!,
      graphPersonContextCompactMaxHeightFraction: lerpDouble(
        graphPersonContextCompactMaxHeightFraction,
        other.graphPersonContextCompactMaxHeightFraction,
        t,
      )!,
      graphLegendMaxHeightFractionCompact: lerpDouble(
        graphLegendMaxHeightFractionCompact,
        other.graphLegendMaxHeightFractionCompact,
        t,
      )!,
      graphLegendMaxHeightFractionWide: lerpDouble(
        graphLegendMaxHeightFractionWide,
        other.graphLegendMaxHeightFractionWide,
        t,
      )!,
      graphLabelMaxWidthPerson: lerpDouble(
        graphLabelMaxWidthPerson,
        other.graphLabelMaxWidthPerson,
        t,
      )!,
      graphLabelMaxWidthRequest: lerpDouble(
        graphLabelMaxWidthRequest,
        other.graphLabelMaxWidthRequest,
        t,
      )!,
      tabCompactWidth: lerpDouble(tabCompactWidth, other.tabCompactWidth, t)!,
      fieldTopChromeMaxFraction: lerpDouble(
        fieldTopChromeMaxFraction,
        other.fieldTopChromeMaxFraction,
        t,
      )!,
      fieldFindResultsMaxHeight: lerpDouble(
        fieldFindResultsMaxHeight,
        other.fieldFindResultsMaxHeight,
        t,
      )!,
      fieldSheetPeekFraction: lerpDouble(
        fieldSheetPeekFraction,
        other.fieldSheetPeekFraction,
        t,
      )!,
      fieldSheetMinMapHeight: lerpDouble(
        fieldSheetMinMapHeight,
        other.fieldSheetMinMapHeight,
        t,
      )!,
      fieldSheetDragHandleWidth: lerpDouble(
        fieldSheetDragHandleWidth,
        other.fieldSheetDragHandleWidth,
        t,
      )!,
      fieldSheetDragHandleHeight: lerpDouble(
        fieldSheetDragHandleHeight,
        other.fieldSheetDragHandleHeight,
        t,
      )!,
      fieldSheetDragHandleHitSize: lerpDouble(
        fieldSheetDragHandleHitSize,
        other.fieldSheetDragHandleHitSize,
        t,
      )!,
      fieldUnreadGlowSpread: lerpDouble(
        fieldUnreadGlowSpread,
        other.fieldUnreadGlowSpread,
        t,
      )!,
      fieldUnreadGlowAlphaDark: lerpDouble(
        fieldUnreadGlowAlphaDark,
        other.fieldUnreadGlowAlphaDark,
        t,
      )!,
      fieldUnreadGlowAlphaLight: lerpDouble(
        fieldUnreadGlowAlphaLight,
        other.fieldUnreadGlowAlphaLight,
        t,
      )!,
      fieldTagHullLiftElevation: lerpDouble(
        fieldTagHullLiftElevation,
        other.fieldTagHullLiftElevation,
        t,
      )!,
    );
  }
}

/// Extension accessor for [TenturaTokens].
extension TenturaThemeX on BuildContext {
  TenturaTokens get tt => Theme.of(this).extension<TenturaTokens>()!;

  /// One-shot token read for lifecycles that cannot subscribe to [Theme]
  /// (e.g. provider create callbacks, [State.initState]).
  TenturaTokens get ttOnce =>
      findAncestorWidgetOfExactType<Theme>()!.data.extension<TenturaTokens>()!;
}
