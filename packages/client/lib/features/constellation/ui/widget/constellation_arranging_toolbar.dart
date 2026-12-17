import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../bloc/constellation_cubit.dart';
import '../bloc/constellation_selection_cubit.dart';
import 'constellation_arrange_actions.dart';
import 'constellation_selection_layers.dart';
import 'constellation_tidied_snack_bar.dart';

/// Field «Arranging» toolbar (#938); default top chrome on the map body.
class ConstellationArrangingToolbar extends StatelessWidget {
  const ConstellationArrangingToolbar({
    required this.cubit,
    this.peopleTagsEnabled = true,
    this.topEmbedded = false,
    this.sharedRow,
    super.key,
  });

  final ConstellationCubit cubit;
  final bool peopleTagsEnabled;

  /// Rendered in the capped top chrome row instead of the bottom map overlay.
  final bool topEmbedded;

  /// The visibility row shares its scroll strip on phones and sits beside
  /// the tools on desktop. A preview gives the toolbar a row of its own.
  final WindowClass? sharedRow;

  @override
  Widget build(BuildContext context) {
    final selection = maybeConstellationSelection(context);
    if (selection == null) return const SizedBox.shrink();
    return BlocBuilder<
      ConstellationSelectionCubit,
      ConstellationMultiSelection
    >(
      bloc: selection,
      builder: (context, state) {
        if (!state.arranging || cubit.state.isComposing) {
          return const SizedBox.shrink();
        }
        final tt = context.tt;
        final l10n = L10n.of(context)!;
        final theme = Theme.of(context);
        final enabled =
            cubit.state.placementPhase == ConstellationPlacementPhase.idle;
        final showSelectionRow = !state.isEmpty || state.sector != null;
        final inStrip = sharedRow == WindowClass.compact;
        final inline = sharedRow == WindowClass.expanded;
        final outerPadding = inStrip
            ? EdgeInsets.zero
            : topEmbedded
            ? EdgeInsets.symmetric(
                horizontal: tt.screenHPadding,
                vertical: inline ? 0 : tt.tightGap,
              )
            : EdgeInsets.all(tt.rowGap);
        final tools = showSelectionRow
            ? ConstellationSelectionBar(
                cubit: cubit,
                peopleTagsEnabled: peopleTagsEnabled,
                arrangingEmbedded: true,
                inline: inline,
              )
            : StreamBuilder<void>(
                stream: cubit.arrangementHistoryChanges,
                builder: (context, _) => _mainToolbarRow(
                  context,
                  cubit: cubit,
                  selection: selection,
                  enabled: enabled,
                ),
              );
        final inner = DecoratedBox(
          key: const Key('constellation.arranging.toolbar'),
          decoration: topEmbedded
              ? const BoxDecoration()
              : BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(tt.cardRadius),
                  boxShadow: [
                    BoxShadow(
                      color: theme.shadowColor.withValues(alpha: 0.18),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: topEmbedded ? 0 : tt.screenHPadding,
              vertical: inStrip ? 0 : tt.tightGap,
            ),
            child: topEmbedded
                ? tools
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      tools,
                      ListenableBuilder(
                        listenable: RendererBinding.instance.mouseTracker,
                        builder: (context, _) {
                          final mouse = RendererBinding
                              .instance
                              .mouseTracker
                              .mouseIsConnected;
                          return Padding(
                            padding: EdgeInsets.only(top: tt.tightGap),
                            child: Text(
                              mouse
                                  ? l10n.constellationArrangingHintMouse
                                  : l10n.constellationArrangingHintTouch,
                              key: const Key(
                                'constellation.arranging.hint',
                              ),
                              style: theme.textTheme.bodySmall,
                              textAlign: TextAlign.center,
                            ),
                          );
                        },
                      ),
                    ],
                  ),
          ),
        );
        if (topEmbedded) {
          return Padding(padding: outerPadding, child: inner);
        }
        return Padding(
          padding: outerPadding,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: TenturaSpacing.listPaneWidth,
              ),
              child: inner,
            ),
          ),
        );
      },
    );
  }

  Widget _mainToolbarRow(
    BuildContext context, {
    required ConstellationCubit cubit,
    required ConstellationSelectionCubit selection,
    required bool enabled,
  }) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final overflow = IconButton(
      key: const Key('constellation.arranging.more'),
      tooltip: l10n.constellationArrangingMoreActions,
      onPressed: enabled
          ? () => ConstellationArrangeActions.showOverflowMenu(
              context,
              cubit: cubit,
            )
          : null,
      icon: Icon(
        Icons.more_horiz,
        semanticLabel: l10n.constellationArrangingMoreActions,
      ),
    );
    final historyActions = [
      IconButton(
        key: const Key('constellation.arranging.undo'),
        tooltip: l10n.constellationUndo,
        onPressed: enabled && cubit.canUndoArrangement
            ? () => unawaited(cubit.undoArrangement())
            : null,
        icon: Icon(Icons.undo, semanticLabel: l10n.constellationUndo),
      ),
      IconButton(
        key: const Key('constellation.arranging.redo'),
        tooltip: l10n.constellationRedo,
        onPressed: enabled && cubit.canRedoArrangement
            ? () => unawaited(cubit.redoArrangement())
            : null,
        icon: Icon(Icons.redo, semanticLabel: l10n.constellationRedo),
      ),
    ];
    final tidy = TextButton.icon(
      key: const Key('constellation.arranging.tidy'),
      onPressed: enabled
          ? () async {
              final count = await cubit.tidyUp();
              if (count > 0 && context.mounted) {
                showConstellationTidiedSnackBar(
                  context,
                  count: count,
                  onUndo: cubit.undoArrangement,
                );
              }
            }
          : null,
      icon: const Icon(Icons.auto_fix_high),
      label: Text(l10n.constellationTidyUp),
    );
    final select = TextButton.icon(
      key: const Key('constellation.arranging.select'),
      onPressed: enabled
          ? () => selection.setSelecting(!selection.state.selecting)
          : null,
      icon: Icon(
        Icons.crop_square,
        color: selection.state.selecting
            ? Theme.of(context).colorScheme.primary
            : null,
      ),
      label: Text(l10n.constellationArrangingSelect),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact =
            topEmbedded &&
            windowClassForWidth(constraints.maxWidth) == WindowClass.compact;
        return Wrap(
          alignment: WrapAlignment.center,
          spacing: tt.tightGap,
          runSpacing: tt.tightGap,
          children: [
            ...historyActions,
            if (compact) ...[
              overflow,
              IconButton(
                key: select.key,
                tooltip: l10n.constellationArrangingSelect,
                onPressed: select.onPressed,
                isSelected: selection.state.selecting,
                icon: Icon(
                  Icons.crop_square,
                  semanticLabel: l10n.constellationArrangingSelect,
                ),
              ),
              IconButton(
                key: tidy.key,
                tooltip: l10n.constellationTidyUp,
                onPressed: tidy.onPressed,
                icon: Icon(
                  Icons.auto_fix_high,
                  semanticLabel: l10n.constellationTidyUp,
                ),
              ),
            ] else ...[
              tidy,
              select,
              overflow,
            ],
          ],
        );
      },
    );
  }
}
