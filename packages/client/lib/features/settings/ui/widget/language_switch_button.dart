import 'package:get_it/get_it.dart';
import 'package:flutter/material.dart';

import 'package:tentura/ui/l10n/l10n.dart';

import '../bloc/settings_cubit.dart';
import 'settings_value_tile.dart';

class LanguageSwitchButton extends StatelessWidget {
  const LanguageSwitchButton({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    return BlocSelector<SettingsCubit, SettingsState, String>(
      bloc: GetIt.I<SettingsCubit>(),
      selector: (state) => state.localePreference,
      builder: (_, localePreference) => SettingsValueTile<String>(
        icon: Icons.language_outlined,
        title: l10n.labelLanguage,
        choices: {
          kLocalePreferenceSystem: l10n.languageSystem,
          kLocalePreferenceEn: l10n.english,
          kLocalePreferenceRu: l10n.russian,
        },
        selected: localePreference,
        onSelected: GetIt.I<SettingsCubit>().setLocalePreference,
      ),
    );
  }
}
