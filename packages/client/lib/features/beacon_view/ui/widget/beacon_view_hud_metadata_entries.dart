import 'package:flutter/material.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/coordination/derive_beacon_coordination_phase.dart';
import 'package:tentura/domain/entity/coordination_responsibility.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_state.dart';
import 'package:tentura/features/beacon_view/ui/presenter/beacon_hud_author_action.dart';
import 'package:tentura/features/beacon_view/ui/presenter/beacon_phase_input_from_view_state.dart';
import 'package:tentura/features/beacon_view/ui/util/beacon_hud_derivation.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/beacon_you_presentation.dart';
import 'package:tentura/ui/widget/beacon_hud_metadata_table.dart';
import 'package:tentura/ui/widget/beacon_hud_row_lead.dart';
import 'package:tentura/ui/widget/beacon_you_responsibility_line.dart';
import 'package:tentura/ui/widget/hud_labeled_multiline.dart';

typedef BeaconHudPlanRowsBuilder =
    ({
      BeaconHudMetadataEntry? you,
      List<BeaconHudMetadataEntry> after,
    })
    Function({required bool systemOccupiesYou});

int _authorUnreviewedHelpOfferCount(
  BeaconViewState state, {
  required bool offerReviewInOverview,
}) => state.isBeaconMine && !offerReviewInOverview
    ? state.unansweredHelpOffersCount
    : 0;

/// What the Request asks of the viewer, for the YOU row and for the plan rows
/// that give way to it.
BeaconYouSituationInput beaconViewYouSituation(
  BeaconViewState state, {
  required bool offerReviewInOverview,
  required bool compactSurface,
}) {
  final responsibility =
      state.youResponsibility ??
      CoordinationResponsibility(beaconId: state.beacon.id);
  final phaseInput = beaconPhaseInputFromViewState(state);
  final phaseResult = deriveBeaconCoordinationPhase(phaseInput);
  return buildBeaconYouSituationInput(
    beacon: state.beacon,
    isAuthorOrSteward: state.isAuthorOrSteward,
    othersOpenCount: responsibility.othersOpenCount,
    compactSurface: compactSurface,
    hasRoomObligations: responsibility.hasAny,
    authorUnreviewedHelpOfferCount: _authorUnreviewedHelpOfferCount(
      state,
      offerReviewInOverview: offerReviewInOverview,
    ),
    viewerBlocked: shouldShowBlockedYouSegment(
      phaseResult: phaseResult,
      openBlocker: phaseInput.openBlocker,
      viewerUserId: state.myProfile.id,
      responsibility: responsibility,
    ),
    isAwaitingAuthorReview: viewerAwaitingAuthorHelpOfferReview(
      isAuthorOrSteward: state.isAuthorOrSteward,
      viewerHasActiveHelpOffer: state.isHelpOffered,
      viewerOfferAuthorResponse: state.myActiveHelpOffer?.coordinationResponse,
    ),
    rowHarmony: phaseResult.rowHarmony,
  );
}

