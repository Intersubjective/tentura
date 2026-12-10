import 'dart:async';
import 'package:auto_route/auto_route.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:flutter/material.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/features/beacon/ui/sheet/beacon_close_confirm_sheet.dart';
import 'package:tentura/features/beacon_view/ui/dialog/decline_remaining_offers_flow.dart';
import 'package:tentura/features/beacon_view/domain/beacon_status_menu.dart';
import 'package:tentura/features/beacon_view/domain/beacon_status_menu_presenter.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/util/beacon_closure_readiness.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_hud_author_confirm_sheets.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_app_bar_overflow.dart'
    show beaconViewOpenClosureReview, beaconViewRunAuthorCloseSheet;
import 'package:tentura/features/closure/domain/entity/closure_state.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/date_format.dart';
import 'package:tentura/ui/test_ids.dart';

Future<void> showBeaconViewUpdateStatusSheet(
  BuildContext context,
  BeaconViewState state,
  BeaconViewCubit beaconViewCubit, {
  VoidCallback? onOpenPeopleTab,
  VoidCallback? onOpenGeneralThread,
}) async {
  final lifecycle = state.beacon.status;
  if (lifecycle == BeaconStatus.deleted) return;

  final l10n = L10n.of(context)!;
  // Row actions outlive the sheet: each row pops it before its action runs,
  // and an action that awaits the server (Enough help → «Decline remaining
  // offers», #682) must still have a mounted context afterwards. The page's
  // context stays; the sheet's does not.
  final pageContext = context;
  final closure = state.closureState;
  final menuInput = BeaconStatusMenuInput(
    beacon: state.beacon,
    closureReadiness: state.closureReadiness,
    closureBlockedOnlyByNeedsMoreHelp: closureBlockedOnlyByNeedsMoreHelp(state),
    hasCommitters: beaconStateHasCommitters(state),
    canManageLifecycle: state.isBeaconMine,
    canSetCoordination: state.isAuthorOrSteward,
    // Explicit: follows the build-time knob even while it equals the default.
    // ignore: avoid_redundant_argument_values
    allowForceCloseWhenBlocked: kBeaconAllowForceCloseWhenBlocked,
    closure: closure == null
        ? null
        : ClosureMenuSnapshot(
            extensionsUsed: closure.extensionsUsed,
            canCloseNow: closure.canCloseNow,
            canReopen: closure.canReopen,
          ),
    serverCanCancel: state.displayStatus?.canCancel,
    closesWithoutFinalCheck: closureFinalCheckHasNoVote(state),
  );
  final rows = buildBeaconStatusMenuRows(menuInput);

  await showTenturaAdaptiveSheet<void>(
    context: context,
    builder: (ctx) {
      final tt = ctx.tt;
      final scheme = Theme.of(ctx).colorScheme;
      return SafeArea(
        child: BlocBuilder<BeaconViewCubit, BeaconViewState>(
          bloc: beaconViewCubit,
          builder: (context, liveState) {
            final isLoading = liveState.isLoading;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    tt.screenHPadding,
                    tt.tightGap * 2,
                    tt.screenHPadding,
                    tt.tightGap,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              l10n.beaconStatusSheetTitle,
                              style: Theme.of(ctx).textTheme.titleSmall,
                            ),
                          ),
                          // A way out besides the scrim (#444).
                          IconButton(
                            tooltip: l10n.buttonClose,
                            onPressed: () => Navigator.of(ctx).pop(),
                            icon: Icon(Icons.close, size: tt.iconSize),
                          ),
                        ],
                      ),
                      SizedBox(height: tt.tightGap),
                      Text(
                        l10n.beaconStatusSheetAdvancedHint,
                        style: TenturaText.bodySmall(scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                for (final row in rows)
                  BeaconStatusMenuRowTile(
                    row: row,
                    beacon: liveState.beacon,
                    isLoading: isLoading,
                    closure:
                        row.secondaryAction ==
                            BeaconStatusMenuAction.extendReview
                        ? liveState.closureState
                        : null,
                    showExtensions: liveState.isBeaconMine,
                    onTap: row.isEnabled && !isLoading
                        ? () => unawaited(
                            beaconViewDispatchStatusMenuAction(
                              pageContext,
                              action: row.action,
                              state: liveState,
                              cubit: beaconViewCubit,
                              l10n: l10n,
                              onOpenPeopleTab: onOpenPeopleTab,
                              onOpenGeneralThread: onOpenGeneralThread,
                            ),
                          )
                        : null,
                    onSecondaryTap:
                        row.isSecondaryEnabled &&
                            row.secondaryAction !=
                                BeaconStatusMenuAction.none &&
                            !isLoading
                        ? () => unawaited(
                            beaconViewDispatchStatusMenuAction(
                              pageContext,
                              action: row.secondaryAction,
                              state: liveState,
                              cubit: beaconViewCubit,
                              l10n: l10n,
                              onOpenPeopleTab: onOpenPeopleTab,
                              onOpenGeneralThread: onOpenGeneralThread,
                            ),
                          )
                        : null,
                  ),
                if (isLoading)
                  Padding(
                    padding: EdgeInsets.all(tt.rowGap),
                    child: LinearProgressIndicator(
                      color: scheme.primary,
                      backgroundColor: scheme.surfaceContainerHighest,
                    ),
                  ),
                SizedBox(height: tt.rowGap),
              ],
            );
          },
        ),
      );
    },
  );
}

