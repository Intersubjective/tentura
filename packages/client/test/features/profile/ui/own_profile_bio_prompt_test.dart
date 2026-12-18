import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/port/platform_repository_port.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/domain/use_case/account_case.dart';
import 'package:tentura/features/profile/data/repository/profile_repository.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile/ui/widget/profile_body.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_view_cubit.dart';
import 'package:tentura/features/profile_view/ui/widget/profile_view_body.dart';

import '../../../support/profile_screen_harness.dart';
import '../../../support/remote_wire_harness.dart';
import '../../../support/test_realtime_sync.dart';
import '../../../support/users_fetch_by_ids_wire.dart';
import '../../../ui/effect/fake_ui_effect_port.dart';
import '../../auth/auth_test_helpers.dart';
import 'own_profile_screen_fixture.dart';

void main() {
  setUpAll(initializeDateFormatting);

  testWidgets('the bio prompt replaces only an empty own bio', (tester) async {
    const prompt = 'Add a few words about yourself';
    final withBio = LoadedOwnProfile(ownProfile.copyWith(description: 'Hi'));
    final withoutBio = LoadedOwnProfile(ownProfile);
    addTearDown(withBio.close);
    addTearDown(withoutBio.close);

    await _pumpBio(tester, viewer: withBio);
    expect(find.text('Hi', findRichText: true), findsOneWidget);
    expect(find.text(prompt), findsNothing);

    await _pumpBio(tester, viewer: withoutBio);
    expect(find.text(prompt), findsOneWidget);
  });

  testWidgets('a Russian bio prompt appears only on the signed-in profile', (
    tester,
  ) async {
    const ru = Locale('ru');
    const prompt = 'Расскажите немного о себе';
    final viewer = (await tester.runAsync(() => _loadViewer(tester)))!;
    final other = LoadedOtherProfile(
      const Profile(id: 'Uother0000001', displayName: 'Анна'),
    );
    addTearDown(other.close);

    await _pumpBio(tester, viewer: viewer, other: other, locale: ru);
    expect(find.text('Анна'), findsOneWidget);
    expect(find.text(prompt), findsNothing);

    await _pumpBio(tester, viewer: viewer, locale: ru);
    expect(find.text(_wireName), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(find.text(prompt), findsOneWidget);
  });
}

Future<void> _pumpBio(
  WidgetTester tester, {
  required ProfileCubit viewer,
  LoadedOtherProfile? other,
  Locale locale = const Locale('en'),
}) async {
  final scaffold = Scaffold(
    body: CustomScrollView(
      slivers: [
        if (other == null)
          ProfileBody(
            profile: viewer.state.profile,
            profileCubit: viewer,
            part: ProfileBodyPart.identity,
          )
        else
          const ProfileViewBody(showNetwork: false, peopleTagsEnabled: false),
      ],
    ),
  );
  await tester.pumpWidget(
    profileTestApp(
      viewer: viewer,
      locale: locale,
      home: other == null
          ? scaffold
          : BlocProvider<ProfileViewCubit>.value(value: other, child: scaffold),
    ),
  );
  await tester.pumpAndSettle();
}

const _wireName = 'Мария';

class _SignedInViewer extends EmptyAuthLocal {
  @override
  Stream<String> currentAccountChanges() => Stream.value(ownProfile.id);
}

class _Platform extends Mock implements PlatformRepositoryPort {}

Future<ProfileCubit> _loadViewer(WidgetTester tester) async {
  final sent = <WireSent>[];
  late final ProfileCubit cubit;
  await withRemoteWire(
    {
      'UserFetchById': {
        '__typename': 'query_root',
        'user_by_pk': {
          ...wireUserRow(ownProfile.id),
          'display_name': _wireName,
          'description': '',
        },
      },
    },
    sent,
    (remote) async {
      final profiles = ProfileRepository(remote);
      final authLocal = _SignedInViewer();
      final authRemote = EmptyAuthRemote();
      final realtime = buildTestRealtimeSync();
      cubit = ProfileCubit(
        accountCase: AccountCase(
          authLocal,
          authRemote,
          _Platform(),
          profiles,
          env: const Env(),
          logger: Logger('Own profile bio'),
        ),
        authCase: buildTestAuthCase(authLocal, authRemote),
        profileRepository: profiles,
        realtimeSyncCase: realtime.case_,
        effects: FakeUiEffectPort(),
      );
      addTearDown(() async {
        await cubit.dispose();
        await profiles.dispose();
        await realtime.port.dispose();
      });
      await cubit.stream
          .firstWhere((state) => state.profile.displayName == _wireName)
          .timeout(const Duration(seconds: 5));
    },
  );
  expect(sent.single.operationName, 'UserFetchById');
  expect(cubit.state.profile.description, isEmpty);
  return cubit;
}
