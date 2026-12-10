// Refs #1485 — missing/deleted person deep links show a not-found panel, not an
// empty profile or loadError.toString(). Transient failures use ScreenLoadErrorPanel.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/person_capability_cues.dart';
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/domain/port/capability_repository_port.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/use_case/person_forward_case.dart';
import 'package:tentura/features/forward/ui/bloc/person_forward_cubit.dart';
import 'package:tentura/features/forward/ui/screen/person_forward_screen.dart';
import 'package:tentura/features/like/data/repository/like_remote_repository.dart';
import 'package:tentura/features/profile/domain/exception.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile_view/domain/use_case/profile_view_case.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_view_cubit.dart';
import 'package:tentura/features/profile_view/ui/screen/profile_view_screen.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/screen_load_error_panel.dart';

import '../../support/fake_block_case.dart';
import '../../support/fake_person_shared_context_port.dart';
import '../../support/phone_surface.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../auth/auth_test_helpers.dart';
import '../contacts/contacts_case_test.dart';

const _missingId = 'Udeadbeef0000';
const _viewer = Profile(id: 'Uviewer00001', displayName: 'Viewer');

ProfileViewCase _missingProfileCase() {
  final realtime = buildTestRealtimeSync();
  final authCase = buildTestAuthCase(StreamingAuthLocal(), EmptyAuthRemote());
  final contactsCase = ContactsCase(
    FakeContactsRepository(),
    authCase,
    ContactNameStore(),
    realtime.case_,
    env: const Env(),
    logger: Logger('test'),
  );
  return ProfileViewCase(
    _MissingProfileRepo(),
    _FakeLikes(),
    _FakeCapabilities(),
    contactsCase,
    realtime.case_,
    FakePersonSharedContextPort(),
    env: const Env(),
    logger: Logger('test'),
  );
}

