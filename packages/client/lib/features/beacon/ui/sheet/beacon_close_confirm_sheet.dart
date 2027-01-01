import 'package:flutter/material.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_view/ui/util/beacon_closure_readiness.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

/// A draft for one author confirmation, shared across branch reconfirmations.
/// Both the Request sheet and My Work use the same accessible control.
class BeaconCloseChoice {
  BeaconCloseChoice({this.successConfirmed = false});

  bool successConfirmed;

  Widget content(String disclosure) => StatefulBuilder(
    builder: (context, setState) {
      final scheme = Theme.of(context).colorScheme;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(
              L10n.of(context)!.beaconCloseSuccess,
              style: TenturaText.body(scheme.onSurface),
            ),
            value: successConfirmed,
            onChanged: (value) =>
                setState(() => successConfirmed = value ?? false),
          ),
          Text(disclosure, style: TenturaText.body(scheme.onSurfaceVariant)),
        ],
      );
    },
  );
}

/// Author close confirmation: copy and actions depend on [BeaconClosureReadiness]
/// and whether closing opens a review window ([BeaconClosureConfirmationSummary.requiresReviewWindow]).
Future<bool> showBeaconCloseConfirmSheet({
  required BuildContext context,
  required BeaconClosureConfirmationSummary summary,
  required bool isLoading,
  required Future<bool> Function(bool expectedRequiresReviewWindow)
  onCloseBeacon,
  required VoidCallback onOpenPeople,
  VoidCallback? onResolveRoom,
  BeaconCloseChoice? choice,
}) async {
  final draft = choice ?? BeaconCloseChoice();
  final expectedReview = await showTenturaAdaptiveSheet<bool>(
    context: context,
    routeSettings: const RouteSettings(name: 'beacon.close-confirm'),
    builder: (ctx) {
      final l10n = L10n.of(ctx)!;
      final scheme = Theme.of(ctx).colorScheme;
      // Every check passes: the sheet reads as ready even when the readiness is
      // still «waiting for review», with no warning and no «anyway» (#474).
      final r = summary.allChecksPass
          ? BeaconClosureReadiness.readyToClose
          : summary.readiness;
      // Fewer than three committed helpers: nobody could vote, so the server
      // closes at once instead of opening a final check, and the sheet says so
      // rather than promising an acknowledgement step (#733).
      final noVote = summary.closesWithoutFinalCheck;
      final reviewBranch = summary.requiresReviewWindow && !noVote;

      void confirm() => Navigator.of(ctx).pop(reviewBranch);

      final (title, body, branchPreview) = switch ((r, reviewBranch)) {
        (BeaconClosureReadiness.readyToClose, true) => (
          l10n.beaconCloseSheetReadyReviewTitle,
          l10n.beaconCloseSheetReadyReviewBody,
          l10n.beaconCloseSheetBranchWrappingUp,
        ),
        (BeaconClosureReadiness.readyToClose, false) => (
          l10n.beaconCloseSheetReadyTitle,
          noVote
              ? l10n.beaconCloseSheetNoVoteBody
              : l10n.beaconCloseSheetReadyImmediateBody,
          l10n.beaconCloseSheetBranchClosedImmediate,
        ),
        (BeaconClosureReadiness.waitingForReview, _) => (
          l10n.beaconCloseSheetReviewTitle,
          reviewBranch
              ? l10n.beaconCloseSheetReviewWrappingUpBody
              : l10n.beaconCloseSheetReviewBody,
          reviewBranch
              ? l10n.beaconCloseSheetBranchWrappingUp
              : l10n.beaconCloseSheetBranchClosedImmediate,
        ),
        (BeaconClosureReadiness.premature, _) => (
          l10n.beaconCloseSheetPrematureTitle,
          reviewBranch
              ? l10n.beaconCloseSheetPrematureReviewBody
              : l10n.beaconCloseSheetPrematureBody,
          reviewBranch
              ? l10n.beaconCloseSheetBranchWrappingUp
              : l10n.beaconCloseSheetBranchClosedImmediate,
        ),
        (BeaconClosureReadiness.blocked, _) => (
          l10n.beaconCloseSheetBlockedTitle,
          l10n.beaconCloseSheetBlockedBody,
          null,
        ),
        (BeaconClosureReadiness.notCloseable, _) => (
          l10n.beaconCloseSheetPrematureTitle,
          l10n.beaconCloseSheetPrematureBody,
          reviewBranch
              ? l10n.beaconCloseSheetBranchWrappingUp
              : l10n.beaconCloseSheetBranchClosedImmediate,
        ),
      };

      final tt = ctx.tt;
      // Not ready yet: list the unmet criteria too, not only the met ones,
      // or the sheet reads as all ticks under a warning (#474). Which ones
      // are unmet comes with the summary, next to the readiness.
      final missing = summary.missingCriteria;
      // Starting the final check and closing are named apart, so the button
      // matches the «Next:» line above it.
      final anywayLabel = reviewBranch
          ? l10n.beaconCloseSheetActionStartFinalCheckAnyway
          : l10n.beaconCloseSheetActionCloseAnyway;
      final evidence = <Widget>[
        if (branchPreview != null)
          _evidenceRow(scheme, branchPreview, bottomPadding: tt.tightGap),
        _evidenceRow(
          scheme,
          summary.hasOpenBlocker
              ? l10n.beaconCloseSheetEvidenceOpenBlocker
              : l10n.beaconCloseSheetEvidenceNoOpenBlocker,
          positive: !summary.hasOpenBlocker,
          bottomPadding: tt.tightGap,
        ),
        if (summary.hasWholeBeaconDoneSignal)
          _evidenceRow(
            scheme,
            l10n.beaconCloseSheetEvidenceWholeBeaconDone,
            bottomPadding: tt.tightGap,
          ),
        if (summary.enoughHelpOffered)
          _evidenceRow(
            scheme,
            l10n.beaconCloseSheetEvidenceEnoughHelp,
            bottomPadding: tt.tightGap,
          ),
        if (summary.hasSuccessfulHelpOfferResult)
          _evidenceRow(
            scheme,
            l10n.beaconCloseSheetEvidenceUsefulOrDone,
            bottomPadding: tt.tightGap,
          ),
        if (missing.contains(BeaconClosureCriterion.enoughHelp))
          _evidenceRow(
            scheme,
            l10n.beaconCloseSheetEvidenceEnoughHelpMissing,
            positive: false,
            bottomPadding: tt.tightGap,
          ),
        if (missing.contains(BeaconClosureCriterion.usefulOrDoneResult))
          _evidenceRow(
            scheme,
            l10n.beaconCloseSheetEvidenceUsefulOrDoneMissing,
            positive: false,
            bottomPadding: tt.tightGap,
          ),
        if (missing.contains(BeaconClosureCriterion.offersSettled) &&
            summary.unsettledRelevantCount > 0)
          _evidenceRow(
            scheme,
            l10n.beaconCloseSheetEvidenceUnsettledCount(
              summary.unsettledRelevantCount,
            ),
            positive: false,
            bottomPadding: tt.tightGap,
          ),
        if (summary.unansweredHelpOffersCount > 0)
          _evidenceRowWithAction(
            scheme,
            l10n.beaconCloseSheetEvidenceUnansweredCount(
              summary.unansweredHelpOffersCount,
            ),
            actionLabel: l10n.beaconCloseAnswerFirst,
            onAction: () {
              Navigator.of(ctx).pop();
              onOpenPeople();
            },
            positive: false,
            bottomPadding: tt.tightGap,
            actionSpacing: tt.tightGap,
          ),
      ];
      // The modal owns the spoken name; the visual header must not repeat it.
      return Semantics(
        scopesRoute: true,
        namesRoute: true,
        explicitChildNodes: true,
        label: title,
        child: SafeArea(
          child: TenturaSheetBody.form(
            header: ExcludeSemantics(
              child: TenturaSheetHeader(title: title, showClose: false),
            ),
            footer: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (isLoading)
                  const Center(child: TenturaCircularProgress(adaptive: true))
                else ...[
                  if (r != BeaconClosureReadiness.blocked) ...[
                    Semantics(
                      identifier: TestIds.beaconCloseConfirm,
                      child: FilledButton(
                        key: TestIds.key(TestIds.beaconCloseConfirm),
                        onPressed: confirm,
                        child: Text(
                          r != BeaconClosureReadiness.readyToClose
                              ? anywayLabel
                              : reviewBranch
                              ? l10n.beaconCloseSheetActionStartFinalCheck
                              : l10n.beaconCloseSheetActionCloseBeacon,
                        ),
                      ),
                    ),
                    if (r == BeaconClosureReadiness.waitingForReview)
                      TextButton(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          onOpenPeople();
                        },
                        child: Text(l10n.beaconCloseSheetActionOpenPeople),
                      ),
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: Text(
                        r == BeaconClosureReadiness.premature ||
                                r == BeaconClosureReadiness.notCloseable
                            ? l10n.beaconCloseSheetActionKeepActive
                            : l10n.beaconCloseSheetActionNotNow,
                      ),
                    ),
                  ],
                  if (r == BeaconClosureReadiness.blocked) ...[
                    if (onResolveRoom != null)
                      FilledButton(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          onResolveRoom();
                        },
                        child: Text(l10n.beaconCloseSheetActionResolveRoom),
                      ),
                    if (kBeaconAllowForceCloseWhenBlocked)
                      TextButton(
                        onPressed: confirm,
                        child: Text(l10n.beaconCloseSheetActionCloseAnyway),
                      ),
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: Text(l10n.beaconCloseSheetActionNotNow),
                    ),
                  ],
                ],
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  body,
                  style: TenturaText.body(scheme.onSurfaceVariant),
                ),
                if (noVote &&
                    r != BeaconClosureReadiness.readyToClose &&
                    r != BeaconClosureReadiness.blocked) ...[
                  SizedBox(height: tt.rowGap),
                  Text(
                    l10n.beaconCloseSheetNoVoteBody,
                    style: TenturaText.body(scheme.onSurfaceVariant),
                  ),
                ],
                if (evidence.isNotEmpty) ...[
                  SizedBox(height: tt.sectionGap),
                  ...evidence,
                ],
                if (r == BeaconClosureReadiness.blocked &&
                    !kBeaconAllowForceCloseWhenBlocked) ...[
                  SizedBox(height: tt.rowGap),
                  Text(
                    l10n.beaconCloseSheetBlockedForceHint,
                    style: TenturaText.status(scheme.onSurfaceVariant),
                  ),
                ],
                SizedBox(height: tt.sectionGap),
                if (!isLoading && r != BeaconClosureReadiness.blocked)
                  draft.content(
                    reviewBranch
                        ? l10n.beaconCloseSuccessReview
                        : l10n.beaconCloseSuccessImmediate,
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
  if (expectedReview == null || !context.mounted) return false;
  return onCloseBeacon(expectedReview);
}

Widget _evidenceRow(
  ColorScheme scheme,
  String text, {
  required double bottomPadding,
  bool positive = true,
}) => Padding(
  padding: EdgeInsets.only(bottom: bottomPadding),
  child: Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(
        positive ? Icons.check_circle_outline : Icons.info_outline,
        size: 18,
        color: positive ? scheme.primary : scheme.onSurfaceVariant,
      ),
      SizedBox(width: bottomPadding),
      Expanded(
        child: Text(
          text,
          style: TenturaText.body(scheme.onSurfaceVariant),
        ),
      ),
    ],
  ),
);

Widget _evidenceRowWithAction(
  ColorScheme scheme,
  String text, {
  required String actionLabel,
  required VoidCallback onAction,
  required double bottomPadding,
  required double actionSpacing,
  bool positive = true,
}) => Padding(
  padding: EdgeInsets.only(bottom: bottomPadding),
  child: Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(
        positive ? Icons.check_circle_outline : Icons.info_outline,
        size: 18,
        color: positive ? scheme.primary : scheme.onSurfaceVariant,
      ),
      SizedBox(width: bottomPadding),
      Expanded(
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: actionSpacing,
          runSpacing: actionSpacing,
          children: [
            Text(
              text,
              style: TenturaText.body(scheme.onSurfaceVariant),
            ),
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
              child: Text(actionLabel),
            ),
          ],
        ),
      ),
    ],
  ),
);
