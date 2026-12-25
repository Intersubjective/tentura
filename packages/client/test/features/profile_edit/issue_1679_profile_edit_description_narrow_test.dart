import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile_edit/ui/bloc/profile_edit_cubit.dart';
import 'package:tentura/features/profile_edit/ui/screen/profile_edit_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

class _FakeImageRepository extends Fake implements ImageRepository {}

class _FakeProfileRepository extends Fake implements ProfileRepositoryPort {}

class _ProfileCubit extends Fake implements ProfileCubit {
  _ProfileCubit(this.profile);

  final Profile profile;

  @override
  ProfileState get state => ProfileState(profile: profile);

  @override
  Stream<ProfileState> get stream => const Stream.empty();
}

Future<void> _pumpEdit(
  WidgetTester tester, {
  Locale locale = const Locale('ru'),
}) async {
  const profile = Profile(
    id: 'u1',
    displayName: 'Alice',
    handle: 'alice',
    description: 'Проверка описания',
  );
  final cubit = ProfileEditCubit(
    profile: profile,
    imageRepository: _FakeImageRepository(),
    profileRepository: _FakeProfileRepository(),
    effects: FakeUiEffectPort(),
  );
  addTearDown(cubit.close);

  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      theme: TenturaTheme.light(),
      home: MediaQuery(
        data: const MediaQueryData(size: kNarrowPhoneSurface),
        child: TenturaResponsiveScope(
          child: MultiBlocProvider(
            providers: [
              BlocProvider<ProfileCubit>.value(value: _ProfileCubit(profile)),
              BlocProvider.value(value: cubit),
            ],
            child: const ProfileEditScreen(),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'RU 320×568 description field fills remaining height (#1679)',
    (tester) async {
      await useNarrowPhoneSurface(tester);
      await _pumpEdit(tester);

      final fields = find.byType(TextFormField);
      expect(fields, findsNWidgets(3));
      final descriptionField = fields.at(2);
      expect(tester.getSize(descriptionField).height, greaterThan(100));

      final l10n = L10n.of(tester.element(find.byType(ProfileEditScreen)))!;
      expect(find.text('Проверка описания'), findsOneWidget);
      expect(find.text(l10n.profileDescriptionHelper), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}