Future<void> _pumpProfileDetail(
  WidgetTester tester, {
  required Locale locale,
  required ProfileViewState state,
  ProfileViewCubit? cubit,
  bool emitState = true,
}) async {
  final effects = FakeUiEffectPort();
  final liveCubit = cubit ??
      ProfileViewCubit.test(
        id: _missingId,
        profileViewCase: _missingProfileCase(),
        blockCase: FakeBlockCase(),
        effects: effects,
        autoFetch: false,
      );
  if (emitState) {
    liveCubit.emit(state);
  }
  addTearDown(liveCubit.close);
  final screen = ScreenCubit(effects);
  addTearDown(screen.close);
  await usePhoneSurface(tester);
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: MultiBlocProvider(
          providers: [
            BlocProvider<ProfileViewCubit>.value(value: liveCubit),
            BlocProvider<ProfileCubit>(
              create: (_) => _FakeProfileCubit(_viewer),
            ),
            BlocProvider<ScreenCubit>.value(value: screen),
          ],
          child: const Scaffold(
            body: _ProfileBodyShell(),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  group('profile / forward person not-found UI', () {
    testWidgets('profile RU 375×667 shows localized not-found with no actions', (
      tester,
    ) async {
      const locale = Locale('ru');
      final l10n = lookupL10n(locale);
      await _pumpProfileDetail(
        tester,
        locale: locale,
        state: ProfileViewState(
          profile: Profile(id: _missingId),
          loadError: const ProfileFetchException(_missingId),
        ),
      );

      expect(find.text(l10n.profileViewUnavailableTitle), findsOneWidget);
      expect(find.text(l10n.profileViewUnavailableBody), findsOneWidget);
      expect(find.text(l10n.myWorkRetry), findsOneWidget);
      expect(find.text(l10n.profileSendRequestTo), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('profile EN shows not-found copy', (tester) async {
      const locale = Locale('en');
      final l10n = lookupL10n(locale);
      await _pumpProfileDetail(
        tester,
        locale: locale,
        state: ProfileViewState(
          profile: Profile(id: _missingId),
          loadError: const ProfileFetchException(_missingId),
        ),
      );
      expect(find.text(l10n.profileViewUnavailableTitle), findsOneWidget);
    });

    testWidgets('profile transient failure uses retryable load-error panel', (
      tester,
    ) async {
      const locale = Locale('ru');
      final l10n = lookupL10n(locale);
      await _pumpProfileDetail(
        tester,
        locale: locale,
        state: ProfileViewState(
          profile: Profile(id: _missingId),
          loadError: const ConnectionUplinkException(),
        ),
      );
      expect(find.byType(ScreenLoadErrorPanel), findsOneWidget);
      expect(find.text(l10n.profileSendRequestTo), findsNothing);
    });

    testWidgets('forward person RU 375×667 shows not-found without send actions', (
      tester,
    ) async {
      const locale = Locale('ru');
      final l10n = lookupL10n(locale);
      await usePhoneSurface(tester);
      final cubit = PersonForwardCubit(
        personId: _missingId,
        debugSkipInitialLoad: true,
        effects: FakeUiEffectPort(),
      );
      addTearDown(cubit.close);
      cubit.emit(
        PersonForwardState(
          personId: _missingId,
          loadError: const ProfileFetchException(_missingId),
          status: const StateIsSuccess(),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: TenturaResponsiveScope(
            child: BlocProvider.value(
              value: cubit,
              child: const Scaffold(
                body: _ForwardBodyShell(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));

      expect(find.text(l10n.profileViewUnavailableTitle), findsOneWidget);
      expect(find.text(l10n.beaconForwardPersonSend), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('real path (#/profile/view and #/forward-person)', () {
    test('ProfileViewCase.load throws ProfileFetchException for missing id', () async {
      await expectLater(
        _missingProfileCase().load(_missingId),
        throwsA(isA<ProfileFetchException>()),
      );
    });

    test('ProfileViewCubit fetch sets isProfileNotFound on missing profile', () async {
      final effects = FakeUiEffectPort();
      final cubit = ProfileViewCubit.test(
        id: _missingId,
        profileViewCase: _missingProfileCase(),
        blockCase: FakeBlockCase(),
        effects: effects,
        autoFetch: false,
      );
      addTearDown(cubit.close);
      await cubit.fetch();
      expect(cubit.state.isProfileNotFound, isTrue);
    });

    test('PersonForwardCase.load throws ProfileFetchException for missing id', () async {
      final case_ = await _missingPersonForwardCase();
      await expectLater(
        case_.load(_missingId),
        throwsA(isA<ProfileFetchException>()),
      );
    });

    test('PersonForwardCubit load sets isPersonNotFound on missing profile', () async {
      final personForwardCase = await _missingPersonForwardCase();
      final cubit = PersonForwardCubit(
        personId: _missingId,
        personForwardCase: personForwardCase,
        effects: FakeUiEffectPort(),
        debugSkipInitialLoad: true,
      );
      addTearDown(cubit.close);
      await cubit.load();
      expect(cubit.state.isPersonNotFound, isTrue);
    });
  });
}

Future<PersonForwardCase> _missingPersonForwardCase() async {
  final store = ContactNameStore();
  if (!GetIt.I.isRegistered<ContactNameStore>()) {
    GetIt.I.registerSingleton<ContactNameStore>(store);
  }
  final authLocal = StreamingAuthLocal('U-me');
  final contactsRepo = FakeContactsRepository();
  contactsRepo.fetchMineHandler = () async => {};
  final contactsCase = ContactsCase(
    contactsRepo,
    buildTestAuthCase(authLocal, EmptyAuthRemote()),
    store,
    buildTestRealtimeSync().case_,
    env: const Env(),
    logger: Logger('test'),
  );
  final syncReady = contactsRepo.nextSync();
  authLocal.emit('U-me');
  await syncReady;
  await Future<void>.delayed(Duration.zero);
  return PersonForwardCase(
    _StubForwardRepository(),
    _StubBeaconRepository(),
    _EmptyProfilesByIds(),
    authLocal,
    contactsCase,
    env: const Env(),
    logger: Logger('test'),
  );
}

class _StubForwardRepository extends Fake implements ForwardRepository {
  @override
  Stream<String> get forwardChanges => const Stream.empty();
}

class _StubBeaconRepository extends Fake implements BeaconRepository {
  @override
  Future<Iterable<Beacon>> fetchBeacons({
    required String profileId,
    required int offset,
    required List<int> lifecycleStates,
    int limit = 5,
  }) async =>
      const [];
}

class _EmptyProfilesByIds implements ProfileRepositoryPort {
  @override
  Future<List<Profile>> fetchProfilesByIds(Set<String> ids) async => [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ProfileBodyShell extends StatelessWidget {
  const _ProfileBodyShell();

  @override
  Widget build(BuildContext context) => BlocBuilder<ProfileViewCubit, ProfileViewState>(
    builder: (context, state) => profileViewDetailBody(
      context: context,
      state: state,
    ),
  );
}

class _ForwardBodyShell extends StatelessWidget {
  const _ForwardBodyShell();

  @override
  Widget build(BuildContext context) => BlocBuilder<PersonForwardCubit, PersonForwardState>(
    builder: (context, state) => personForwardBodyForTest(state: state),
  );
}

class _FakeProfileCubit implements ProfileCubit {
  _FakeProfileCubit(this.profile) : _state = ProfileState(profile: profile);

  final Profile profile;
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

class _MissingProfileRepo implements ProfileRepositoryPort {
  @override
  Future<Profile> fetchById(String id) async {
    throw ProfileFetchException(id);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeLikes implements LikeRemoteRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeCapabilities implements CapabilityRepositoryPort {
  @override
  Future<PersonCapabilityCues> fetchCues(String subjectId) async =>
      PersonCapabilityCues.empty;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}