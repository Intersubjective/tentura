import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_fact_card.dart';
import 'package:tentura/domain/util/beacon_pinned_facts.dart';
import 'package:tentura/features/beacon_threads/ui/widget/fact_add_menu_button.dart';
import 'package:tentura/features/beacon_threads/ui/widget/fact_picker_sheet.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/util/beacon_fact_actions.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_fact_composer_sheet.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_pinned_fact_card.dart';
import 'package:tentura/ui/l10n/l10n.dart';

Future<void> showBeaconPinnedFactsSheet(
  BuildContext pageContext, {
  required BeaconViewCubit cubit,
  String? initialFactId,
}) async {
  final seenAtOpen = cubit.state.pinnedFactsSeenAt;
  try {
    final anchor = initialFactId == null ? null : GlobalKey();
    final closed = showTenturaAdaptiveSheet<void>(
      context: pageContext,
      showSnackBars: true,
      useBottomSafeArea: true,
      limitCompactHeight: true,
      builder: (ctx) => _BeaconPinnedFactsSheetBody(
        cubit: cubit,
        pageContext: pageContext,
        newSince: seenAtOpen,
        initialFactId: initialFactId,
        anchor: anchor,
      ),
    );
    if (anchor != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final context = anchor.currentContext;
        if (context == null) return;
        final target = context.findRenderObject();
        final list = Scrollable.maybeOf(context, axis: Axis.vertical);
        if (target != null && list != null) {
          list.position.ensureVisible(target);
        }
      });
    }
    await closed;
  } finally {
    cubit.markPinnedFactsSeen();
  }
}

class _BeaconPinnedFactsSheetBody extends StatelessWidget {
  const _BeaconPinnedFactsSheetBody({
    required this.cubit,
    required this.pageContext,
    required this.newSince,
    required this.initialFactId,
    required this.anchor,
  });

  final BeaconViewCubit cubit;
  final BuildContext pageContext;
  final DateTime? newSince;
  final String? initialFactId;
  final GlobalKey? anchor;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;

    return BlocBuilder<BeaconViewCubit, BeaconViewState>(
      bloc: cubit,
      buildWhen: (p, c) =>
          p.factCards != c.factCards ||
          p.canCoordinateInBeaconRoom != c.canCoordinateInBeaconRoom,
      builder: (context, state) {
        final facts = activePinnedFacts(state.factCards);
        final canAdd = state.canCoordinateInBeaconRoom;
        final viewerId = state.myProfile.id;

        Widget cardFor(BeaconFactCard fact) => BeaconPinnedFactCard(
          key: fact.id == initialFactId ? anchor : null,
          fact: fact,
          l10n: l10n,
          isNew: pinnedFactIsNew(
            fact: fact,
            seenAt: newSince,
            viewerUserId: viewerId,
          ),
          showPointerManage: true,
          onManage: () => unawaited(
            showBeaconFactActions(
              pageContext,
              cubit: cubit,
              fact: fact,
              allowMutation: canAdd,
            ),
          ),
        );

        return FocusScope(
          child: FocusTraversalGroup(
            policy: WidgetOrderTraversalPolicy(
              requestFocusCallback:
                  (
                    node, {
                    alignment,
                    alignmentPolicy,
                    duration,
                    curve,
                  }) {
                    // From the fixed controls, Tab enters at the top of the
                    // list and Shift+Tab re-enters at the bottom.
                    FocusTraversalPolicy.defaultTraversalRequestFocusCallback(
                      node,
                      alignment: alignment,
                      alignmentPolicy: switch (alignmentPolicy) {
                        ScrollPositionAlignmentPolicy.keepVisibleAtStart =>
                          ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
                        ScrollPositionAlignmentPolicy.keepVisibleAtEnd =>
                          ScrollPositionAlignmentPolicy.keepVisibleAtStart,
                        _ => alignmentPolicy,
                      },
                      duration: duration,
                      curve: curve,
                    );
                  },
            ),
            child: TenturaSheetBody(
              header: TenturaSheetHeader(title: l10n.beaconFactsSheetTitle),
              footer: canAdd
                  ? Padding(
                      padding: EdgeInsetsDirectional.only(
                        start: tt.screenHPadding,
                        end: tt.screenHPadding,
                        bottom: tt.rowGap,
                      ),
                      child: FactAddMenuButton(
                        onNewFact: () => unawaited(
                          showBeaconFactComposerSheet(
                            pageContext,
                            cubit: cubit,
                          ),
                        ),
                        onPickFromAvailable: () => unawaited(
                          showFactPickFromAvailableSheet(
                            pageContext,
                            beaconId: cubit.state.beacon.id,
                            isPost: false,
                            onBrought: cubit.refreshFactCards,
                          ),
                        ),
                      ),
                    )
                  : null,
              // Mount offscreen controls so reverse Tab can reach the last card.
              child: facts.isEmpty
                  ? Text(
                      l10n.beaconFactsSheetEmpty,
                      style: TenturaText.bodyMedium(tt.textMuted),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (index, fact) in facts.indexed) ...[
                          if (index > 0) SizedBox(height: tt.rowGap),
                          FocusTraversalGroup(
                            key: ValueKey(fact.id),
                            child: cardFor(fact),
                          ),
                        ],
                      ],
                    ),
            ),
          ),
        );
      },
    );
  }
}
