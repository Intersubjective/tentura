import 'package:flutter/material.dart';

/// Spacing and padding tokens for Tentura layouts.
abstract final class TenturaSpacing {
  static const double screenH = 16;
  static const double listTop = 8;
  static const double listBottom = 24;
  static const double cardPadding = 16;
  static const EdgeInsets chatBubblePadding = EdgeInsets.all(12);
  static const double chatBubbleMaxWidth = 480;
  static const double chatActionGap = 8;
  static const double cardGap = 12;
  static const double sectionGap = 24;
  static const double headingGap = 12;
  static const double rowGap = 12;
  static const double iconTextGap = 8;
  static const double metaItemGap = 12;
  static const double avatarTextGap = 12;
  static const double photoGap = 4;
  static const double statusPillHeight = 24;
  static const double statusPillDot = 6;
  static const double setupChipHeight = 28;
  static const double lifetimeBarHeight = 4;
  static const double topBarToTitle = 4;

  /// Request card header: lifecycle line to title, title to context line.
  static const double cardStatusToTitle = 4;
  static const double cardTitleToContext = 8;

  static const double row = rowGap;
  static const double section = sectionGap;
  static const double iconText = iconTextGap;
  static const double avatarText = avatarTextGap;

  /// Hairline nudge between tightly-related stacked lines (e.g. metadata rows).
  /// Fixed across window classes.
  static const double tight = 2;

  /// Stroke width of a keyboard focus ring drawn around a focused control
  /// (e.g. a map marker). Intentionally fixed — does not scale with the
  /// window class.
  static const double focusRing = 2;

  /// Minimum pointer target of a dense icon button, e.g. the chat hover
  /// toolbar (#456). Intentionally fixed — does not scale with the window
  /// class.
  static const double hoverActionTarget = 40;

  /// M3 search-field height on Updates and similar list screens.
  static const double searchBar = 48;

  /// Keeps the floating map overlay at the Material search bar's height.
  static const double locationSearchBar = 56;

  /// Minimum hit region for compact controls with their own gesture handler.
  static const BoxConstraints interactiveMinConstraints = BoxConstraints(
    minWidth: kMinInteractiveDimension,
    minHeight: kMinInteractiveDimension,
  );

  /// Readable measure for an empty-state explanation (≈ 45 characters).
  static const double emptyStateMaxWidth = 360;

  /// Material 3 fixed pane width for list and supporting panes (360 dp).
  static const double supportingPaneWidth = 360;

  /// Widest column of running text (Posts and their replies): longer lines
  /// are hard to follow on a wide window.
  static const double readingMaxWidth = 600;

  /// A composer in two columns: what is written, and its settings beside it.
  static const double composerContentMaxWidth = 1000;

  /// The Requests cards column, and the content of every other list beside a
  /// filter pane; wider cards are hard to read.
  static const double requestsColumnMaxWidth = 560;

  /// The filters left of a list on a wide window (`TenturaFilterPaneLayout`).
  static const double filterPaneWidth = 240;
  static const double filterPaneMinWidth = 192;

  /// The narrowest a list gets beside its filters; below it they go above.
  static const double filterPaneContentMinWidth = 480;

  static const double sharedSupportingMinWidth = 320;
  static const double ownProfileContentMaxWidth = 960;
  static const double otherProfileContentMaxWidth = 1040;

  /// Width of a dialog on regular and expanded windows (the Material 3
  /// maximum). Content that needs more room asks for it explicitly.
  static const double dialogMaxWidth = 560;

  /// Width of the list pane beside a detail.
  static const double listPaneWidth = 360;

  /// People split view only — wider than [listPaneWidth] so invite subtitles
  /// and names fit without changing the global list pane token (#1658).
  static const double peopleListPaneWidth = 420;

  /// Narrowest primary pane beside a supporting pane; below it the two
  /// stack into one column.
  static const double supportingPrimaryMinWidth = 560;

  /// Minimum Field body width for search results beside the map (result pane
  /// plus enough map for its default preview).
  static const double fieldSearchBesideMapMinWidth =
      supportingPaneWidth + supportingPrimaryMinWidth;

  /// From this body width an opened Request and an opened Post both show the
  /// chat and its details as two card panes, [row] apart; below it one column.
  static const double cardPanesMinWidth =
      supportingPrimaryMinWidth + supportingPaneWidth + row;

  /// Width of the fade over a horizontally scrolled row's edge where more
  /// content is hidden (e.g. the Field visibility chips, #659).
  static const double scrollEdgeFade = 32;

  /// Target measure for the three-line pinned-fact preview in Overview.
  static const double factPreviewWidth = 224;

  /// Minimum measure when all previews can fit side by side.
  static const double factPreviewMinWidth = 152;

  /// Always show this much of the next fact when previews overflow.
  static const double factPreviewPeek = 16;

  /// Unread indicator on a list-row leading glyph.
  static const double unreadDot = 10;

  /// Fixed width for icon-only compact tabs (e.g. People tab at row end).
  static const double tabCompact = 56;
  static const double quickActionTile = 56;

  /// [tabCompact] width on regular and expanded windows.
  static const double tabCompactWide = 64;

  static const double tabIndicatorHeight = 3;

  /// Compact Updates / record-list row: start screenH, vertical card, end row.
  static const EdgeInsets listRowPadding = EdgeInsets.fromLTRB(
    screenH,
    cardPadding,
    rowGap,
    cardPadding,
  );

  static const EdgeInsets screenHPadding = EdgeInsets.symmetric(
    horizontal: screenH,
  );
  static const EdgeInsets cardPaddingAll = EdgeInsets.all(cardPadding);
}
