import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../bloc/settings_cubit.dart';
import 'settings_value_tile.dart';

String chatTintLabel(L10n l10n, TenturaChatTint tint) => switch (tint) {
  TenturaChatTint.neutral => l10n.chatBackgroundTintNeutral,
  TenturaChatTint.sand => l10n.chatBackgroundTintSand,
  TenturaChatTint.sage => l10n.chatBackgroundTintSage,
  TenturaChatTint.rose => l10n.chatBackgroundTintRose,
  TenturaChatTint.lilac => l10n.chatBackgroundTintLilac,
};

String chatPatternLabel(L10n l10n, TenturaChatPattern pattern) =>
    switch (pattern) {
      TenturaChatPattern.none => l10n.chatBackgroundPatternNone,
      TenturaChatPattern.doodles => l10n.chatBackgroundPatternDoodles,
      TenturaChatPattern.dots => l10n.chatBackgroundPatternDots,
      TenturaChatPattern.waves => l10n.chatBackgroundPatternWaves,
    };

/// Settings row with the chosen chat background; opens its page.
class ChatBackgroundTile extends StatelessWidget {
  const ChatBackgroundTile({required this.onTap, super.key});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    return BlocSelector<
      SettingsCubit,
      SettingsState,
      TenturaChatBackgroundStyle
    >(
      bloc: GetIt.I<SettingsCubit>(),
      selector: (state) => state.chatBackground,
      builder: (_, style) => SettingsValueRow(
        icon: Icons.wallpaper_outlined,
        title: l10n.chatBackgroundTitle,
        value:
            '${chatTintLabel(l10n, style.tint)} · '
            '${chatPatternLabel(l10n, style.pattern)}',
        onTap: onTap,
      ),
    );
  }
}

/// Hands the background chosen in Settings to every chat below.
class ChosenChatBackground extends StatelessWidget {
  const ChosenChatBackground({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      BlocSelector<SettingsCubit, SettingsState, TenturaChatBackgroundStyle>(
        bloc: GetIt.I<SettingsCubit>(),
        selector: (state) => state.chatBackground,
        builder: (_, style) =>
            TenturaChatBackgroundScope(style: style, child: child),
      );
}
