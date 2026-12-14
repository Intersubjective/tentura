import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/use_case/author_invite_case.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_my_invite_cubit.dart';
import 'package:tentura/features/inbox/ui/widget/activity_invite_card.dart';
import 'package:tentura/features/inbox/ui/widget/rejection_dialog.dart';
import 'package:tentura/ui/bloc/state_base.dart';

/// Loads the viewer's pending author invite for the Request page (#664)
/// and wires the shared decision card to its cubit.
///
/// Shows nothing when the viewer has no pending invite on [beaconId].
class BeaconMyInviteBanner extends StatelessWidget {
  const BeaconMyInviteBanner({
    required this.beaconId,
    this.whenNoInvite = const SizedBox.shrink(),
    this.onAnswered,
    super.key,
  });

  static const acceptKey = Key('BeaconMyInviteBanner.Accept');
  static const declineKey = Key('BeaconMyInviteBanner.Decline');

  final String beaconId;

  /// The ordinary actions, shown in place of the invitation once resolved.
  final Widget whenNoInvite;

  /// Reloads the Request once the server took the answer.
  /// An accepted invitation admits the viewer as a helper.
  final Future<void> Function({bool accepted})? onAnswered;

  @override
  Widget build(BuildContext context) =>
      // Not wired (isolated widget tests of the Request page): no banner.
      !GetIt.I.isRegistered<AuthorInviteCase>()
      ? whenNoInvite
      : BlocProvider(
          key: ValueKey(beaconId),
          create: (_) {
            final cubit = BeaconMyInviteCubit(
              beaconId: beaconId,
              onAnswered: onAnswered,
            );
            unawaited(cubit.load());
            return cubit;
          },
          child: BlocBuilder<BeaconMyInviteCubit, BeaconMyInviteState>(
            builder: (context, state) {
              if (state.loading) return const SizedBox.shrink();
              final invite = state.invite;
              if (invite == null) return whenNoInvite;
              final cubit = context.read<BeaconMyInviteCubit>();

              Future<void> decline() async {
                final message = await showInviteDeclineDialog(context);
                if (!context.mounted || message == null) return;
                await cubit.decline(message: message);
              }

              return Padding(
                padding: EdgeInsets.only(top: context.tt.rowGap),
                child: ActivityInviteCard(
                  beaconId: beaconId,
                  inviter: state.inviter,
                  note: invite.note ?? '',
                  framed: false,
                  busy: state.busy,
                  acceptKey: acceptKey,
                  declineKey: declineKey,
                  onAccept: () => unawaited(cubit.accept()),
                  onDecline: () => unawaited(decline()),
                ),
              );
            },
          ),
        );
}
