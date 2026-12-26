import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_schedule.dart';
import 'package:tentura/features/my_work/domain/entity/my_work_card_view_model.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_last_event_row.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/beacon_hud_now_display.dart';
import 'package:tentura/ui/widget/beacon_compact_metadata_strip.dart';
import 'package:tentura/ui/widget/beacon_hud_metadata_composer.dart';
import 'package:tentura/ui/widget/beacon_hud_metadata_table.dart';
import 'package:tentura/ui/widget/beacon_hud_row_lead.dart';
import 'package:tentura/ui/widget/beacon_request_preview_identity.dart';

/// Request logistics, followed by any existing coordination HUD rows.
class MyWorkCardMetadataRow extends StatelessWidget {
  const MyWorkCardMetadataRow({
    required this.beacon,
    required this.viewModel,
    required this.currentUserId,
    this.preview,
    this.hidePeople = false,
    this.hideYou = false,
    this.hidePlaceAndTag = false,
    super.key,
  });

  final Beacon beacon;
  final MyWorkCardViewModel viewModel;
  final String currentUserId;

  /// A pin/edit preview belongs inside the flag row, not below the HUD.
  final Widget Function({required bool inFlag})? preview;

  /// When true, people/face-pile is omitted (shared preview already shows it).
  final bool hidePeople;

  /// When true, the YOU row is omitted: the card lists the same obligations
  /// as rows with their own CTAs right below.
  final bool hideYou;

  /// When true, the place and the tag stay on the Request itself; dates are
  /// always shown, a deadline matters in a list.
  final bool hidePlaceAndTag;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final logistics = <Widget>[
      if (beacon.hasScheduleDates)
        BeaconCompactMetadataStrip.inlineSchedule(beacon),
      if (!hidePlaceAndTag &&
          BeaconCompactMetadataStrip.hasInlineLocation(beacon))
        BeaconCompactMetadataStrip.inlineLocation(beacon),
      if (beacon.tags.firstOrNull case final tag? when !hidePlaceAndTag)
        TenturaMetaText('#$tag'),
    ];
    final now = myWorkDeskNowDisplay(
      L10n.of(context)!,
      beacon: beacon,
      roomCurrentLine: viewModel.roomCurrentLine,
      openBlockerTitle: viewModel.roomOpenBlockerTitle,
    );
    final showNow =
        !beacon.status.isFinished &&
        (!now.isPlaceholder || now.blockerText != null);
    final last = viewModel.lastActivityEvent;
    final inFlag =
        showNow &&
        last != null &&
        myWorkLastEventIsNowRowAttribution(last.event.type);
    final event = preview?.call(inFlag: inFlag);
    final keyline = beaconRequestPreviewTextStart(tt);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        BeaconHudMetadataTable(
          leadWidth: kBeaconHudRowIconSize + tt.iconTextGap,
          leadIconExtent: kBeaconHudRowIconSize,
          topGap: tt.rowGap,
          startInset: keyline,
          header: logistics.isEmpty
              ? null
              : Wrap(
                  spacing: TenturaSpacing.metaItemGap,
                  runSpacing: tt.tightGap,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: logistics,
                ),
          buildEntries: (rowWidth) => buildMyWorkHudMetadataEntries(
            context,
            rowWidth: rowWidth,
            nowDisplay: showNow ? now : null,
            nowAttribution: inFlag ? event : null,
            beacon: beacon,
            viewModel: viewModel,
            currentUserId: currentUserId,
            hideLastEventMetadata: true,
            hidePeople: hidePeople,
            hideYou: hideYou,
          ),
        ),
        if (!inFlag) ?event,
      ],
    );
  }
}
