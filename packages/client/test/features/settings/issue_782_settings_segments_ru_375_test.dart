// #782: RU Settings language/theme values must not break words mid-word at
// 375 px. Each row states its current value and offers the rest in a sheet.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/features/settings/ui/widget/language_switch_button.dart';
import 'package:tentura/features/settings/ui/widget/theme_switch_button.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';

class _FakeSettingsCubit extends Fake implements SettingsCubit {
  ThemeMode? chosenTheme;
  String? chosenLocale;

  @override
  Future<void> setThemeMode(ThemeMode themeMode) async =>
      chosenTheme = themeMode;

  @override
  Future<void> setLocalePreference(String preference) async =>
      chosenLocale = preference;

  @override
  SettingsState get state => const SettingsState(
    localePreference: kLocalePreferenceRu,
    themeMode: ThemeMode.system,
  );

  @override
  Stream<SettingsState> get stream => Stream<SettingsState>.value(state);
}

void _expectOneWholeLine(WidgetTester tester, Finder finder) {
  expect(finder, findsOneWidget);
  final paragraph = tester.renderObject<RenderParagraph>(finder);
  final painter = TextPainter(
    text: paragraph.text,
    textDirection: TextDirection.ltr,
    textScaler: paragraph.textScaler,
  )..layout(maxWidth: paragraph.constraints.maxWidth);
  addTearDown(painter.dispose);
  expect(
    painter.computeLineMetrics().length,
    1,
    reason: '$finder should stay on one line at 375 px',
  );
  expect(paragraph.didExceedMaxLines, isFalse);
}

void main() {
  testWidgets('RU 375×667: language and theme rows open their choices', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    final settings = _FakeSettingsCubit();
    GetIt.I.registerSingleton<SettingsCubit>(settings);
    addTearDown(() => GetIt.I.unregister<SettingsCubit>());

    final ru = lookupL10n(const Locale('ru'));
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: MediaQuery(
          data: const MediaQueryData(size: kPhoneSurface),
          child: TenturaResponsiveScope(
            child: Scaffold(
              body: SingleChildScrollView(
                padding: EdgeInsets.all(
                  TenturaTheme.light()
                      .extension<TenturaTokens>()!
                      .screenHPadding,
                ),
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    LanguageSwitchButton(),
                    SizedBox(height: 16),
                    ThemeSwitchButton(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> choose(String title, List<String> choices, String pick) async {
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      final sheet = find.byType(BottomSheet);
      for (final label in choices) {
        _expectOneWholeLine(
          tester,
          find.descendant(of: sheet, matching: find.text(label)),
        );
      }
      expect(
        find.descendant(of: sheet, matching: find.byIcon(Icons.check)),
        findsOneWidget,
      );
      await tester.tap(find.descendant(of: sheet, matching: find.text(pick)));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
    }

    _expectOneWholeLine(tester, find.text(ru.russian));
    await choose(ru.labelLanguage, [
      ru.languageSystem,
      ru.english,
      ru.russian,
    ], ru.english);
    expect(settings.chosenLocale, kLocalePreferenceEn);

    _expectOneWholeLine(tester, find.text(ru.system));
    await choose(ru.labelTheme, [ru.system, ru.light, ru.dark], ru.dark);
    expect(settings.chosenTheme, ThemeMode.dark);
    expect(tester.takeException(), isNull);
  });
}
