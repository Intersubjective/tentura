import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../bloc/noisy_wall_cubit.dart';

/// Settings switch for noisy-contact walls in the user's own frame. The row
/// waits for its switch until the value is known, so it never shows a guessed
/// state, and goes away if the value cannot be read.
class NoisyWallTile extends StatelessWidget {
  const NoisyWallTile({this.cubit, super.key});

  /// The value a Settings list beside an open page already loaded.
  final NoisyWallCubit? cubit;

  @override
  Widget build(BuildContext context) => switch (cubit) {
    final cubit? => BlocProvider.value(
      value: cubit,
      child: const _NoisyWallTileBody(),
    ),
    null => BlocProvider(
      create: (_) {
        final cubit = NoisyWallCubit();
        unawaited(cubit.fetch());
        return cubit;
      },
      child: const _NoisyWallTileBody(),
    ),
  };
}

class _NoisyWallTileBody extends StatelessWidget {
  const _NoisyWallTileBody();

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    return TenturaAnimatedHeight(
      child: BlocSelector<NoisyWallCubit, NoisyWallState, (bool?, bool)>(
        selector: (state) => (state.enabled, state.isLoading),
        builder: (context, value) {
          final (enabled, loading) = value;
          if (enabled == null && !loading) return const SizedBox.shrink();
          final cubit = context.read<NoisyWallCubit>();
          final toggle = enabled == null
              ? null
              : () => unawaited(cubit.set(enabled: !enabled));
          return MergeSemantics(
            child: TenturaMenuTile(
              canRequestFocus: false,
              icon: Icons.volume_off_outlined,
              title: l10n.settingsNoisyWall,
              subtitle: l10n.settingsNoisyWallHint,
              opensPage: false,
              enabled: true,
              onTap: toggle,
              trailing: TenturaMenuSwitch(
                value: enabled,
                onChanged: (_) => toggle?.call(),
              ),
            ),
          );
        },
      ),
    );
  }
}
