import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile_edit/ui/bloc/profile_edit_cubit.dart';
import 'package:tentura/features/profile_edit/ui/screen/profile_edit_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/self_aware_profile_avatar.dart';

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

Future<ProfileEditCubit> _pump(
  WidgetTester tester,
  Profile profile,
) async {
  await usePhoneSurface(tester);
  final cubit = ProfileEditCubit(
    profile: profile,
    imageRepository: _FakeImageRepository(),
    profileRepository: _FakeProfileRepository(),
    effects: FakeUiEffectPort(),
  );
  addTearDown(cubit.close);
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('ru'),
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
  return cubit;
}

void main() {
  testWidgets(
    'RU 375×667 no-photo state uses initials, not the grey placeholder (#1601)',
    (tester) async {
      await _pump(
        tester,
        const Profile(id: 'u1', displayName: 'Alice', handle: 'alice'),
      );
      expect(find.byType(SelfAwareAvatar), findsOneWidget);
      expect(find.byType(SelfAwareAvatar), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'marking an existing photo for removal still shows initials avatar (#1601)',
    (tester) async {
      final cubit = await _pump(
        tester,
        const Profile(
          id: 'u1',
          displayName: 'Alice',
          handle: 'alice',
          image: ImageEntity(id: 'img-1'),
        ),
      );
      cubit.clearImage();
      await tester.pumpAndSettle();
      expect(find.byType(SelfAwareAvatar), findsOneWidget);
      expect(find.byType(SelfAwareAvatar), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );
}