List<BeaconHudMetadataEntry> buildBeaconViewHudMetadataEntries(
  BuildContext context, {
  required double rowWidth,
  required BeaconViewState state,
  VoidCallback? onEditNowLine,
  VoidCallback? onReviewAuthorOffers,
  bool offerReviewInOverview = false,
  BeaconHudPlanRowsBuilder? planRows,
  bool includeNow = true,
  String personalHint = '',
}) {
  final l10n = L10n.of(context)!;
  final tt = context.tt;
  final entries = <BeaconHudMetadataEntry>[];
  final beacon = state.beacon;
  final viewerId = state.myProfile.id;

  if (beacon.status == BeaconStatus.closed) return entries;

  final nowDisplay = beaconHudNowDisplay(l10n, state);

  if (includeNow) {
    entries.add(
      BeaconHudMetadataEntry(
        icon: BeaconHudRowIcons.now,
        semanticsLabel: l10n.beaconHudNowLabel,
        trailing: onEditNowLine != null
            ? hudNowRowEditButton(
                context: context,
                onEdit: onEditNowLine,
                editSemanticLabel: l10n.beaconHudEditNowLine,
              )
            : null,
        body: HudLabeledMultiline(
          leadingIcon: BeaconHudRowIcons.now,
          semanticsLabel: l10n.beaconHudNowLabel,
          text: nowDisplay.primaryText,
          subline: nowDisplay.blockerText,
          mutedColor: tt.textMuted,
          isPlaceholder: nowDisplay.isPlaceholder,
          includeLead: false,
          primaryMaxLines: 1,
          showTruncationHint: false,
        ),
      ),
    );
  }

  final youResponsibility =
      state.youResponsibility ??
      CoordinationResponsibility(beaconId: beacon.id);
  final phaseInput = beaconPhaseInputFromViewState(state);
  final phaseResult = deriveBeaconCoordinationPhase(phaseInput);
  final openBlocker = phaseInput.openBlocker;
  final isAwaitingAuthorReview = viewerAwaitingAuthorHelpOfferReview(
    isAuthorOrSteward: state.isAuthorOrSteward,
    viewerHasActiveHelpOffer: state.isHelpOffered,
    viewerOfferAuthorResponse: state.myActiveHelpOffer?.coordinationResponse,
  );
  final authorUnreviewedHelpOfferCount = _authorUnreviewedHelpOfferCount(
    state,
    offerReviewInOverview: offerReviewInOverview,
  );
  final situationInput = beaconViewYouSituation(
    state,
    offerReviewInOverview: offerReviewInOverview,
    compactSurface: beaconYouCompactSurface(context, rowWidth),
  );

  final plan = planRows?.call(
    systemOccupiesYou: hasBeaconYouPersonalObligation(input: situationInput),
  );
  Widget withPersonalHint(Widget? body) {
    if (personalHint.isEmpty && body != null) return body;
    final hint = TenturaListRow(
      title: TenturaStatusText(personalHint),
      semanticsLabel: l10n.beaconHudYouLabel,
      inset: TenturaListRowInset.none,
    );
    if (body == null) return hint;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [body, hint],
    );
  }

  final authorIdle =
      state.isBeaconMine &&
      !hasBeaconYouPersonalObligation(input: situationInput) &&
      deriveBeaconYouEmptyFallback(input: situationInput) ==
          BeaconYouEmptyFallback.noOpenItems;
  final authorForwardCue =
      authorIdle &&
      beacon.viewerCanForward &&
      deriveBeaconHudAuthorAction(state) == null;
  // Next to the status card «No open items» tells the author nothing, and
  // under an offer that waits for them it is wrong.
  final youRowVisible =
      isBeaconYouRowVisible(input: situationInput) &&
      (includeNow || !authorIdle || authorForwardCue);

  final planYou = plan?.you;
  if (planYou != null) {
    entries.add(
      personalHint.isEmpty
          ? planYou
          : BeaconHudMetadataEntry(
              icon: planYou.icon,
              semanticsLabel: planYou.semanticsLabel,
              semanticsValue: planYou.semanticsValue,
              iconTooltip: planYou.iconTooltip,
              body: withPersonalHint(planYou.body),
              trailing: planYou.trailing,
              onTap: planYou.onTap,
            ),
    );
  } else if (personalHint.isNotEmpty || youRowVisible) {
    final hasAuthorReviewObligation =
        state.isAuthorOrSteward && authorUnreviewedHelpOfferCount > 0;
    entries.add(
      BeaconHudMetadataEntry(
        icon: BeaconHudRowIcons.you,
        semanticsLabel: l10n.beaconHudYouLabel,
        onTap: hasAuthorReviewObligation ? onReviewAuthorOffers : null,
        semanticsValue: hasAuthorReviewObligation
            ? l10n.beaconHudYouAuthorReview(authorUnreviewedHelpOfferCount)
            : null,
        body: withPersonalHint(
          !youRowVisible
              ? null
              : authorForwardCue
              ? TenturaStatusText(
                  beaconHudYouLine(l10n, state),
                  maxLines: null,
                  overflow: TextOverflow.visible,
                )
              : BeaconYouResponsibilityLine(
                  beacon: beacon,
                  responsibility: youResponsibility,
                  isAuthorOrSteward: state.isAuthorOrSteward,
                  tableRowWidth: rowWidth,
                  showNewBadges: false,
                  viewerUserId: viewerId,
                  openBlocker: openBlocker,
                  phaseResult: phaseResult,
                  isAwaitingAuthorReview: isAwaitingAuthorReview,
                  authorUnreviewedHelpOfferCount:
                      authorUnreviewedHelpOfferCount,
                ),
        ),
      ),
    );
  }
  if (plan != null) entries.addAll(plan.after);

  return entries;
}
