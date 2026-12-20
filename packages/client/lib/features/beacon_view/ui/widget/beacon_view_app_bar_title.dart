import 'package:flutter/material.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_identity.dart';
import 'package:tentura/domain/entity/beacon_schedule.dart';
import 'package:tentura/features/capability/ui/widget/capability_requirement_tags.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/presenter/beacon_phase_presenter.dart';
import 'package:tentura/ui/util/beacon_location_actions.dart';
import 'package:tentura/ui/util/date_format.dart';
import 'package:tentura/ui/util/schedule_date_format.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';
import 'package:tentura/ui/widget/beacon_identity_tile.dart';
import 'package:tentura/ui/widget/beacon_image_gallery.dart';

/// The Request identity, shared by the member detail and visitor showcase.
class BeaconDetailHeader extends StatelessWidget {
  const BeaconDetailHeader({
    required this.beacon,
    required this.phaseStatus,
    this.singlePaneOverview = false,
    this.showAuthor = false,
    this.onAuthorTap,
    this.onTitleTap,
    this.trailing,
    super.key,
  });

  final Beacon beacon;
  final BeaconPhaseStatusPresentation phaseStatus;

  /// Makes the title a button (the split detail pane: back to Overview).
  final VoidCallback? onTitleTap;

  /// In member Overview the title expands and the gallery follows the HUD.
  final bool singlePaneOverview;
  final bool showAuthor;
  final VoidCallback? onAuthorTap;
  final Widget? trailing;

  BeaconImageGallery? get gallery => beacon.hasPicture
      ? BeaconImageGallery(beacon: beacon, collage: true)
      : null;

  Widget asSliver(BuildContext context) => SliverPadding(
    padding: EdgeInsetsDirectional.fromSTEB(
      context.tt.screenHPadding,
      context.tt.tightGap,
      context.tt.screenHPadding,
      // The following review panel or action card already has a top gap.
      singlePaneOverview ? 0 : context.tt.rowGap,
    ),
    sliver: SliverToBoxAdapter(child: this),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final metaStyle = TenturaText.bodySmall(tt.textMuted);
    final tags = resolveCapabilityRequirementTags(beacon.needs);
    final identity = beacon.identity;
    final hasPlace = beacon.coordinates?.isNotEmpty ?? false;
    final title = beacon.title.isEmpty ? l10n.beaconViewTitle : beacon.title;
    final status = Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: tt.iconTextGap,
      runSpacing: tt.tightGap,
      children: [
        TenturaStatusPill(phaseStatus.slot1, tone: phaseStatus.slot1Tone),
        if (beacon.statusChangedAt case final at?
            when beacon.status == BeaconStatus.closed)
          TenturaMetaText(
            '${l10n.beaconOutcomeClosed} · ${timeFormatHm(at, locale: l10n.localeName)}',
          )
        else if (phaseStatus.slot2 case final cue?)
          TenturaStatusText(
            cue,
            tone: phaseStatus.slot2Tone ?? phaseStatus.slot1Tone,
            maxLines: null,
          ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (trailing case final action?)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: status),
              SizedBox(width: tt.iconTextGap),
              action,
            ],
          )
        else
          status,
        SizedBox(height: tt.tightGap),
        Row(
          children: [
            if (identity is BeaconIdentitySymbol ||
                (!singlePaneOverview && identity is BeaconIdentityPhoto)) ...[
              ExcludeSemantics(
                child: BeaconIdentityTile(
                  beacon: beacon,
                  size: tt.avatarSizeSmall,
                ),
              ),
              SizedBox(width: tt.iconTextGap),
            ],
            Expanded(
              child: _RequestTitleButton(
                onTap: onTitleTap,
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: TenturaText.detailTitle(context),
                    maxLines: singlePaneOverview ? null : 3,
                    overflow: singlePaneOverview
                        ? TextOverflow.clip
                        : TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
          ],
        ),
        if (showAuthor)
          InkWell(
            onTap: onAuthorTap,
            borderRadius: BorderRadius.circular(tt.buttonRadius),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: kMinInteractiveDimension,
              ),
              child: Row(
                children: [
                  TenturaAvatar(
                    profile: beacon.author,
                    sizeBucket: TenturaAvatarSize.small,
                  ),
                  SizedBox(width: tt.avatarTextGap),
                  Flexible(
                    child: Text(
                      beacon.author.shownName,
                      style: TenturaText.bodySmall(tt.text),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (beacon.hasScheduleDates || hasPlace || tags.isNotEmpty) ...[
          SizedBox(height: tt.tightGap),
          Wrap(
            spacing: TenturaSpacing.metaItemGap,
            runSpacing: tt.tightGap,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (beacon.hasScheduleDates)
                BeaconCardMetaItem(
                  icon: Icons.event_outlined,
                  wrapText: true,
                  child: Text(
                    formatScheduleSummary(
                      beacon.startAt,
                      beacon.endAt,
                      deadlineDate: beacon.deadlineDate,
                      l10n: l10n,
                      now: DateTime.now(),
                    ),
                    style: metaStyle,
                  ),
                ),
              if (hasPlace)
                InkWell(
                  onTap: () => showBeaconLocationActions(context, beacon),
                  borderRadius: BorderRadius.circular(tt.buttonRadius),
                  child: BeaconCardMetaItem(
                    icon: Icons.location_on_outlined,
                    wrapText: true,
                    child: Text(
                      beaconHudLocationDisplayLabel(beacon, l10n),
                      style: metaStyle,
                    ),
                  ),
                ),
              if (tags.isNotEmpty)
                CapabilityRequirementTags(
                  tags: tags,
                  showHeading: false,
                  labelStyle: metaStyle,
                ),
            ],
          ),
        ],
        if (!singlePaneOverview)
          if (gallery case final photos?) ...[
            SizedBox(height: tt.rowGap),
            photos,
          ],
      ],
    );
  }
}

/// Single-pane Request toolbar title: the author's photo when there is one,
/// then the title on one ellipsized line (screen readers get it in full).
class BeaconViewToolbarTitle extends StatelessWidget {
  const BeaconViewToolbarTitle({required this.beacon, this.onTap, super.key});

  final Beacon beacon;

  /// Makes the whole title a button (single pane: back to Overview).
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final title = beacon.title.isEmpty
        ? L10n.of(context)!.beaconViewTitle
        : beacon.title;
    return _RequestTitleButton(
      onTap: onTap,
      child: Row(
        children: [
          if (beacon.author.hasAvatar) ...[
            ExcludeSemantics(
              child: TenturaAvatar.small(profile: beacon.author),
            ),
            SizedBox(width: tt.avatarTextGap),
          ],
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The Request title as one focusable button named by the title: tap, click,
/// Enter or Space run [onTap]. Without [onTap] the title is plain text.
class _RequestTitleButton extends StatelessWidget {
  const _RequestTitleButton({required this.onTap, required this.child});

  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tap = onTap;
    if (tap == null) return child;
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: tap,
          borderRadius: BorderRadius.circular(context.tt.buttonRadius),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: kMinInteractiveDimension,
            ),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              widthFactor: 1,
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}
