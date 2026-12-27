import 'package:get_it/get_it.dart';
import 'package:flutter/material.dart';

import 'package:tentura/ui/l10n/l10n.dart';

import '../bloc/settings_cubit.dart';
import 'settings_value_tile.dart';

class ThemeSwitchButton extends StatelessWidget {
  const ThemeSwitchButton({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    return BlocSelector<SettingsCubit, SettingsState, ThemeMode>(
      bloc: GetIt.I<SettingsCubit>(),
      selector: (state) => state.themeMode,
      builder: (_, themeMode) => SettingsValueTile<ThemeMode>(
        icon: switch (themeMode) {
          ThemeMode.system => Icons.brightness_auto_outlined,
          ThemeMode.light => Icons.light_mode_outlined,
          ThemeMode.dark => Icons.dark_mode_outlined,
        },
        title: l10n.labelTheme,
        choices: {
          ThemeMode.system: l10n.system,
          ThemeMode.light: l10n.light,
          ThemeMode.dark: l10n.dark,
        },
        selected: themeMode,
        onSelected: GetIt.I<SettingsCubit>().setThemeMode,
      ),
    );
  }
}
