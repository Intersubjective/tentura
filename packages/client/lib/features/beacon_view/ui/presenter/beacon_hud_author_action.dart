import 'package:flutter/material.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_state.dart';
import 'package:tentura/features/beacon_view/ui/util/beacon_closure_readiness.dart';
import 'package:tentura/ui/l10n/l10n.dart';

/// Author-only HUD actions on the beacon detail operational header.
enum BeaconHudAuthorAction {
  resolveBlocker,
  reviewOffers,
  markEnoughHelp,
  wrapUpForReview,

  /// Wrapping up, Close now not yet allowed: open the review («Close & sum up»),
  /// where the author records outcomes and closes (B028/B041).
  sumUp,
  closeNow,
}

/// Ending the Request is rare: these are offered in the Request's ⋮ menu (and
/// the status sheet), never as a button in the page body.
bool beaconHudAuthorActionIsMenuOnly(BeaconHudAuthorAction action) =>
    switch (action) {
      BeaconHudAuthorAction.wrapUpForReview ||
      BeaconHudAuthorAction.sumUp ||
      BeaconHudAuthorAction.closeNow => true,
      BeaconHudAuthorAction.resolveBlocker ||
      BeaconHudAuthorAction.reviewOffers ||
      BeaconHudAuthorAction.markEnoughHelp => false,
    };

/// How the author HUD ACT exposes its effect copy.
enum BeaconHudAuthorActEffectPresentation {
  /// Muted subtitle under the CTA.
  mutedSubtitle,

  /// Effect only in a Tooltip (no subtitle).
  tooltip,

  /// No visible effect; keep effect in [BeaconHudAuthorActSpec.semanticsLabel].
  hiddenKeepSemantics,
}

/// Effect disclosure mode for [action].
BeaconHudAuthorActEffectPresentation effectPresentationForBeaconHudAuthorAction(
  BeaconHudAuthorAction action,
) {
  return switch (action) {
    BeaconHudAuthorAction.reviewOffers =>
      BeaconHudAuthorActEffectPresentation.tooltip,
    BeaconHudAuthorAction.markEnoughHelp || BeaconHudAuthorAction.closeNow =>
      BeaconHudAuthorActEffectPresentation.hiddenKeepSemantics,
    BeaconHudAuthorAction.resolveBlocker ||
    BeaconHudAuthorAction.wrapUpForReview ||
    BeaconHudAuthorAction.sumUp =>
      BeaconHudAuthorActEffectPresentation.mutedSubtitle,
  };
}

/// Resolved author ACT for the HUD action rail.
class BeaconHudAuthorActSpec {
  const BeaconHudAuthorActSpec({
    required this.action,
    required this.label,
    required this.effectLine,
    required this.semanticsLabel,
    required this.icon,
    required this.filled,
    required this.effectPresentation,
  });

  final BeaconHudAuthorAction action;
  final String label;
  final String effectLine;
  final String semanticsLabel;
  final IconData icon;
  final bool filled;
  final BeaconHudAuthorActEffectPresentation effectPresentation;
}

bool authorHudActGate(BeaconViewState state) {
  if (!state.isBeaconMine) return false;
  if (!state.beaconContextLoaded) return false;
  if (state.isLoading) return false;
  final status = state.beacon.status;
  if (status == BeaconStatus.deleted ||
      status == BeaconStatus.closed ||
      status == BeaconStatus.cancelled) {
    return false;
  }
  return true;
}

bool authorHasOpenBlocker(BeaconViewState state) =>
    buildClosureConfirmationSummary(state).hasOpenBlocker;

/// Derives the author HUD action kind without UI labels.
BeaconHudAuthorAction? deriveBeaconHudAuthorAction(BeaconViewState state) {
  if (!authorHudActGate(state)) return null;

  final beacon = state.beacon;
  final lifecycle = beacon.status;

  if (lifecycle == BeaconStatus.reviewOpen) {
    return _reviewOpenAuthorAction(state);
  }

  if (!lifecycle.isOpenFamily) return null;

  if (authorHasOpenBlocker(state)) {
    return BeaconHudAuthorAction.resolveBlocker;
  }

  if (state.unansweredHelpOffersCount > 0) {
    return BeaconHudAuthorAction.reviewOffers;
  }

  final readiness = computeClosureReadiness(state);
  final blocked = readiness == BeaconClosureReadiness.blocked;
  final ready = readiness == BeaconClosureReadiness.readyToClose;
  final waitingForReview = readiness == BeaconClosureReadiness.waitingForReview;
  final hasCommitters = beaconStateHasCommitters(state);

  if (lifecycle == BeaconStatus.enoughHelp &&
      hasCommitters &&
      (waitingForReview || ready)) {
    return BeaconHudAuthorAction.wrapUpForReview;
  }

  if (!blocked && hasCommitters) {
    if (ready) {
      return BeaconHudAuthorAction.wrapUpForReview;
    }
    if (lifecycle != BeaconStatus.enoughHelp) {
      return BeaconHudAuthorAction.markEnoughHelp;
    }
  }

  return null;
}

