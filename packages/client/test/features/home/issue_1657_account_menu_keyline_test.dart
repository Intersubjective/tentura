import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/auth/domain/entity/account_entity.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/home/ui/widget/home_account_avatar_button.dart';
import 'package:tentura/features/home/ui/widget/home_rail_account_footer.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

final class _ProfileCubitFake extends Fake implements ProfileCubit {
  _ProfileCubitFake(this._state);

  final ProfileState _state;

  @override
  ProfileState get state => _state;

  @override
  Stream<ProfileState> get stream => const Stream.empty();

  @override
  bool get isClosed => false;

  @override
  Future<void> close() async {}
}

class _AuthFake extends Fake implements AuthCubit {
  _AuthFake(this._state);

  final AuthState _state;

  @override
  AuthState get state => _state;

  @override
  Stream<AuthState> get stream => const Stream.empty();

  @override
  bool get isClosed => false;

  @override
  Future<void> close() async {}
}

const _profile = Profile(id: 'Ucur', displayName: 'Elena Volkov-Sokolova');

/// Pumps [anchor] over the account cubits and opens its menu.
Future<L10n> _openMenu(
  WidgetTester tester, {
  required Widget anchor,
  required Finder button,
  Profile profile = _profile,
  Locale locale = const Locale('en'),
}) async {
  final auth = _AuthFake(
    AuthState(
      updatedAt: DateTime(2026),
      currentAccountId: 'Ucur',
      accounts: [AccountEntity(id: 'Ucur', displayName: profile.displayName)],
    ),
  );
  final profileCubit = _ProfileCubitFake(ProfileState(profile: profile));
  final screenCubit = ScreenCubit(FakeUiEffectPort());

  GetIt.I
    ..registerSingleton<ProfileCubit>(profileCubit)
    ..registerSingleton<AuthCubit>(auth)
    ..registerSingleton<ScreenCubit>(screenCubit);
  addTearDown(GetIt.I.reset);

  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      builder: (_, child) => TenturaResponsiveScope(child: child!),
      home: Scaffold(
        body: MultiBlocProvider(
          providers: [
            BlocProvider<ProfileCubit>.value(value: profileCubit),
            BlocProvider<AuthCubit>.value(value: auth),
            BlocProvider<ScreenCubit>.value(value: screenCubit),
          ],
          child: anchor,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
  return lookupL10n(locale);
}

void main() {
  testWidgets('Refs #1657b: settings rows align with profile name keyline', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    final l10n = await _openMenu(
      tester,
      anchor: const Center(child: HomeAccountAvatarButton()),
      button: find.byKey(HomeAccountAvatarButton.buttonKey),
    );

    final profileName = tester.getTopLeft(find.text(_profile.displayName));
    final settings = tester.getTopLeft(find.text(l10n.labelSettings));
    expect(settings.dx, closeTo(profileName.dx, 1));
    expect(tester.takeException(), isNull);
  });

  for (final (locale, name) in [
    (const Locale('en'), 'Vadim'),
    (const Locale('ru'), 'Очень длинное имя, которое не помещается в меню'),
  ]) {
    testWidgets(
      'rail account menu: padding all round, one icon and one text column, '
      '${locale.languageCode}',
      (tester) async {
        tester.view
          ..physicalSize = const Size(1440, 900)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final l10n = await _openMenu(
          tester,
          locale: locale,
          profile: Profile(id: 'Ucur', displayName: name),
          anchor: Align(
            alignment: Alignment.bottomLeft,
            child: HomeRailAccountFooter(
              extended: true,
              selected: false,
              tapOpensProfile: false,
              onPressed: () {},
            ),
          ),
          button: find.byKey(HomeRailAccountFooter.footerKey),
        );

        final inMenu = find.byType(MenuItemButton);
        Finder menuText(String text) =>
            find.descendant(of: inMenu, matching: find.text(text));
        final panel = tester.getRect(
          find
              .ancestor(
                of: menuText(l10n.labelSettings),
                matching: find.byWidgetPredicate(
                  (w) => w is Material && w.elevation > 0,
                ),
              )
              .first,
        );
        final leading = [
          tester.getRect(
            find.descendant(of: inMenu, matching: find.byType(TenturaAvatar)),
          ),
          for (final icon in [Icons.settings_outlined, Icons.logout])
            tester.getRect(
              find.descendant(of: inMenu, matching: find.byIcon(icon)),
            ),
        ];
        final texts = [
          for (final text in [
            name,
            l10n.accountMenuViewProfile,
            l10n.labelSettings,
            l10n.logout,
          ])
            tester.getRect(menuText(text)),
        ];

        for (final rect in leading) {
          expect(rect.left, moreOrLessEquals(leading.first.left));
        }
        for (final rect in texts) {
          expect(rect.left, moreOrLessEquals(texts.first.left));
          expect(panel.right - rect.right, greaterThanOrEqualTo(16));
        }
        expect(leading.first.left - panel.left, 16);
        // The same air above the first line and below the last one.
        final above = texts.first.top - panel.top;
        final below = panel.bottom - texts.last.bottom;
        expect(above, greaterThanOrEqualTo(16));
        expect(below, greaterThanOrEqualTo(16));
        // Never wider than an M3 menu; a long name takes a second line.
        expect(panel.width, inInclusiveRange(200, 280));
        expect(texts.first.height, name.length > 30 ? 44 : 22);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
