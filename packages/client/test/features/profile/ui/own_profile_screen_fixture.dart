import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/phantoms/ui/widget/joiner_review_entry_scope.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile/ui/screen/profile_screen.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';

import '../../../support/profile_screen_harness.dart';
import '../../../ui/effect/fake_ui_effect_port.dart';

const ownProfile = Profile(id: 'Uown000000001', displayName: 'Ada');

Future<void> mountOwnProfileScreen(
  WidgetTester tester, {
  required ProfileCubit viewer,
  Locale locale = const Locale('en'),
  bool dark = false,
  FakeUiEffectPort? effects,
  VoidCallback? openReview,
}) async {
  final screen = JoinerReviewEntryScope(
    openReview: openReview,
    child: const ProfileScreen(),
  );
  await tester.pumpWidget(
    profileTestApp(
      viewer: viewer,
      locale: locale,
      dark: dark,
      home: effects == null
          ? screen
          : BlocProvider(create: (_) => ScreenCubit(effects), child: screen),
    ),
  );
  await tester.pumpAndSettle();
}

ProfileCubit registerOwnProfile([Profile profile = ownProfile]) {
  final viewer = LoadedOwnProfile(profile);
  GetIt.I.registerSingleton<ProfileCubit>(viewer);
  addTearDown(() async {
    await GetIt.I.unregister<ProfileCubit>();
    await viewer.close();
  });
  return viewer;
}
