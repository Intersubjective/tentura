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
}) async {
  final seenAtOpen = cubit.state.pinnedFactsSeenAt;
  try {
    await showTenturaAdaptiveSheet<void>(
      context: pageContext,
      showSnackBars: true,
      builder: (ctx) => _BeaconPinnedFactsSheetBody(
        cubit: cubit,
        pageContext: pageContext,
        newSince: seenAtOpen,
      ),
    );
  } finally {
    cubit.markPinnedFactsSeen();
  }
}

class _BeaconPinnedFactsSheetBody extends StatelessWidget {
  const _BeaconPinnedFactsSheetBody({
    required this.cubit,
    required this.pageContext,
    required this.newSince,
  });

  final BeaconViewCubit cubit;
  final BuildContext pageContext;
  final DateTime? newSince;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final maxH = MediaQuery.sizeOf(context).height * 0.9;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            tt.screenHPadding,
            tt.tightGap * 2,
            tt.screenHPadding,
            tt.rowGap,
          ),
          child: BlocBuilder<BeaconViewCubit, BeaconViewState>(
            bloc: cubit,
            buildWhen: (p, c) =>
                p.factCards != c.factCards ||
                p.canCoordinateInBeaconRoom != c.canCoordinateInBeaconRoom,
            builder: (context, state) {
              final facts = activePinnedFacts(state.factCards);
              final canAdd = state.canCoordinateInBeaconRoom;
              final viewerId = state.myProfile.id;

              Widget cardFor(BeaconFactCard fact) => BeaconPinnedFactCard(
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
                              ScrollPositionAlignmentPolicy
                                  .keepVisibleAtStart =>
                                ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
                              ScrollPositionAlignmentPolicy.keepVisibleAtEnd =>
                                ScrollPositionAlignmentPolicy
                                    .keepVisibleAtStart,
                              _ => alignmentPolicy,
                            },
                            duration: duration,
                            curve: curve,
                          );
                        },
                  ),
                  child: Column(
                    // Size to content (capped by maxHeight): an empty or short
                    // list opened a near-full-screen sheet (UI review).
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // A way out besides the scrim (#497).
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              l10n.beaconFactsSheetTitle,
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                          ),
                          IconButton(
                            tooltip: l10n.buttonClose,
                            onPressed: () => Navigator.of(context).maybePop(),
                            icon: Icon(Icons.close, size: tt.iconSize),
                          ),
                        ],
                      ),
                      SizedBox(height: tt.rowGap),
                      Flexible(
                        child: facts.isEmpty
                            ? Text(
                                l10n.beaconFactsSheetEmpty,
                                style: TenturaText.bodyMedium(tt.textMuted),
                              )
                            // Keep offscreen controls in the traversal order so
                            // reverse Tab can reach the last card immediately.
                            : SingleChildScrollView(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    for (final (index, fact)
                                        in facts.indexed) ...[
                                      if (index > 0)
                                        SizedBox(height: tt.rowGap),
                                      FocusTraversalGroup(
                                        key: ValueKey(fact.id),
                                        child: cardFor(fact),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                      ),
                      if (canAdd) ...[
                        SizedBox(height: tt.rowGap),
                        FactAddMenuButton(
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
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
