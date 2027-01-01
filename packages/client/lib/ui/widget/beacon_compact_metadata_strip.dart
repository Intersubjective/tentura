import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_schedule.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/beacon_location_actions.dart';
import 'package:tentura/ui/util/beacon_schedule_presenter.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';
import 'package:tentura/ui/widget/beacon_hud_row_lead.dart';
import 'package:tentura/ui/widget/beacon_involved_people_face_pile.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

/// Compact people / schedule / location strip shared by My Work cards and beacon HUD.
class BeaconCompactMetadataStrip extends StatelessWidget {
  const BeaconCompactMetadataStrip({
    required this.beacon,
    required this.involvedProfiles,
    required this.currentUserId,
    this.helperCount,
    this.onFacePileTap,
    this.includeScheduleAndLocation = true,
    super.key,
  });

  final Beacon beacon;
  final List<Profile> involvedProfiles;
  final String currentUserId;

  /// Non-author helper total for face-pile overflow.
  final int? helperCount;
  final VoidCallback? onFacePileTap;

  /// When false, only the face pile is shown (beacon HUD defers schedule/location
  /// to dedicated metadata table rows).
  final bool includeScheduleAndLocation;

  static bool hasVisibleContent({
    required Beacon beacon,
    required List<Profile> involvedProfiles,
    bool includeScheduleAndLocation = true,
  }) {
    final hasPile = BeaconInvolvedPeopleFacePile.hasVisibleProfiles(
      author: beacon.author,
      involvedProfiles: involvedProfiles,
    );
    if (!includeScheduleAndLocation) return hasPile;
    final hasSchedule = beacon.hasScheduleDates;
    final hasLocation = beacon.coordinates?.isNotEmpty ?? false;
    return hasPile || hasSchedule || hasLocation;
  }

  /// The same schedule item without a shared width budget, for card logistics.
  static Widget inlineSchedule(Beacon beacon) => _ScheduleMeta(beacon: beacon);

  /// Whether a stored address or usable map point supplies a place label.
  static bool hasInlineLocation(Beacon beacon) =>
      (beacon.addressLabel?.trim().isNotEmpty ?? false) ||
      (beacon.coordinates?.isNotEmpty ?? false);

  /// The same place action with the full address, for wrapping card logistics.
  static Widget inlineLocation(Beacon beacon) => _LocationMeta(beacon: beacon);