class BeaconStatusMenuRowTile extends StatelessWidget {
  const BeaconStatusMenuRowTile({
    required this.row,
    required this.beacon,
    required this.isLoading,
    required this.onTap,
    this.onSecondaryTap,
    this.closure,
    this.showExtensions = false,
    super.key,
  });

  final BeaconStatusMenuRow row;
  final Beacon beacon;
  final bool isLoading;
  final VoidCallback? onTap;
  final VoidCallback? onSecondaryTap;

  /// Final check snapshot for the row that offers Extend (#380): its end
  /// date and, when [showExtensions], how many extensions are used.
  final ClosureState? closure;
  final bool showExtensions;

  static const _maxExtensions = ClosureMenuSnapshot.kMaxBeaconClosureExtensions;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final scheme = Theme.of(context).colorScheme;
    final title = row.id == BeaconStatusMenuRowId.open
        ? beaconStatusMenuOpenRowLabel(l10n, beacon)
        : beaconStatusMenuRowLabel(l10n, row.id);
    final hint = beaconStatusMenuDisabledReasonLabel(l10n, row.disabledReason);
    final outcome = beaconStatusMenuRowOutcomeLabel(l10n, row);
    final subtitle = !row.isEnabled && hint.isNotEmpty ? hint : outcome;
    final closure = this.closure;
    final finalCheckLine = closure == null
        ? null
        : [
            l10n.beaconFinalCheckEndsAt(
              formatShortDateTime(closure.closesAt, locale: l10n.localeName),
            ),
            if (showExtensions && closure.extensionsUsed >= _maxExtensions)
              l10n.beaconFinalCheckNoExtensionsLeft
            else if (showExtensions)
              l10n.beaconFinalCheckExtensionsUsed(
                closure.extensionsUsed,
                _maxExtensions,
              ),
          ].join(' · ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          key: TestIds.key(TestIds.beaconStatusRow(row.id.name)),
          enabled: row.isEnabled && !isLoading,
          leading: row.isSelected
              ? Icon(Icons.check, size: tt.iconSize, color: scheme.primary)
              : SizedBox(width: tt.iconSize),
          title: Text(
            title,
            style: row.isSelected
                ? TenturaText.body(scheme.primary).copyWith(
                    fontWeight: FontWeight.w600,
                  )
                : null,
          ),
          subtitle: Text(
            subtitle,
            style: TenturaText.status(scheme.onSurfaceVariant),
          ),
          onTap: onTap == null
              ? null
              : () {
                  Navigator.of(context).pop();
                  onTap!();
                },
        ),
        if (finalCheckLine != null)
          Padding(
            padding: EdgeInsets.only(
              left: tt.screenHPadding + tt.iconSize + tt.iconTextGap,
              right: tt.screenHPadding,
              bottom: tt.tightGap,
            ),
            // Its own node for screen readers (#380, #634): the plain Text
            // was merged away and the line could not be reached.
            child: Semantics(
              container: true,
              label: finalCheckLine,
              excludeSemantics: true,
              child: Text(
                finalCheckLine,
                style: TenturaText.bodySmall(scheme.onSurfaceVariant),
              ),
            ),
          ),
        if (onSecondaryTap != null)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: EdgeInsets.only(
                left: tt.screenHPadding + tt.iconSize + tt.iconTextGap,
                bottom: tt.tightGap,
              ),
              child: TextButton(
                onPressed: () {
                  Navigator.of(context).pop();
                  onSecondaryTap!();
                },
                child: Text(l10n.beaconReviewExtendAction),
              ),
            ),
          ),
      ],
    );
  }
}

