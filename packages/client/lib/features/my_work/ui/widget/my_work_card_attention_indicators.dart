import 'package:flutter/material.dart';

import 'package:tentura/domain/attention/request_attention_predicate.dart';
import 'package:tentura/features/my_work/domain/derive_my_work_card_attention.dart';
import 'package:tentura/features/my_work/domain/entity/my_work_card_view_model.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

/// Whether the Request has news the viewer has not cleared: the dot after the
/// title of every My Desk card.
///
/// The facts come from [myWorkCardAttentionView] — the same derivation that
/// produces the rows the card's active-event block renders — so the dot and
/// the list cannot disagree (M1).
bool myWorkCardHasDot(BuildContext context, MyWorkCardViewModel vm) =>
    requestHasDot(
      myWorkCardAttentionView(
        beaconId: vm.beaconId,
        attention: context.select(
          (MyWorkCubit c) => c.state.attentionByBeacon[vm.beaconId],
        ),
        viewerArchived: vm.viewerArchived,
      ).facts,
    );

/// The number of unread messages at the top end of a My Desk card, before the
/// menu. The obligation block under the header lists every live obligation, so
/// they have no number here.
class MyWorkCardUnreadCount extends StatelessWidget {
  const MyWorkCardUnreadCount({required this.vm, super.key});

  final MyWorkCardViewModel vm;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ExcludeSemantics(
      // The latest-message line already says the count.
      excluding: vm.hasRoomLatestMessage,
      child: Text(
        L10n.of(context)!.myWorkUnreadCount(vm.roomUnreadCount),
        style: theme.textTheme.labelSmall!.copyWith(
          color: theme.colorScheme.primary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
