import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_activity_event.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/activity_list.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/beacon_activity_event_presenter.dart';

Future<void> showBeaconActivitySheet(
  BuildContext pageContext, {
  required BeaconViewCubit cubit,
  required void Function(BeaconActivityEvent event) onTapCoordinationEvent,
}) async {
  await showTenturaAdaptiveSheet<void>(
    context: pageContext,
    useBottomSafeArea: true,
    limitCompactHeight: true,
    builder: (ctx) => _BeaconActivitySheetBody(
      cubit: cubit,
      onTapCoordinationEvent: onTapCoordinationEvent,
    ),
  );
}

class _BeaconActivitySheetBody extends StatelessWidget {
  const _BeaconActivitySheetBody({
    required this.cubit,
    required this.onTapCoordinationEvent,
  });

  final BeaconViewCubit cubit;
  final void Function(BeaconActivityEvent event) onTapCoordinationEvent;

  void _onRowTap(BuildContext context, BeaconActivityEvent event) {
    Navigator.of(context).pop();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      onTapCoordinationEvent(event);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;

    return BlocBuilder<BeaconViewCubit, BeaconViewState>(
      bloc: cubit,
      buildWhen: (previous, current) =>
          previous.roomActivityEvents != current.roomActivityEvents ||
          previous.roomParticipants != current.roomParticipants ||
          previous.beacon != current.beacon ||
          previous.isBeaconMine != current.isBeaconMine ||
          previous.closureState != current.closureState,
      builder: (context, state) => TenturaSheetBody(
        header: TenturaSheetHeader(title: l10n.labelBeaconTabLog),
        child: BeaconActivityList(
          timeline: const [],
          beacon: state.beacon,
          isAuthorView: state.isBeaconMine,
          roomActivityEvents: state.closureState?.hadNoFinalCheck == true
              ? omitSkippedFinalCheckActivityEvents(state.roomActivityEvents)
              : state.roomActivityEvents,
          coordinationLogOnly: true,
          onTapCoordinationEvent: (event) => _onRowTap(context, event),
          actors: {
            for (final participant in state.roomParticipants)
              participant.userId: participant,
          },
        ),
      ),
    );
  }
}
