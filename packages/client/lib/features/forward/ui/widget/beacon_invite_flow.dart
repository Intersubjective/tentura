import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/invitation/ui/bloc/invitation_cubit.dart';
import 'package:tentura/ui/dialog/share_code_dialog.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/util/ui_utils.dart';

/// «Invite new person»: mints an invite tied to [beaconId] (a plain one when
/// it is empty) and shows its share dialog.
///
/// Shared by the Forward picker and a Post's participants «Позвать» (#715),
/// which opens this dialog directly instead of the Forward screen.
///
/// [addresseeName] labels the invite when the viewer already named the person.
///
/// [offerViewInvitations] adds «View invitations» to the closing snack bar;
/// off over an unsaved composer, which that would leave (#252).
Future<void> runBeaconInviteFlow(
  BuildContext context, {
  required InvitationCubit invitations,
  required String beaconId,
  required bool isPost,
  String addresseeName = '',
  bool offerViewInvitations = true,
}) async {
  final l10n = L10n.of(context)!;

  final invitation = await invitations.createInvitation(
    addresseeName: addresseeName,
    beaconId: beaconId.isNotEmpty ? beaconId : null,
  );
  if (invitation == null || !context.mounted) return;

  await WidgetsBinding.instance.endOfFrame;
  if (!context.mounted) return;

  // A request invite says what it does: who it brings in, to what, and
  // that the link is single-use with a limited life (#452).
  final forBeacon = beaconId.isNotEmpty;
  // The dialog opens at once on the compiled default and corrects its day
  // count when the served lifetime arrives.
  final servedDays = invitations.inviteTtlDays();
  String body(int days) => isPost
      ? l10n.forwardInviteDialogBodyPost(days)
      : l10n.forwardInviteDialogBody(days);
  final used = await ShareCodeDialog.show(
    context,
    header: !forBeacon
        ? l10n.labelInvitationCode
        : isPost
        ? l10n.forwardInviteDialogTitlePost
        : l10n.forwardInviteDialogTitle,
    caption: forBeacon ? body(kInvitationDefaultTTL ~/ 24) : null,
    captionUpdate: forBeacon ? servedDays.then(body) : null,
    link: inviteShareUri(invitation.id),
  );
  if (!used && context.mounted) {
    final discard = await TenturaConfirmDialog.show(
      context: context,
      title: l10n.forwardInviteDiscardTitle,
      confirmLabel: l10n.forwardInviteDiscardConfirm,
      cancelLabel: l10n.buttonCancel,
      emphasizeCancel: true,
      useRootNavigator: true,
    );
    if (discard == true) {
      await invitations.deleteInvitationById(invitation.id);
      return;
    }
  }
  if (!context.mounted) return;
  showSnackBar(
    context,
    text: l10n.forwardInviteCreatedHint,
    action: offerViewInvitations
        ? SnackBarAction(
            label: l10n.forwardViewInvitations,
            onPressed: () =>
                unawaited(GetIt.I<AppNavigator>().openInvitations()),
          )
        : null,
  );
}
