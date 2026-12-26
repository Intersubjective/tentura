import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/availability.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/features/people_tags/domain/port/people_tags_repository_port.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile_view/data/repository/mutual_friends_repository.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_view_cubit.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_statements_cubit.dart';
import 'package:tentura/features/profile_view/ui/screen/profile_view_screen.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../ui/effect/fake_ui_effect_port.dart';
import 'mock_stack_router_scope.dart';
import 'profile_screen_harness.dart'
    show LoadedOtherProfile, LoadedOwnProfile, NoStatements;
import 'profile_shared_requests_wire.dart';
import 'test_realtime_sync.dart';

const mutualTrustNames = ['Александр', 'Елизавета', 'Софья'];

Future<void> pumpOtherProfile(
  WidgetTester tester, {
  required Size size,
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
  double textScale = 1,
  bool withSharedRequests = false,
  String note = '',
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  final shared = await loadSharedRequests(
    tester,
    forwardedCount: withSharedRequests ? 1 : 0,
    togetherCount: withSharedRequests ? 1 : 0,
    note: note,
  );
  final sync = buildTestRealtimeSync();
  final screen = ScreenCubit(FakeUiEffectPort());
  final log = Logger('profile layout');
  final tags = PeopleTagsCase(
    _EmptyTags(),
    sync.case_,
    env: const Env(),
    logger: log,
  );
  final viewer = LoadedOwnProfile(const Profile(id: 'Uviewer000001'));
  final other = LoadedOtherProfile(
    const Profile(
      id: sharedTargetId,
      displayName: 'Анна Константинопольская',
      availability: Availability(isLimited: true),
    ),
  );
  GetIt.I
    ..registerSingleton<PeopleTagsCase>(tags)
    ..registerSingleton<Logger>(log)
    ..registerSingleton<ProfileCubit>(viewer)
    ..registerSingleton<MutualFriendsRepository>(_MutualFriends());
  addTearDown(() async {
    await GetIt.I.reset();
    await tags.dispose();
    await sync.port.dispose();
    await screen.close();
    await viewer.close();
    await other.close();
  });
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      theme: brightness == Brightness.light
          ? TenturaTheme.light()
          : TenturaTheme.dark(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: wrapWithMockStackRouter(
        TenturaResponsiveScope(
          child: MultiBlocProvider(
            providers: [
              BlocProvider<ProfileStatementsCubit>(
                create: (_) => NoStatements(),
              ),
              BlocProvider.value(value: shared),
              BlocProvider.value(value: screen),
              BlocProvider<ProfileViewCubit>.value(value: other),
              BlocProvider<ProfileCubit>.value(value: viewer),
            ],
            child: const ProfileViewScreen(id: sharedTargetId),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _MutualFriends extends Fake implements MutualFriendsRepository {
  @override
  Future<List<Profile>> fetchMutualFriends(String userId) async => [
    for (final (i, name) in mutualTrustNames.indexed)
      Profile(id: 'friend-$i', displayName: name),
  ];
}

class _EmptyTags extends Fake implements PeopleTagsRepositoryPort {
  @override
  Future<List<PersonTag>> personTags() async => [];

  @override
  Future<List<PersonTagMembers>> personTagMemberships() async => [];

  @override
  Future<PersonTagsOf> personTagsOf(String personId) async =>
      const PersonTagsOf(own: [], auto: []);
}
