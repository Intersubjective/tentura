import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/person_capability_cues.dart';
import 'package:tentura/domain/capability/tag_projection.dart';
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/likable.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/profile_relationship_reconcile.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/port/capability_repository_port.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/like/data/repository/like_remote_repository.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/profile/data/repository/profile_repository.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile_view/domain/use_case/profile_view_case.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_view_cubit.dart';
import 'package:tentura/features/profile_view/ui/widget/profile_view_body.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/entity/person_auto_tag_kind.dart';

import '../../support/fake_people_tags_repository.dart';
import '../../support/fake_person_shared_context_port.dart';
import '../../support/phone_surface.dart';
import '../../support/profile_reach_wire.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../auth/auth_test_helpers.dart';
import '../block/support/controllable_block_case.dart';
import '../contacts/contacts_case_test.dart';

const _viewer = Profile(id: 'U-viewer', displayName: 'Viewer');

Profile _mutualPeer({int myVote = 1}) => Profile(
  id: 'U-peer',
  displayName: 'Алиса',
  myVote: myVote,
  subjectExplicitlyTrustsViewer: true,
  isMutualFriend: myVote > 0,
  score: 1,
  rScore: 1,
);

void main() {
  group('issue #1410 profile reach and auto tags after trust changes', () {
    late _Harness harness;
    late PeopleTagsTestRig rig;
    late ScreenCubit screenCubit;

    setUp(() async {
      harness = _Harness();
      screenCubit = ScreenCubit(FakeUiEffectPort());
      rig = await PeopleTagsTestRig.create(
        FakePeopleTagsRepository(
          autoByPerson: {
            'U-peer': [
              PersonAutoTagOf(
                kind: PersonAutoTagKind.mutualContact.smallintValue,
                n: 1,
                direction: 0,
              ),
              PersonAutoTagOf(
                kind: PersonAutoTagKind.iTrust.smallintValue,
                n: 1,
                direction: 0,
              ),
              PersonAutoTagOf(
                kind: PersonAutoTagKind.trustsMe.smallintValue,
                n: 1,
                direction: 0,
              ),
            ],
          },
        ),
      );
      GetIt.I.registerSingleton<PeopleTagsCase>(rig.peopleTags);
    });

    tearDown(() async {
      await GetIt.I.reset();
      await rig.dispose();
      await screenCubit.close();
      await harness.dispose();
    });

    Future<void> pumpBody(
      WidgetTester tester, {
      required ProfileViewCubit cubit,
      Locale locale = const Locale('ru'),
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: MediaQuery(
            data: const MediaQueryData(size: Size(400, 1400)),
            child: TenturaResponsiveScope(
              child: MultiBlocProvider(
                providers: [
                  BlocProvider<ProfileViewCubit>.value(value: cubit),
                  BlocProvider<ProfileCubit>(
                    create: (_) => _FakeProfileCubit(_viewer),
                  ),
                  BlocProvider<ScreenCubit>.value(value: screenCubit),
                ],
                child: const Scaffold(
                  body: CustomScrollView(
                    slivers: [ProfileViewBody()],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      '375×667 RU: Stop trusting updates reach and drops Mutual contact',
      (tester) async {
        await usePhoneSurface(tester);
        final l10n = lookupL10n(const Locale('ru'));
        harness.profiles
          ..result = _mutualPeer()
          ..refetchResult = _mutualPeer(myVote: 0);
        harness.start(id: 'U-peer', autoFetch: false);
        harness.cubit.emit(ProfileViewState(profile: _mutualPeer()));

        await pumpBody(tester, cubit: harness.cubit);

        expect(find.text(l10n.profileReachOpen), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(AutoTagChip),
            matching: find.text(l10n.constellationAutoTagMutualContact),
          ),
          findsOneWidget,
        );

        await harness.cubit.removeFriend();
        await tester.pumpAndSettle();

        expect(find.text(l10n.profileTrustNotYet), findsOneWidget);
        expect(find.text(l10n.profileReachOpen), findsNothing);
        expect(find.byIcon(Icons.link_off), findsOneWidget);
        expect(find.text(l10n.profileReachSubjectOnly), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(AutoTagChip),
            matching: find.text(l10n.constellationAutoTagMutualContact),
          ),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
        // Dispose the fixture-owned cubit before Flutter checks for timers.
        await harness.closeCubit();
      },
    );

    testWidgets('unblock reconciles restored vouch for viewer-only reach', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final l10n = lookupL10n(const Locale('ru'));
      harness.profiles.result = const Profile(
        id: 'U-peer',
        displayName: 'Дима',
      );
      harness.start(id: 'U-peer', autoFetch: false);
      harness.cubit.emit(
        const ProfileViewState(
          profile: Profile(id: 'U-peer', displayName: 'Дима', myVote: 1),
          blockedProfile: Profile(id: 'U-peer', displayName: 'Дима'),
        ),
      );
      harness.cubit.emit(
        ProfileViewState(
          profile: reconcileAfterUnblock(
            beforeBlock: const Profile(id: 'U-peer', myVote: 1),
            fetched: const Profile(
              id: 'U-peer',
              displayName: 'Дима',
            ),
          ),
        ),
      );

      await pumpBody(tester, cubit: harness.cubit);

      expect(find.text(l10n.trustSentenceOneWayOut), findsOneWidget);
      expect(find.text(l10n.profileReachViewerOnly), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'wire: untrust reconciles stale graph scores from UserFetchById',
      (
        tester,
      ) async {
        await usePhoneSurface(tester);
        final sent = <WireSent>[];
        await tester.runAsync(() async {
          await withRemoteWire(
            {
              'UserFetchById': profileReachWire(_mutualPeer(myVote: 0)),
              'UserVote': {'__typename': 'mutation_root'},
            },
            sent,
            (remote) async {
              final repository = ProfileRepository(remote);
              addTearDown(repository.dispose);
              final realtime = buildTestRealtimeSync();
              final authCase = buildTestAuthCase(
                StreamingAuthLocal(),
                EmptyAuthRemote(),
              );
              final contactsCase = ContactsCase(
                FakeContactsRepository(),
                authCase,
                ContactNameStore(),
                realtime.case_,
                env: const Env(),
                logger: Logger('issue1410'),
              );
              final case_ = ProfileViewCase(
                repository,
                _WireLikeRepository(),
                _EmptyCapabilities(),
                contactsCase,
                realtime.case_,
                FakePersonSharedContextPort(),
                env: const Env(),
                logger: Logger('issue1410'),
              );
              final cubit = ProfileViewCubit.test(
                id: 'U-peer',
                profileViewCase: case_,
                blockCase: ControllableBlockCase(),
                effects: FakeUiEffectPort(),
                autoFetch: false,
              );
              addTearDown(cubit.close);
              cubit.emit(ProfileViewState(profile: _mutualPeer()));
              final updated = await case_.removeFriend(_mutualPeer());
              cubit.emit(ProfileViewState(profile: updated));

              expect(
                sent.map((e) => e.operationName),
                contains('UserFetchById'),
              );
              await pumpBody(tester, cubit: cubit);
              expect(
                find.text(
                  lookupL10n(const Locale('ru')).profileReachSubjectOnly,
                ),
                findsOneWidget,
              );
            },
          );
        });
      },
    );
  });
}

class _FakeProfileCubit implements ProfileCubit {
  _FakeProfileCubit(Profile profile) : _state = ProfileState(profile: profile);

  final ProfileState _state;

  @override
  ProfileState get state => _state;

  @override
  Stream<ProfileState> get stream => Stream.value(_state);

  @override
  Future<void> close() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Harness {
  _Harness() {
    final realtime = buildTestRealtimeSync();
    realtimePort = realtime.port;
    realtimeCase = realtime.case_;
    authCase = buildTestAuthCase(authLocal, EmptyAuthRemote());
    contactsCase = ContactsCase(
      contactsRepository,
      authCase,
      contactStore,
      realtimeCase,
      env: const Env(),
      logger: Logger('test'),
    );
    case_ = ProfileViewCase(
      profiles,
      likes,
      capabilities,
      contactsCase,
      realtimeCase,
      FakePersonSharedContextPort(),
      env: const Env(),
      logger: Logger('test'),
    );
  }

  final authLocal = StreamingAuthLocal();
  final contactsRepository = FakeContactsRepository();
  final contactStore = ContactNameStore();
  final profiles = _FakeProfileRepository();
  final likes = _FakeLikeRepository();
  final capabilities = _EmptyCapabilities();
  final blockCase = ControllableBlockCase();

  late final AuthCase authCase;
  late final TestRealtimeSyncPort realtimePort;
  late final RealtimeSyncCase realtimeCase;
  late final ContactsCase contactsCase;
  late final ProfileViewCase case_;
  ProfileViewCubit? _cubit;

  ProfileViewCubit get cubit => _cubit!;

  void start({required String id, bool autoFetch = true}) {
    _cubit = ProfileViewCubit.test(
      id: id,
      profileViewCase: case_,
      blockCase: blockCase,
      effects: FakeUiEffectPort(),
      autoFetch: autoFetch,
    );
    likes.profiles = profiles;
  }

  Future<void> closeCubit() async {
    await _cubit?.close();
    _cubit = null;
  }

  Future<void> dispose() async {
    await closeCubit();
    await contactsCase.dispose();
    await realtimePort.dispose();
    await contactStore.dispose();
    await profiles.dispose();
    await likes.dispose();
    await capabilities.dispose();
    await authLocal.dispose();
  }
}

final class _FakeProfileRepository implements ProfileRepositoryPort {
  Profile result = const Profile();
  Profile? refetchResult;
  bool authoritativeOnNextFetch = false;
  final _changes = StreamController<RepositoryEvent<Profile>>.broadcast();

  @override
  Stream<RepositoryEvent<Profile>> get changes => _changes.stream;

  @override
  Future<Profile> fetchById(String id) async {
    if (authoritativeOnNextFetch) {
      authoritativeOnNextFetch = false;
      return refetchResult ?? result;
    }
    return result;
  }

  @override
  Future<List<Profile>> fetchProfilesByIds(Set<String> ids) async => const [];

  @override
  Future<void> dispose() => _changes.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _FakeLikeRepository implements LikeRemoteRepository {
  late _FakeProfileRepository profiles;
  final _changes = StreamController<RepositoryEvent<Likable>>.broadcast();

  @override
  Stream<RepositoryEvent<Likable>> get changes => _changes.stream;

  @override
  Future<T> setLike<T extends Likable>(T entity, {required int amount}) async {
    profiles.authoritativeOnNextFetch = true;
    return entity;
  }

  @override
  Future<void> dispose() => _changes.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _WireLikeRepository implements LikeRemoteRepository {
  final _changes = StreamController<RepositoryEvent<Likable>>.broadcast();

  @override
  Stream<RepositoryEvent<Likable>> get changes => _changes.stream;

  @override
  Future<T> setLike<T extends Likable>(T entity, {required int amount}) async =>
      entity;

  @override
  Future<void> dispose() => _changes.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _EmptyCapabilities implements CapabilityRepositoryPort {
  final _changes = StreamController<void>.broadcast();

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<PersonCapabilityCues> fetchCues(String subjectId) async =>
      PersonCapabilityCues.empty;

  @override
  Future<List<TagProjection>> fetchSubjectiveTags(String targetId) async =>
      const [];

  @override
  Future<void> dispose() => _changes.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
