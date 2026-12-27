import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/request_attention_predicate.dart';
import 'package:tentura/features/inbox/ui/widget/request_attention_indicators.dart';
import 'package:tentura/features/my_work/domain/derive_my_work_card_attention.dart';
import 'package:tentura/features/my_work/domain/entity/my_work_card_view_model.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

/// U14c's [RequestAttentionIndicators] and the unread messages, in one place
/// on every My Desk card: its top end, before the menu.
///
/// The facts come from [myWorkCardAttentionView] — the same derivation that
/// produces the rows the card's active-event block renders — so the dot and
/// the list cannot disagree (M1).
class MyWorkCardAttentionIndicators extends StatelessWidget {
  const MyWorkCardAttentionIndicators({required this.vm, super.key});

  final MyWorkCardViewModel vm;

  /// The card's attention facts, read from the desk cubit.
  static RequestAttentionFacts _factsOf(
    BuildContext context,
    MyWorkCardViewModel vm,
  ) => myWorkCardAttentionView(
    beaconId: vm.beaconId,
    attention: context.select(
      (MyWorkCubit c) => c.state.attentionByBeacon[vm.beaconId],
    ),
    viewerArchived: vm.viewerArchived,
  ).facts;

  /// Whether there is anything to show, for a host that spaces it.
  static bool isVisible(BuildContext context, MyWorkCardViewModel vm) =>
      requestHasDot(_factsOf(context, vm)) || vm.roomUnreadCount > 0;

  // The obligation block under the header lists every live obligation, so
  // only the dot and the unread messages are left for this slot.
  @override
  Widget build(BuildContext context) {
    final unread = vm.roomUnreadCount;
    final dot = RequestAttentionIndicators(
      facts: _factsOf(context, vm),
      showCount: false,
    );
    if (unread <= 0) return dot;
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: context.tt.tightGap,
      children: [
        dot,
        ExcludeSemantics(
          // The latest-message line already says the count.
          excluding: vm.hasRoomLatestMessage,
          child: Text(
            L10n.of(context)!.myWorkUnreadCount(unread),
            style: theme.textTheme.labelSmall!.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}