  @override
  Widget build(BuildContext context) {
    if (!hasVisibleContent(
      beacon: beacon,
      involvedProfiles: involvedProfiles,
      includeScheduleAndLocation: includeScheduleAndLocation,
    )) {
      return const SizedBox.shrink();
    }

    final pile = BeaconInvolvedPeopleFacePile(
      author: beacon.author,
      involvedProfiles: involvedProfiles,
      helperCount: helperCount,
      currentUserId: currentUserId,
      onTap: onFacePileTap,
    );
    final hasPile = BeaconInvolvedPeopleFacePile.hasVisibleProfiles(
      author: beacon.author,
      involvedProfiles: involvedProfiles,
    );
    final hasSchedule = includeScheduleAndLocation && beacon.hasScheduleDates;
    final hasLocation =
        includeScheduleAndLocation && (beacon.coordinates?.isNotEmpty ?? false);

    if (!hasPile && !hasSchedule && !hasLocation) {
      return const SizedBox.shrink();
    }

    // A freshly forwarded Request can briefly lay out its My Work card while
    // the surrounding route settles at compact width. In that state this row
    // may receive less than one metadata avatar's width. A bare face pile is a
    // non-flex Row child and would report its intrinsic width, overflowing the
    // row; Align instead accepts the available width and constrains the pile.
    if (hasPile && !hasSchedule && !hasLocation) {
      return ClipRect(
        child: Align(
          alignment: Alignment.centerLeft,
          child: pile,
        ),
      );
    }

    return Row(
      children: [
        if (hasPile) pile,
        if (hasSchedule || hasLocation)
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final available = constraints.maxWidth;
                final both = hasSchedule && hasLocation;
                final gap = both ? kSpacingSmall : 0.0;
                // Icon + gap inside [_ScheduleMeta] / [BeaconCardMetaItem].
                const scheduleChrome =
                    _LocationMeta.metaIconSize + _LocationMeta.metaIconGap;
                final locationReserve = hasLocation
                    ? _LocationMeta.layoutExtent
                    : 0.0;
                // Only limit the date to make room for a place label. A
                // localized date with a year can exceed that shared budget.
                final dateRoom =
                    available - gap - locationReserve - scheduleChrome;
                final scheduleTextMax = both
                    ? dateRoom.clamp(0.0, _ScheduleMeta.textMaxWidth)
                    : dateRoom.clamp(0.0, available);
                final locationMax = hasLocation
                    ? (both
                          ? available - gap - scheduleChrome - scheduleTextMax
                          : available)
                    : 0.0;

                return Align(
                  alignment: Alignment.centerRight,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (hasSchedule)
                        Flexible(
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: _ScheduleMeta(
                              beacon: beacon,
                              maxTextWidth: scheduleTextMax,
                            ),
                          ),
                        ),
                      if (both) SizedBox(width: gap),
                      if (hasLocation)
                        _LocationMeta(
                          beacon: beacon,
                          maxWidth: locationMax,
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

class _ScheduleMeta extends StatelessWidget {
  const _ScheduleMeta({required this.beacon, this.maxTextWidth});

  /// Date budget when sharing the line with a location.
  static const double textMaxWidth = 160;

  final Beacon beacon;
  final double? maxTextWidth;

  @override
  Widget build(BuildContext context) => beaconScheduleNeedsLiveTimer(beacon)
      ? RelativeTimestampTicker(builder: _buildItem)
      : _buildItem(context);

  Widget _buildItem(BuildContext context) {
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final presentation = beaconSchedulePresentation(
      beacon: beacon,
      l10n: l10n,
    );
    if (presentation == null) {
      return const SizedBox.shrink();
    }

    final width = maxTextWidth;
    final baseStyle = width == null
        ? TenturaText.meta(context.tt.textMuted)
        : beaconCardUpdatedLineTextStyle(theme);
    final textStyle = TenturaText.withTabular(
      baseStyle.copyWith(
        color: presentation.urgent ? scheme.error : baseStyle.color,
      ),
    );
    // A year can exceed the shared budget beside a pin. Keep the date
    // complete by wrapping inside its share rather than dropping the year.
    final label = Text(presentation.visibleText, style: textStyle);
    return Semantics(
      label: presentation.semanticsLabel,
      child: ExcludeSemantics(
        child: BeaconCardMetaItem(
          icon: presentation.icon,
          iconSize: width == null ? kBeaconHudRowIconSize : null,
          wrapText: width == null,
          child: width == null
              ? label
              : ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: width),
                  child: label,
                ),
        ),
      ),
    );
  }
}

class _LocationMeta extends StatelessWidget {
  const _LocationMeta({
    required this.beacon,
    this.maxWidth,
  });

  final Beacon beacon;
  final double? maxWidth;

  static const double metaIconSize = 16;
  static const double metaIconGap = 4;

  /// Layout width for icon-only mode (tap target expands via [OverflowBox]).
  static const double layoutExtent = metaIconSize;
  static const double _minTapExtent = 44;

  static bool _rowFitsWidth({
    required String text,
    required TextStyle style,
    required double maxWidth,
    required TextDirection textDirection,
    required TextScaler textScaler,
  }) {
    if (!maxWidth.isFinite || maxWidth <= 0) {
      return false;
    }
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      maxLines: 1,
      textDirection: textDirection,
      textScaler: textScaler,
    )..layout();
    return metaIconSize + metaIconGap + painter.width <= maxWidth;
  }

  @override
  Widget build(BuildContext context) {
    final canOpenMap = beacon.coordinates?.isNotEmpty ?? false;
    final width = maxWidth;
    if (!canOpenMap &&
        (width != null ||
            !BeaconCompactMetadataStrip.hasInlineLocation(beacon))) {
      return const SizedBox.shrink();
    }

    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final baseStyle = width == null
        ? TenturaText.meta(context.tt.textMuted)
        : beaconCardUpdatedLineTextStyle(theme);
    final address = beacon.addressLabel;
    final displayLabel = address == null || address.trim().isEmpty
        ? l10n.beaconCardLocationSet
        : address;
    final semanticsLabel = l10n.beaconCardLocationSemantics(displayLabel);

    final textDirection = Directionality.of(context);
    final tapRadius = BorderRadius.circular(TenturaRadii.cardDense);
    final showIconOnly =
        width != null &&
        width.isFinite &&
        width > 0 &&
        !_rowFitsWidth(
          text: displayLabel,
          style: baseStyle,
          maxWidth: width,
          textDirection: textDirection,
          textScaler: MediaQuery.textScalerOf(context),
        );

    Widget child;
    if (showIconOnly) {
      // Layout stays icon-sized so schedule+pin fit one row; hit target is 44×44
      // overflowing into adjacent whitespace (clipBehavior: Clip.none on parents).
      child = SizedBox(
        width: layoutExtent,
        height: layoutExtent,
        child: OverflowBox(
          minWidth: _minTapExtent,
          maxWidth: _minTapExtent,
          minHeight: _minTapExtent,
          maxHeight: _minTapExtent,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: () => showBeaconLocationActions(context, beacon),
              borderRadius: tapRadius,
              child: Center(
                child: Icon(
                  TenturaIcons.location,
                  size: metaIconSize,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      );
    } else {
      final item = BeaconCardMetaItem(
        icon: TenturaIcons.location,
        wrapText: width == null,
        child: Text(
          displayLabel,
          style: baseStyle,
          maxLines: width == null ? null : 1,
          overflow: width == null ? TextOverflow.visible : TextOverflow.clip,
        ),
      );
      child = canOpenMap
          ? InkWell(
              onTap: () => showBeaconLocationActions(context, beacon),
              borderRadius: tapRadius,
              child: item,
            )
          : item;
    }

    return Semantics(
      button: canOpenMap,
      label: semanticsLabel,
      child: ExcludeSemantics(child: child),
    );
  }
}
