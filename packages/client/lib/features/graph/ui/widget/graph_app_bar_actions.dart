import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/show_anchored_popup_menu.dart';

import '../../domain/entity/edge_details.dart';
import '../../domain/entity/graph_mode.dart';
import '../../domain/entity/node_details.dart';
import '../bloc/graph_cubit.dart';

enum _GenealogyToolbarOverflowAction {
  back,
  fit,
  reset,
  openDetails,
}

/// Graph navigation and focus actions for [TenturaTopBar.actions].
class GraphAppBarActions extends StatefulWidget {
  const GraphAppBarActions({
    required this.legendExpanded,
    required this.onToggleLegend,
    super.key,
  });

  final bool legendExpanded;
  final VoidCallback onToggleLegend;

  @override
  State<GraphAppBarActions> createState() => _GraphAppBarActionsState();
}

class _GraphAppBarActionsState extends State<GraphAppBarActions> {
  GraphController<NodeDetails, EdgeDetails>? _controller;

  @override
  void dispose() {
    _controller?.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) {
      return;
    }
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.idle ||
        phase == SchedulerPhase.postFrameCallbacks) {
      setState(() {});
      return;
    }
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        setState(() {});
      }
    });
  }

  void _attachController(
    GraphController<NodeDetails, EdgeDetails> controller,
  ) {
    if (_controller == controller) {
      return;
    }
    _controller?.removeListener(_onControllerChanged);
    _controller = controller;
    controller.addListener(_onControllerChanged);
  }

  void _openNodeDetails(NodeDetails node) {
    final screenCubit = context.read<ScreenCubit>();
    switch (node) {
      case final UserNode n:
        screenCubit.showProfile(n.id);
      case final GenealogyUserNode n:
        screenCubit.showProfile(n.user.id);
      case final BeaconNode n:
        screenCubit.showBeacon(n.id);
      case GenealogyDeletedNode() || FieldDraftNode() || FieldPhantomNode():
        break;
      case FieldPersonNode(:final person):
        screenCubit.showProfile(person.id);
      case final FieldBeaconNode n:
        screenCubit.showBeacon(n.id);
    }
  }

  IconButton _navIconButton({
    required Key key,
    required String tooltip,
    required VoidCallback? onPressed,
    required IconData icon,
    required double minSize,
  }) {
    return IconButton(
      key: key,
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon),
      constraints: BoxConstraints(
        minWidth: minSize,
        minHeight: minSize,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<GraphCubit, GraphState>(
      buildWhen: (previous, current) =>
          previous.isLoading != current.isLoading ||
          previous.focus != current.focus ||
          previous.focusPathDepth != current.focusPathDepth ||
          previous.hiddenNeighborCounts != current.hiddenNeighborCounts,
      builder: (context, graphState) {
        final cubit = context.read<GraphCubit>();
        final controller = cubit.graphController;
        _attachController(controller);

        final l10n = L10n.of(context)!;
        final tt = context.tt;
        final mode = cubit.mode;

        NodeDetails? focusedNode;
        final focusId = graphState.focus;
        if (focusId.isNotEmpty) {
          for (final node in controller.nodes) {
            if (node.id == focusId) {
              focusedNode = node;
              break;
            }
          }
        }

        final focused = focusedNode;
        final canFit = controller.canLayout && !controller.isLayoutSettling;

        ({String tooltip, IconData icon})? openDetails;
        if (focused != null && mode != GraphMode.trust) {
          openDetails = switch (focused) {
            UserNode() || GenealogyUserNode() => (
              tooltip: l10n.profile,
              icon: Icons.person_outline,
            ),
            BeaconNode(:final beacon) => (
              tooltip: beacon.kind == BeaconKind.post
                  ? l10n.constellationOpenPost
                  : l10n.openBeacon,
              icon: Icons.flag_outlined,
            ),
            FieldPersonNode() => (
              tooltip: l10n.profile,
              icon: Icons.person_outline,
            ),
            FieldBeaconNode(:final kind) => (
              tooltip: kind == BeaconKind.post
                  ? l10n.constellationOpenPost
                  : l10n.openBeacon,
              icon: Icons.flag_outlined,
            ),
            GenealogyDeletedNode() ||
            FieldDraftNode() ||
            FieldPhantomNode() => null,
          };
        }

        final contextActions = <Widget>[];
        if (openDetails != null && focused != null) {
          contextActions.add(
            _navIconButton(
              key: TestIds.key(TestIds.graphOpenDetails),
              tooltip: openDetails.tooltip,
              onPressed: () => _openNodeDetails(focused),
              icon: openDetails.icon,
              minSize: tt.buttonHeight,
            ),
          );
        }

        final compactGenealogy =
            mode == GraphMode.genealogy &&
            context.windowClass == WindowClass.compact;

        if (compactGenealogy) {
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TenturaTopBarControl(
                key: TestIds.key(TestIds.graphFit),
                label: l10n.graphFitPath,
                icon: Icons.fit_screen_outlined,
                tooltip: l10n.graphFitPath,
                onPressed: canFit ? cubit.fitCurrentPath : null,
                collapsed: true,
              ),
              IconButton(
                tooltip: widget.legendExpanded
                    ? l10n.graphLegendClose
                    : l10n.graphLegendOpen,
                onPressed: widget.onToggleLegend,
                icon: const Icon(Icons.legend_toggle),
                isSelected: widget.legendExpanded,
                constraints: BoxConstraints(
                  minWidth: tt.buttonHeight,
                  minHeight: tt.buttonHeight,
                ),
              ),
              IconButton(
                key: const Key('invite_genealogy.toolbar.overflow'),
                tooltip: MaterialLocalizations.of(context).moreButtonTooltip,
                icon: const Icon(Icons.more_vert),
                onPressed: () => unawaited(
                  _showGenealogyOverflowMenu(
                    context,
                    l10n: l10n,
                    tt: tt,
                    canGoBack: graphState.focusPathDepth > 1,
                    canFit: canFit,
                    openDetails: openDetails,
                    onBack: cubit.popFocus,
                    onFit: cubit.fitCurrentPath,
                    onReset: cubit.resetToEgo,
                    onOpenDetails: focused == null
                        ? null
                        : () => _openNodeDetails(focused),
                  ),
                ),
                constraints: BoxConstraints(
                  minWidth: tt.buttonHeight,
                  minHeight: tt.buttonHeight,
                ),
              ),
            ],
          );
        }

        final navActions = <Widget>[];
        switch (mode) {
          case GraphMode.trust:
          case GraphMode.genealogy:
            navActions.addAll([
              _navIconButton(
                key: TestIds.key(TestIds.graphBack),
                tooltip: l10n.graphBack,
                onPressed: graphState.focusPathDepth > 1
                    ? cubit.popFocus
                    : null,
                // Not a second back arrow next to the bar's own: this steps
                // back through focus history inside the graph.
                icon: Icons.undo,
                minSize: tt.buttonHeight,
              ),
              _navIconButton(
                key: TestIds.key(TestIds.graphFit),
                tooltip: l10n.graphFitPath,
                onPressed: canFit ? cubit.fitCurrentPath : null,
                icon: Icons.fit_screen_outlined,
                minSize: tt.buttonHeight,
              ),
              _navIconButton(
                key: TestIds.key(TestIds.graphResetToEgo),
                tooltip: mode == GraphMode.genealogy
                    ? l10n.graphResetGenealogyOrigin
                    : l10n.graphResetToEgo,
                onPressed: cubit.resetToEgo,
                icon: Icons.home_outlined,
                minSize: tt.buttonHeight,
              ),
            ]);
          case GraphMode.forwards:
            navActions.add(
              _navIconButton(
                key: TestIds.key(TestIds.graphCenterView),
                tooltip: l10n.graphCenterView,
                onPressed: canFit
                    ? () => cubit.jumpToEgo(resetScale: true)
                    : null,
                icon: Icons.center_focus_strong_outlined,
                minSize: tt.buttonHeight,
              ),
            );
          case GraphMode.constellation:
            break;
        }

        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ...contextActions,
            ...navActions,
            IconButton(
              tooltip: widget.legendExpanded
                  ? l10n.graphLegendClose
                  : l10n.graphLegendOpen,
              onPressed: widget.onToggleLegend,
              // Same glyph as My field's legend control.
              icon: const Icon(Icons.legend_toggle),
              isSelected: widget.legendExpanded,
              constraints: BoxConstraints(
                minWidth: tt.buttonHeight,
                minHeight: tt.buttonHeight,
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _showGenealogyOverflowMenu(
    BuildContext context, {
    required L10n l10n,
    required TenturaTokens tt,
    required bool canGoBack,
    required bool canFit,
    required ({String tooltip, IconData icon})? openDetails,
    required VoidCallback onBack,
    required VoidCallback onFit,
    required VoidCallback onReset,
    required VoidCallback? onOpenDetails,
  }) async {
    PopupMenuItem<_GenealogyToolbarOverflowAction> item({
      required _GenealogyToolbarOverflowAction value,
      required IconData icon,
      required String label,
      required Key key,
      bool enabled = true,
    }) => PopupMenuItem(
      key: key,
      value: value,
      enabled: enabled,
      child: Row(
        children: [
          Icon(
            icon,
            size: tt.iconSize,
            color: Theme.of(context).colorScheme.onSurface,
          ),
          SizedBox(width: tt.rowGap),
          Flexible(child: Text(label)),
        ],
      ),
    );

    final action = await showAnchoredPopupMenu<_GenealogyToolbarOverflowAction>(
      anchorContext: context,
      items: [
        if (openDetails != null && onOpenDetails != null)
          item(
            value: _GenealogyToolbarOverflowAction.openDetails,
            icon: openDetails.icon,
            label: openDetails.tooltip,
            key: TestIds.key(TestIds.graphOpenDetails),
          ),
        item(
          value: _GenealogyToolbarOverflowAction.back,
          icon: Icons.undo,
          label: l10n.graphBack,
          key: TestIds.key(TestIds.graphBack),
          enabled: canGoBack,
        ),
        item(
          value: _GenealogyToolbarOverflowAction.fit,
          icon: Icons.fit_screen_outlined,
          label: l10n.graphFitPath,
          key: TestIds.key(TestIds.graphFit),
          enabled: canFit,
        ),
        item(
          value: _GenealogyToolbarOverflowAction.reset,
          icon: Icons.home_outlined,
          label: l10n.graphResetGenealogyOrigin,
          key: TestIds.key(TestIds.graphResetToEgo),
        ),
      ],
    );
    if (!context.mounted) return;
    switch (action) {
      case _GenealogyToolbarOverflowAction.openDetails:
        onOpenDetails?.call();
      case _GenealogyToolbarOverflowAction.back:
        if (canGoBack) onBack();
      case _GenealogyToolbarOverflowAction.fit:
        if (canFit) onFit();
      case _GenealogyToolbarOverflowAction.reset:
        onReset();
      case null:
        break;
    }
  }
}
