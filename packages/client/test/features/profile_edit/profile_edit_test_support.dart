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

import '../../support/typography_expectations.dart';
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

/// Opens Edit profile at [size] with the shipped font, so text widths are the
/// ones a phone shows.
Future<void> pumpProfileEdit(
  WidgetTester tester, {
  required Size size,
  required Locale locale,
  String description = '',
}) async {
  await tester.runAsync(loadBundledBodyFont);
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  final profile = Profile(
    id: 'u1',
    displayName: 'Alice',
    handle: 'alice',
    description: description,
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
      home: TenturaResponsiveScope(
        child: MultiBlocProvider(
          providers: [
            BlocProvider<ProfileCubit>.value(value: _ProfileCubit(profile)),
            BlocProvider.value(value: cubit),
          ],
          child: const ProfileEditScreen(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}
