import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/commitment_stake_state.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_view/domain/use_case/beacon_view_case.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_state.dart'
    show TimelineHelpOffer;
import 'package:tentura/features/beacon_view/ui/bloc/help_offer_tile_sheet_cubit.dart';
import 'package:tentura/features/beacon_view/ui/dialog/help_offer_admission_reason_dialog.dart';
import 'package:tentura/features/beacon_view/ui/dialog/help_offer_role_label_dialog.dart';
import 'package:tentura/features/beacon_view/ui/widget/help_offer_tile.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/ui_utils.dart';

/// Opens a People-tab-identical help-offer card for admission from My Desk.
Future<void> showHelpOfferTileSheet({
  required BuildContext context,
  required String beaconId,
  required String offerUserId,
  required Profile myProfile,
  Beacon? initialBeacon,
  BeaconViewCase? beaconViewCase,
  UiEffectPort? effects,

  /// Closes the card this sheet was opened from; resolves true once it is
  /// closed. Without it the close-card action just dismisses the sheet.
  Future<bool> Function()? onCloseCard,
}) {
  return showTenturaAdaptiveSheet<void>(
    context: context,
    builder: (sheetContext) {
      return BlocProvider(
        create: (_) {
          final cubit = HelpOfferTileSheetCubit(
            beaconId: beaconId,
            offerUserId: offerUserId,
            myProfile: myProfile,
            initialBeacon: initialBeacon,
            beaconViewCase: beaconViewCase,
            effects: effects,
          );
          unawaited(cubit.load());
          return cubit;
        },
        child: _HelpOfferTileSheetBody(
          offerUserId: offerUserId,
          onCloseCard: onCloseCard,
        ),
      );
    },
  );
}

class _HelpOfferTileSheetBody extends StatelessWidget {
  const _HelpOfferTileSheetBody({
    required this.offerUserId,
    required this.onCloseCard,
  });

  final String offerUserId;
  final Future<bool> Function()? onCloseCard;

  /// Always there, whatever the offer's state: the one way out of the card.
  Widget _closeCard(BuildContext context, L10n l10n) => Align(
    alignment: AlignmentDirectional.centerEnd,
    child: TextButton(
      key: TestIds.key(TestIds.helpOfferCloseCard(offerUserId)),
      onPressed: () async {
        final closed = await onCloseCard?.call() ?? true;
        if (closed && context.mounted) Navigator.of(context).pop();
      },
      child: Text(l10n.helpOfferSheetClose),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.all(tt.cardPadding.left),
        child: BlocBuilder<HelpOfferTileSheetCubit, HelpOfferTileSheetState>(
          builder: (context, state) {
            if (state.isLoading && state.offer == null) {
              return const SizedBox(
                height: 160,
                child: Center(child: TenturaCircularProgress()),
              );
            }
            if (state.loadError != null && state.offer == null) {
              return Padding(
                padding: EdgeInsets.symmetric(vertical: tt.sectionGap),
                child: TenturaStatusText(l10n.beaconViewLoadErrorBody),
              );
            }
            final offer = state.offer;
            if (offer == null) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: EdgeInsets.symmetric(vertical: tt.sectionGap),
                    child: TenturaStatusText(
                      l10n.myWorkObligationOfferMissing,
                    ),
                  ),
                  _closeCard(context, l10n),
                ],
              );
            }
            final cubit = context.read<HelpOfferTileSheetCubit>();
            final canManage = cubit.canManageOffer;
            return SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _tile(context, l10n, state, cubit, offer, canManage),
                  // A backup offer is answered here, not admitted (#596).
                  if (cubit.canAnswerBackupOffer) ...[
                    SizedBox(height: tt.tightGap),
                    _BackupOfferActions(
                      offerUserId: offer.user.id,
                      onKeepStandby: () async {
                        final ok = await cubit.keepStandby();
                        if (!ok || !context.mounted) return;
                        showSnackBar(
                          context,
                          text: l10n.helpOfferKeptStandby,
                        );
                        Navigator.of(context).pop();
                      },
                      onDecline: () =>
                          unawaited(_decline(context, l10n, cubit)),
                    ),
                  ],
                  // Accepting from My Desk explains the shared discussion
                  // too (#268), as the People tab does.
                  if (canManage) ...[
                    SizedBox(height: tt.tightGap),
                    Text(
                      l10n.helpOfferAcceptSharedChatHint,
                      style: TenturaText.bodySmall(tt.textMuted),
                    ),
                  ],
                  _closeCard(context, l10n),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _tile(
    BuildContext context,
    L10n l10n,
    HelpOfferTileSheetState state,
    HelpOfferTileSheetCubit cubit,
    TimelineHelpOffer offer,
    bool canManage,
  ) => HelpOfferTile(
    helpOffer: offer,
    beaconId: state.beaconId,
    beaconAuthor: state.beacon.author,
    beaconAuthorId: state.beacon.author.id,
    // Own card wins over the management view, as on the People tab: a
    // steward's own offer speaks to them (#496).
    isAuthorView:
        state.isAuthorOrSteward && offer.user.id != state.myProfile.id,
    viewerIsAuthor: state.isBeaconMine,
    isMine: offer.user.id == state.myProfile.id,
    participant: state.participant,
    onEditRole: cubit.canEditRole
        ? () async {
            final next = await HelpOfferRoleLabelDialog.show(
              context,
              initialText: offer.roleLabel ?? '',
            );
            if (next == null || !context.mounted) return;
            await cubit.setRoleLabel(next);
          }
        : null,
    onAccept: canManage
        ? () async {
            final ok = await cubit.accept();
            if (ok && context.mounted) Navigator.of(context).pop();
          }
        : null,
    onDecline: canManage
        ? () => unawaited(_decline(context, l10n, cubit))
        : null,
    onReleaseCommitment:
        cubit.canEndParticipation &&
            offer.stakeState == CommitmentStakeState.acknowledged
        ? () async {
            final reason = await HelpOfferAdmissionReasonDialog.show(
              context,
              title: l10n.helpOfferReleaseDialogTitle,
              hintText: l10n.helpOfferReleaseDialogHint,
            );
            if (reason == null || !context.mounted) return;
            final ok = await cubit.release(reason: reason);
            if (ok && context.mounted) Navigator.of(context).pop();
          }
        : null,
  );
}

