import 'package:flutter/material.dart';

import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../domain/entity/constellation_layout_snapshot.dart';
import '../bloc/constellation_cubit.dart';
import 'constellation_layout_history_sheet.dart';
import 'constellation_tidied_snack_bar.dart';

/// Shared Arrange actions for the overflow menu (#938 toolbar ⋯).
class ConstellationArrangeActions {
  ConstellationArrangeActions._();

  static Future<void> showOverflowMenu(
    BuildContext context, {
    required ConstellationCubit cubit,
  }) => showTenturaAdaptiveSheet<void>(
    context: context,
    builder: (_) => _ConstellationArrangeOverflowMenu(
      cubit: cubit,
      onTidy: () async {
        final count = await cubit.tidyUp();
        if (count > 0 && context.mounted) {
          showConstellationTidiedSnackBar(
            context,
            count: count,
            onUndo: cubit.undoArrangement,
          );
        }
      },
    ),
  );
}

class _ConstellationArrangeOverflowMenu extends StatefulWidget {
  const _ConstellationArrangeOverflowMenu({
    required this.cubit,
    required this.onTidy,
  });

  final ConstellationCubit cubit;
  final VoidCallback onTidy;

  @override
  State<_ConstellationArrangeOverflowMenu> createState() =>
      _ConstellationArrangeOverflowMenuState();
}

class _ConstellationArrangeOverflowMenuState
    extends State<_ConstellationArrangeOverflowMenu> {
  bool _automatic = false;

  @override
  Widget build(BuildContext context) =>
      BlocSelector<ConstellationCubit, ConstellationState, bool>(
        bloc: widget.cubit,
        selector: (state) =>
            state.placementPhase == ConstellationPlacementPhase.idle,
        builder: _buildMenu,
      );

  Widget _buildMenu(BuildContext context, bool enabled) {
    final cubit = widget.cubit;
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final navigator = Navigator.of(context);

    VoidCallback? close(VoidCallback action) => enabled
        ? () {
            navigator.pop();
            action();
          }
        : null;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: tt.screenHPadding,
          right: tt.screenHPadding,
          bottom: tt.rowGap,
        ),
        child: SingleChildScrollView(
          child: TenturaMenuGroup.section(
            title: _automatic
                ? l10n.constellationAutomaticLayout
                : l10n.constellationArrange,
            children: _automatic
                ? [
                    TenturaMenuTile(
                      icon: Icons.arrow_back,
                      title: l10n.buttonBack,
                      opensPage: false,
                      onTap: () => setState(() => _automatic = false),
                    ),
                    TenturaMenuTile(
                      icon: Icons.auto_fix_high,
                      title: l10n.constellationTidyUp,
                      opensPage: false,
                      onTap: close(widget.onTidy),
                    ),
                    TenturaMenuTile(
                      icon: Icons.auto_fix_high,
                      title: l10n.constellationRearrange,
                      opensPage: false,
                      onTap: close(cubit.rearrangeFreeNodes),
                    ),
                    TenturaMenuTile(
                      icon: Icons.shuffle,
                      title: l10n.constellationRearrangeEveryone,
                      opensPage: false,
                      onTap: close(cubit.previewRearrangeAll),
                    ),
                  ]
                : [
                    TenturaMenuTile(
                      icon: Icons.auto_fix_high,
                      title: l10n.constellationAutomaticLayout,
                      onTap: enabled
                          ? () => setState(() => _automatic = true)
                          : null,
                    ),
                    TenturaMenuTile(
                      icon: Icons.favorite_outline,
                      title: l10n.constellationSaveFavourite,
                      opensPage: false,
                      onTap: close(
                        () => _saveFavourite(
                          navigator.context,
                          cubit: cubit,
                          messenger: messenger,
                        ),
                      ),
                    ),
                    TenturaMenuTile(
                      icon: Icons.restore,
                      title: l10n.constellationRestoreFavourite,
                      opensPage: false,
                      onTap: close(cubit.restoreFavouriteLayout),
                    ),
                    TenturaMenuTile(
                      icon: Icons.history,
                      title: l10n.constellationLayoutHistory,
                      onTap: close(
                        () => showConstellationLayoutHistorySheet(
                          navigator.context,
                          cubit: cubit,
                        ),
                      ),
                    ),
                    TenturaMenuTile(
                      icon: Icons.restart_alt,
                      title: l10n.constellationResetPositions,
                      opensPage: false,
                      onTap: close(() async {
                        final snackbarContext = messenger?.context;
                        if (!await cubit.resetAllPositions(saveHistory: true) &&
                            snackbarContext != null &&
                            snackbarContext.mounted) {
                          showSnackBar(
                            snackbarContext,
                            text: l10n.constellationResetPositionsFailed,
                            isError: true,
                          );
                        }
                      }),
                    ),
                  ],
          ),
        ),
      ),
    );
  }
}

/// A first save writes at once. Replacing a favourite asks first, and asks
/// again whenever the favourite changed before the viewer answered.
Future<void> _saveFavourite(
  BuildContext context, {
  required ConstellationCubit cubit,
  required ScaffoldMessengerState? messenger,
}) async {
  final l10n = L10n.of(context)!;
  var expectedId = '';
  while (true) {
    final outcome = await cubit.saveFavouriteLayout(expectedId: expectedId);
    if (outcome case FavouriteChanged(:final currentId)) {
      expectedId = currentId;
      if (currentId.isEmpty) continue;
      if (!context.mounted) return;
      final replace = await TenturaConfirmDialog.show(
        context: context,
        title: l10n.constellationReplaceFavouriteTitle,
        confirmLabel: l10n.constellationReplaceFavouriteConfirm,
        cancelLabel: l10n.buttonCancel,
      );
      if (replace != true) return;
      continue;
    }
    switch (outcome) {
      case FavouriteSaveUncertain():
        showSnackBarOn(
          messenger,
          text: l10n.constellationFavouriteSaveUncertain,
        );
      case FavouriteSaveFailed():
        // The cubit has already logged the error.
        showSnackBarOn(messenger, text: l10n.constellationFavouriteSaveFailed);
      case null || FavouriteSaved() || FavouriteChanged():
    }
    return;
  }
}

/// @deprecated Use [ConstellationArrangeActions.showOverflowMenu] from the
/// arranging toolbar. Kept as a thin redirect for any stale call sites.
Future<void> showConstellationArrangeSheet(
  BuildContext context, {
  required ConstellationCubit cubit,
}) => ConstellationArrangeActions.showOverflowMenu(context, cubit: cubit);