/// Runs a status-sheet row action; public for entry-point confirm tests.
@visibleForTesting
Future<void> beaconViewDispatchStatusMenuAction(
  BuildContext context, {
  required BeaconStatusMenuAction action,
  required BeaconViewState state,
  required BeaconViewCubit cubit,
  required L10n l10n,
  VoidCallback? onOpenPeopleTab,
  VoidCallback? onOpenGeneralThread,
}) async {
  switch (action) {
    case BeaconStatusMenuAction.none:
      return;
    case BeaconStatusMenuAction.publish:
      if (!context.mounted) return;
      final ok = await TenturaConfirmDialog.show(
        context: context,
        title: l10n.confirmBeaconPublishing,
        content: l10n.confirmBeaconPublishingHint,
        useRootNavigator: true,
        confirmLabel: l10n.buttonYes,
        cancelLabel: l10n.buttonCancel,
      );
      if (ok == true && context.mounted) {
        await cubit.publishBeacon();
      }
    case BeaconStatusMenuAction.setCoordinationNeutral:
      await cubit.setBeaconStatus(
        BeaconStatus.open,
      );
    case BeaconStatusMenuAction.setCoordinationMoreHelp:
      if (state.beacon.status == BeaconStatus.reviewOpen) {
        if (!context.mounted) return;
        final ok = await showAdaptiveDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog.adaptive(
            title: Text(l10n.beaconNeedsMoreHelpRevertTitle),
            content: Text(l10n.beaconNeedsMoreHelpRevertBody),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(l10n.beaconNeedsMoreHelpRevertConfirm),
              ),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(l10n.buttonCancel),
              ),
            ],
          ),
        );
        if (ok != true) return;
      }
      await cubit.setBeaconStatus(
        BeaconStatus.needsMoreHelp,
      );
    case BeaconStatusMenuAction.setCoordinationEnoughHelp:
      if (await cubit.setBeaconStatus(BeaconStatus.enoughHelp) &&
          context.mounted) {
        await beaconViewOfferDeclineRemainingOffers(context, cubit);
      }
    case BeaconStatusMenuAction.startWrappingUp:
      if (!context.mounted) return;
      await _runCloseFlow(
        context,
        cubit: cubit,
        expectedRequiresReviewWindow: true,
        onOpenPeopleTab: onOpenPeopleTab,
        onOpenGeneralThread: onOpenGeneralThread,
      );
    case BeaconStatusMenuAction.closeDirect:
      if (!context.mounted) return;
      await _runCloseFlow(
        context,
        cubit: cubit,
        expectedRequiresReviewWindow: false,
        onOpenPeopleTab: onOpenPeopleTab,
        onOpenGeneralThread: onOpenGeneralThread,
      );
    case BeaconStatusMenuAction.closeNow:
      if (!context.mounted) return;
      final confirmed = await showBeaconCloseNowConfirmSheet(
        context: context,
      );
      if (confirmed) await cubit.closeBeaconNow();
    case BeaconStatusMenuAction.closeWithoutFinalCheck:
      if (!context.mounted) return;
      await beaconViewRunAuthorCloseSheet(
        context: context,
        cubit: cubit,
        l10n: l10n,
        onOpenPeopleTab: onOpenPeopleTab ?? () {},
        onOpenGeneralThread: onOpenGeneralThread ?? () {},
      );
    case BeaconStatusMenuAction.extendReview:
      await cubit.extendReview();
    case BeaconStatusMenuAction.openReview:
      if (!context.mounted) return;
      // The row tile has already closed the sheet; popping again here would
      // remove the Request page under it.
      await beaconViewOpenClosureReview(context.router, cubit);
    case BeaconStatusMenuAction.reopen:
      if (!context.mounted) return;
      final ok = await showBeaconReopenConfirmSheet(context: context);
      if (ok) await cubit.reopenBeacon();
    case BeaconStatusMenuAction.cancel:
      if (!context.mounted) return;
      final ok = await showAdaptiveDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog.adaptive(
          title: Text(l10n.beaconStatusCancelTitle),
          content: Text(l10n.beaconStatusCancelBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(l10n.buttonCancel),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(ctx).colorScheme.error,
              ),
              child: Text(l10n.beaconStatusCancelConfirm),
            ),
          ],
        ),
      );
      if (ok == true) {
        await cubit.cancelBeacon();
      }
  }
}

Future<void> _runCloseFlow(
  BuildContext context, {
  required BeaconViewCubit cubit,
  required bool expectedRequiresReviewWindow,
  VoidCallback? onOpenPeopleTab,
  VoidCallback? onOpenGeneralThread,
}) async {
  if (!closeReviewWindowExpectationKnown(cubit.state)) return;
  var summary = buildClosureConfirmationSummary(cubit.state);

  Future<bool> attemptClose(bool expected) async {
    final result = await cubit.closeBeacon(
      expectedRequiresReviewWindow: expected,
    );
    if (!context.mounted || result == null) return false;
    if (result.branchMismatch) {
      if (!context.mounted) return false;
      summary = buildClosureConfirmationSummary(cubit.state);
      return showBeaconCloseConfirmSheet(
        context: context,
        summary: summary,
        isLoading: cubit.state.isLoading,
        onCloseBeacon: attemptClose,
        onOpenPeople: onOpenPeopleTab ?? () {},
        onResolveRoom: cubit.state.canNavigateBeaconRoom
            ? onOpenGeneralThread
            : null,
      );
    }
    return true;
  }

  await showBeaconCloseConfirmSheet(
    context: context,
    summary: summary,
    isLoading: cubit.state.isLoading,
    onCloseBeacon: attemptClose,
    onOpenPeople: onOpenPeopleTab ?? () {},
    onResolveRoom: cubit.state.canNavigateBeaconRoom
        ? onOpenGeneralThread
        : null,
  );
}