Future<void> _decline(
  BuildContext context,
  L10n l10n,
  HelpOfferTileSheetCubit cubit,
) async {
  final reason = await HelpOfferAdmissionReasonDialog.show(
    context,
    title: l10n.helpOfferDeclineDialogTitle,
    hintText: l10n.helpOfferDeclineDialogHint,
    submitLabel: l10n.helpOfferAdmissionDecline,
    destructive: true,
  );
  if (reason == null || !context.mounted) return;
  final ok = await cubit.decline(reason: reason);
  if (ok && context.mounted) Navigator.of(context).pop();
}

/// «Keep as standby» / «Decline» for a pending backup offer (#596).
class _BackupOfferActions extends StatelessWidget {
  const _BackupOfferActions({
    required this.offerUserId,
    required this.onKeepStandby,
    required this.onDecline,
  });

  final String offerUserId;
  final VoidCallback onKeepStandby;
  final VoidCallback onDecline;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    // Wraps onto two lines when both labels do not fit, e.g. at a large text
    // scale.
    return OverflowBar(
      spacing: tt.rowGap,
      overflowSpacing: tt.tightGap,
      children: [
        FilledButton.tonal(
          key: TestIds.key(TestIds.helpOfferKeepStandby(offerUserId)),
          onPressed: onKeepStandby,
          child: Text(l10n.helpOfferKeepStandby),
        ),
        TextButton(
          key: TestIds.key(TestIds.helpOfferDecline(offerUserId)),
          onPressed: onDecline,
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.error,
          ),
          child: Text(l10n.helpOfferAdmissionDecline),
        ),
      ],
    );
  }
}

/// Convenience for My Desk: resolves `myProfile` from `ProfileCubit` when present.
Future<void> showHelpOfferTileSheetFromDesk({
  required BuildContext context,
  required String beaconId,
  required String offerUserId,
  required Beacon beacon,
  Future<bool> Function()? onCloseCard,
}) async {
  Profile myProfile;
  try {
    myProfile = context.read<ProfileCubit>().state.profile;
  } on ProviderNotFoundException {
    myProfile = GetIt.I<ProfileCubit>().state.profile;
  }
  await showHelpOfferTileSheet(
    context: context,
    beaconId: beaconId,
    offerUserId: offerUserId,
    myProfile: myProfile,
    initialBeacon: beacon,
    onCloseCard: onCloseCard,
  );
}
