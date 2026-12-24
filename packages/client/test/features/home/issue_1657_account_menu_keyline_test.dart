import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/auth/domain/entity/account_entity.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/home/ui/widget/home_account_avatar_button.dart';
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

void main() {
  testWidgets('Refs #1657b: settings rows align with profile name keyline', (
    tester,
  ) async {
    const profile = Profile(
      id: 'Ucur',
      displayName: 'Elena Volkov-Sokolova',
    );
    final l10n = lookupL10n(const Locale('en'));
    final auth = _AuthFake(
      AuthState(
        updatedAt: DateTime(2026),
        currentAccountId: 'Ucur',
        accounts: [
          AccountEntity(id: 'Ucur', displayName: profile.displayName),
        ],
      ),
    );
    await usePhoneSurface(tester);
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
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: MultiBlocProvider(
            providers: [
              BlocProvider<ProfileCubit>.value(value: profileCubit),
              BlocProvider<AuthCubit>.value(value: auth),
              BlocProvider<ScreenCubit>.value(value: screenCubit),
            ],
            child: const Center(child: HomeAccountAvatarButton()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(HomeAccountAvatarButton.buttonKey));
    await tester.pumpAndSettle();

    final profileName = tester.getTopLeft(find.text(profile.displayName!));
    final settings = tester.getTopLeft(find.text(l10n.labelSettings));
    expect(settings.dx, closeTo(profileName.dx, 1));
    expect(tester.takeException(), isNull);
  });
}