/// Without a closure snapshot nothing is offered; with one the author always
/// has a way forward: Close now when allowed, else the review itself.
BeaconHudAuthorAction? _reviewOpenAuthorAction(BeaconViewState state) {
  final closure = state.closureState;
  if (closure == null) return null;
  return closure.canCloseNow
      ? BeaconHudAuthorAction.closeNow
      : BeaconHudAuthorAction.sumUp;
}

IconData iconForBeaconHudAuthorAction(BeaconHudAuthorAction action) {
  return switch (action) {
    BeaconHudAuthorAction.resolveBlocker => Icons.warning_amber_outlined,
    BeaconHudAuthorAction.reviewOffers => Icons.people_outline,
    BeaconHudAuthorAction.markEnoughHelp => Icons.check_circle_outline,
    BeaconHudAuthorAction.wrapUpForReview => Icons.rate_review_outlined,
    BeaconHudAuthorAction.sumUp => Icons.fact_check_outlined,
    BeaconHudAuthorAction.closeNow => Icons.lock_outline,
  };
}

bool filledBeaconHudAuthorAction(BeaconHudAuthorAction action) =>
    action != BeaconHudAuthorAction.closeNow;

/// [noFinalCheckVote]: nobody could vote, so the close action closes at once
/// and reads «Close now» rather than promising a final check (#733).
String labelForBeaconHudAuthorAction(
  L10n l10n,
  BeaconHudAuthorAction action, {
  bool noFinalCheckVote = false,
}) {
  return switch (action) {
    BeaconHudAuthorAction.resolveBlocker => l10n.beaconPhaseCtaResolveBlocker,
    BeaconHudAuthorAction.reviewOffers => l10n.beaconPhaseCtaReviewOffers,
    BeaconHudAuthorAction.markEnoughHelp => l10n.beaconHudActMarkEnoughHelp,
    BeaconHudAuthorAction.wrapUpForReview =>
      noFinalCheckVote
          ? l10n.beaconReviewCloseNowAction
          : l10n.beaconHudActWrapUpForReview,
    BeaconHudAuthorAction.sumUp => l10n.closureAuthorTitle,
    BeaconHudAuthorAction.closeNow => l10n.beaconReviewCloseNowAction,
  };
}

/// [noFinalCheckVote]: too few committed helpers for anyone to vote, so the
/// close action closes at once instead of starting a final check (#733).
String effectLineForBeaconHudAuthorAction(
  L10n l10n,
  BeaconHudAuthorAction action, {
  bool noFinalCheckVote = false,
}) {
  return switch (action) {
    BeaconHudAuthorAction.resolveBlocker =>
      l10n.beaconHudActEffectResolveBlocker,
    BeaconHudAuthorAction.reviewOffers => l10n.beaconHudActEffectReviewOffers,
    BeaconHudAuthorAction.markEnoughHelp =>
      l10n.beaconHudActEffectMarkEnoughHelp,
    BeaconHudAuthorAction.wrapUpForReview =>
      noFinalCheckVote
          ? l10n.beaconHudActEffectWrapUpNoVote
          : l10n.beaconHudActEffectWrapUpForReview,
    BeaconHudAuthorAction.sumUp => l10n.beaconHudActEffectSumUp,
    BeaconHudAuthorAction.closeNow => l10n.beaconHudActEffectCloseNow,
  };
}

/// Derives at most one author HUD action from loaded beacon view state.
BeaconHudAuthorActSpec? deriveBeaconHudAuthorActSpec({
  required L10n l10n,
  required BeaconViewState state,
}) {
  final action = deriveBeaconHudAuthorAction(state);
  if (action == null) return null;
  final noFinalCheckVote = closureFinalCheckHasNoVote(state);
  final label = labelForBeaconHudAuthorAction(
    l10n,
    action,
    noFinalCheckVote: noFinalCheckVote,
  );
  final effectLine = effectLineForBeaconHudAuthorAction(
    l10n,
    action,
    noFinalCheckVote: noFinalCheckVote,
  );
  return BeaconHudAuthorActSpec(
    action: action,
    label: label,
    effectLine: effectLine,
    semanticsLabel: '$label. $effectLine',
    // Closing at once is the lock, not the review glyph (#733).
    icon: iconForBeaconHudAuthorAction(
      noFinalCheckVote && action == BeaconHudAuthorAction.wrapUpForReview
          ? BeaconHudAuthorAction.closeNow
          : action,
    ),
    filled: filledBeaconHudAuthorAction(action),
    effectPresentation: effectPresentationForBeaconHudAuthorAction(action),
  );
}

/// Whether Request status overflow is the author's fallback when HUD ACT is null.
bool authorHudShowsStatusOverflowFallback(BeaconViewState state) =>
    authorHudActGate(state) &&
    deriveBeaconHudAuthorAction(state) == null &&
    state.beacon.status.isOpenFamily;
