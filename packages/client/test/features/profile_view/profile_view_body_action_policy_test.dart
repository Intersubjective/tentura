import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/person_capability_cues.dart';
import 'package:tentura/domain/capability/tag_projection.dart';
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/availability.dart';
import 'package:tentura/domain/entity/likable.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/port/capability_repository_port.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/like/data/repository/like_remote_repository.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/domain/util/availability_presets.dart';
import 'package:tentura/features/profile_view/domain/port/person_shared_context_port.dart';
import 'package:tentura/features/profile_view/domain/use_case/profile_view_case.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_view_cubit.dart';
import 'package:tentura/features/profile_view/ui/widget/profile_view_body.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/avatar_rating_paints.dart';
import '../../support/fake_person_shared_context_port.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../auth/auth_test_helpers.dart';
import '../block/support/controllable_block_case.dart';
import '../../support/phone_surface.dart';
import '../contacts/contacts_case_test.dart';
import '../../support/people_tags_widget_harness.dart';

void main() {
  group('ProfileViewBody action policy hierarchy', () {
    late _ProfileViewBodyHarness harness;
    late FakeUiEffectPort effects;
    late ScreenCubit screenCubit;

    setUp(() {
      harness = _ProfileViewBodyHarness();
      effects = FakeUiEffectPort();
      screenCubit = ScreenCubit(effects);
    });

    tearDown(() async {
      await screenCubit.close();
      await harness.dispose();
    });

    Future<void> pumpBody(
      WidgetTester tester, {
      required Profile subject,
      required Profile viewer,
      List<PersonSharedContext> sharedContexts = const [],
      PersonCapabilityCues cues = PersonCapabilityCues.empty,
      Locale locale = const Locale('en'),
      bool peopleTagsEnabled = true,
    }) async {
      harness.start(id: subject.id, autoFetch: false);
      harness.cubit.emit(
        ProfileViewState(
          profile: subject,
          sharedContexts: sharedContexts,
          cues: cues,
        ),
      );

      await tester.pumpPeopleTagsWidget(
        MaterialApp(
          locale: locale,
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: MediaQuery(
            data: const MediaQueryData(size: Size(400, 900)),
            child: TenturaResponsiveScope(
              child: MultiBlocProvider(
                providers: [
                  BlocProvider<ProfileViewCubit>.value(value: harness.cubit),
                  BlocProvider<ProfileCubit>(
                    create: (_) => _FakeProfileCubit(viewer),
                  ),
                  BlocProvider<ScreenCubit>.value(value: screenCubit),
                ],
                child: Scaffold(
                  body: CustomScrollView(
                    slivers: [
                      if (peopleTagsEnabled)
                        const ProfileViewBody()
                      else
                        const ProfileViewBody(peopleTagsEnabled: false),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('profile hero shows the person without avatar rating marks', (
      tester,
    ) async {
      const subject = mutuallyTrustedRatedProfile;
      await pumpBody(
        tester,
        subject: subject,
        viewer: const Profile(id: 'U-viewer', displayName: 'Viewer'),
        peopleTagsEnabled: false,
      );
      final avatar = avatarFor(subject.id);
      expect(avatar, findsOneWidget);
      expect(avatarRatingPaints(tester, avatar), isEmpty);
    });

    Future<void> openEyeInfo(WidgetTester tester, L10n l10n) async {
      await tester.tap(find.byTooltip(l10n.profileEyeInfoTitle));
      await tester.pumpAndSettle();
    }

    int countFilledButtons(WidgetTester tester) =>
        tester.widgetList<FilledButton>(find.byType(FilledButton)).length;

    group('Request reachability', () {
      for (final hasBond in [false, true]) {
        testWidgets(
          hasBond
              ? 'the profile offers Send when the bond has no Request title'
              : 'a Request title alone does not grant Send on the profile',
          (tester) async {
            const locale = Locale('ru');
            await usePhoneSurface(tester);
            await pumpBody(
              tester,
              subject: Profile(
                id: 'U-peer',
                displayName: 'Алиса',
                sharesActiveContext: hasBond,
              ),
              viewer: const Profile(id: 'U-viewer', displayName: 'Viewer'),
              locale: locale,
              peopleTagsEnabled: false,
              sharedContexts: hasBond
                  ? const []
                  : const [(beaconId: 'B1', title: 'Помощь')],
            );

            expect(tester.takeException(), isNull);
            final l10n = lookupL10n(locale);
            expect(find.byType(TenturaAvatar), findsOneWidget);
            final send = find.widgetWithText(
              FilledButton,
              l10n.profileSendRequestTo,
            );
            if (!hasBond) {
              expect(send, findsNothing);
              expect(find.text(l10n.profileSendRequestTo), findsNothing);
              return;
            }
            expect(send, findsOneWidget);
            expect(tester.widget<FilledButton>(send).onPressed, isNotNull);
            await tester.ensureVisible(send);
            await tester.tap(send);
            await tester.pump();
            expect(
              effects.emitted.whereType<NavigatePush>().map((e) => e.path),
              ['$kPathForwardPerson/U-peer'],
            );
          },
        );
      }
    });

    for (final locale in const [Locale('en'), Locale('ru')]) {
      testWidgets(
        'bond-only peer shows shared-context lines and Send (${locale.languageCode})',
        (tester) async {
          const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
          const subject = Profile(
            id: 'U-peer',
            displayName: 'Peer',
            sharesActiveContext: true,
          );
          await pumpBody(
            tester,
            subject: subject,
            viewer: viewer,
            locale: locale,
            sharedContexts: const [
              (beaconId: 'B1', title: 'Fix the roof'),
              (beaconId: 'B2', title: 'Second'),
            ],
          );

          final l10n = lookupL10n(locale);
          expect(
            find.text(l10n.profileVisibilitySharedContext('Fix the roof')),
            findsOneWidget,
          );
          expect(
            find.text(l10n.profileVisibilitySharedContextNote),
            findsNothing,
          );
          expect(find.text(l10n.profileEyeClosed), findsNothing);
          expect(find.text(l10n.profileSendRequestTo), findsOneWidget);

          await openEyeInfo(tester, l10n);
          expect(
            find.text(l10n.profileVisibilitySharedContextNote),
            findsOneWidget,
          );
        },
      );
    }

    testWidgets('mutual trust shows your vote and a compact labels line', (
      tester,
    ) async {
      const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
      const subject = Profile(
        id: 'U-peer',
        displayName: 'Peer',
        myVote: 1,
        isMutualFriend: true,
        score: 1,
        rScore: 1,
      );
      await pumpBody(tester, subject: subject, viewer: viewer);
      final l10n = lookupL10n(const Locale('en'));

      expect(find.text(l10n.trustSentenceOneWayOut), findsOneWidget);
      expect(find.text(l10n.trustSentenceMutual), findsNothing);
      expect(find.text(l10n.profileEyeOpen), findsOneWidget);
      expect(countFilledButtons(tester), 1);
      expect(find.text(l10n.profileSendRequestTo), findsOneWidget);
      expect(find.text(l10n.profileYourTagsFor('Peer')), findsOneWidget);
      expect(find.text(l10n.profileEditLabels), findsOneWidget);
      expect(find.text(l10n.capabilityTagsDisclosure('Peer')), findsNothing);

      await openEyeInfo(tester, l10n);
      expect(find.text(l10n.profileEyeReasonMutualTrust), findsOneWidget);
      final avatar = find.byType(TenturaAvatar).first;
      expect(tester.getSize(avatar), const Size(120, 120));
    });

    for (final locale in const [Locale('en'), Locale('ru')]) {
      testWidgets(
        'tags: section title, chips, and Edit (${locale.languageCode})',
        (tester) async {
          const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
          const subject = Profile(
            id: 'U-peer',
            displayName: 'Peer',
            myVote: 1,
            isMutualFriend: true,
          );
          await pumpBody(
            tester,
            subject: subject,
            viewer: viewer,
            locale: locale,
            cues: const PersonCapabilityCues(
              viewerVisible: [
                CapabilityWithSource(slug: 'transport', hasManualLabel: true),
                CapabilityWithSource(slug: 'storage', hasManualLabel: false),
              ],
            ),
          );
          final l10n = lookupL10n(locale);
          expect(find.text(l10n.profileYourTagsFor('Peer')), findsOneWidget);
          expect(find.text(l10n.profileEditLabels), findsOneWidget);
          expect(find.text(l10n.capabilityTagTransport), findsOneWidget);
          expect(find.text(l10n.capabilityTagStorage), findsOneWidget);
        },
      );
    }

    testWidgets('no shared context keeps trust-only visibility line', (
      tester,
    ) async {
      const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
      const subject = Profile(id: 'U-peer', displayName: 'Peer');
      await pumpBody(tester, subject: subject, viewer: viewer);

      final l10n = lookupL10n(const Locale('en'));
      expect(find.text(l10n.profileEyeClosed), findsOneWidget);
      expect(find.text(l10n.profileTrustNotYet), findsOneWidget);
      expect(
        find.text(l10n.profileVisibilitySharedContextNote),
        findsNothing,
      );
    });

    testWidgets('375×667 RU: one Your tags section with chips and Edit', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
      const subject = Profile(
        id: 'U-peer',
        displayName: 'Алиса Длинное Имя Для Проверки Переноса',
        myVote: 1,
        isMutualFriend: true,
      );
      await pumpBody(
        tester,
        subject: subject,
        viewer: viewer,
        locale: const Locale('ru'),
        peopleTagsEnabled: false,
        cues: const PersonCapabilityCues(
          viewerVisible: [
            CapabilityWithSource(slug: 'transport', hasManualLabel: true),
          ],
        ),
      );
      final l10n = lookupL10n(const Locale('ru'));
      expect(
        find.text(l10n.profileYourTagsFor(subject.shownName)),
        findsOneWidget,
      );
      expect(find.text(l10n.profileEditLabels), findsOneWidget);
      expect(find.text(l10n.capabilityTagTransport), findsOneWidget);
      expect(find.textContaining('только вы'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('self profile hides policy actions', (tester) async {
      const viewer = Profile(id: 'U-self', displayName: 'Self');
      await pumpBody(tester, subject: viewer, viewer: viewer);

      final l10n = lookupL10n(const Locale('en'));
      expect(countFilledButtons(tester), 0);
      expect(find.byTooltip(l10n.trustThisUser), findsNothing);
      expect(find.text(l10n.profileSendRequestTo), findsNothing);
      expect(find.text(l10n.profileRequestOptions), findsNothing);
    });

    testWidgets(
      'mutual MR without outgoing trust: Send primary + secondary Trust',
      (
        tester,
      ) async {
        const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
        const subject = Profile(
          id: 'U-peer',
          displayName: 'Peer',
          score: 1,
          rScore: 1,
        );
        await pumpBody(tester, subject: subject, viewer: viewer);

        final l10n = lookupL10n(const Locale('en'));
        expect(countFilledButtons(tester), 1);
        expect(find.text(l10n.profileSendRequestTo), findsOneWidget);
        expect(find.byTooltip(l10n.trustThisUser), findsOneWidget);
        expect(find.text(l10n.profileRequestOptions), findsNothing);
        expect(find.text(l10n.profileEyeOpen), findsOneWidget);
        await openEyeInfo(tester, l10n);
        expect(find.text(l10n.profileEyeReasonMeritRank), findsOneWidget);
      },
    );

    testWidgets('mutual with outgoing trust: Send only, no secondary Trust', (
      tester,
    ) async {
      const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
      const subject = Profile(
        id: 'U-peer',
        displayName: 'Peer',
        myVote: 1,
        subjectExplicitlyTrustsViewer: true,
      );
      await pumpBody(tester, subject: subject, viewer: viewer);

      final l10n = lookupL10n(const Locale('en'));
      expect(countFilledButtons(tester), 1);
      expect(find.text(l10n.profileSendRequestTo), findsOneWidget);
      expect(find.byTooltip(l10n.trustThisUser), findsNothing);
      expect(find.text(l10n.profileRequestOptions), findsNothing);
    });

    testWidgets(
      'subject-only without outgoing trust: Trust primary + Request options',
      (
        tester,
      ) async {
        const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
        const subject = Profile(
          id: 'U-peer',
          displayName: 'Peer',
          rScore: 1,
        );
        await pumpBody(tester, subject: subject, viewer: viewer);

        final l10n = lookupL10n(const Locale('en'));
        expect(countFilledButtons(tester), 0);
        expect(find.byTooltip(l10n.trustThisUser), findsOneWidget);
        expect(find.text(l10n.profileRequestOptions), findsOneWidget);
        expect(find.text(l10n.profileSendRequestTo), findsNothing);
        expect(find.text(l10n.profileEyeClosed), findsOneWidget);
        await openEyeInfo(tester, l10n);
        expect(
          find.text(l10n.profileVisibilityTheyCanSeeYou('Peer')),
          findsOneWidget,
        );
      },
    );

    testWidgets('neither visibility: Trust primary, no dead-end options', (
      tester,
    ) async {
      const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
      const subject = Profile(id: 'U-peer', displayName: 'Peer');
      await pumpBody(tester, subject: subject, viewer: viewer);

      final l10n = lookupL10n(const Locale('en'));
      expect(countFilledButtons(tester), 0);
      expect(find.byTooltip(l10n.trustThisUser), findsOneWidget);
      expect(find.text(l10n.profileRequestOptions), findsNothing);
      expect(find.text(l10n.profileRequestUnavailable), findsNothing);
      expect(find.text(l10n.profileEyeClosed), findsOneWidget);
    });

    testWidgets(
      'viewer-only with outgoing trust: no Filled CTA, reason, no options',
      (
        tester,
      ) async {
        const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
        const subject = Profile(
          id: 'U-peer',
          displayName: 'Peer',
          myVote: 1,
          score: 1,
        );
        await pumpBody(tester, subject: subject, viewer: viewer);

        final l10n = lookupL10n(const Locale('en'));
        expect(countFilledButtons(tester), 0);
        expect(find.byTooltip(l10n.trustThisUser), findsNothing);
        expect(find.text(l10n.profileSendRequestTo), findsNothing);
        expect(find.text(l10n.profileRequestUnavailable), findsOneWidget);
        // #679: the forward screen is fully disabled while they cannot see you.
        expect(find.text(l10n.profileRequestOptions), findsNothing);
        expect(find.text(l10n.profileEyeClosed), findsOneWidget);
        await openEyeInfo(tester, l10n);
        expect(
          find.text(l10n.profileVisibilityYouCanSee('Peer')),
          findsOneWidget,
        );
      },
    );

    testWidgets('Send primary navigates to person-forward route', (
      tester,
    ) async {
      const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
      const subject = Profile(
        id: 'U-peer',
        displayName: 'Peer',
        score: 1,
        rScore: 1,
      );
      await pumpBody(tester, subject: subject, viewer: viewer);

      final l10n = lookupL10n(const Locale('en'));
      await tester.tap(find.text(l10n.profileSendRequestTo));
      await tester.pump();

      expect(
        effects.emitted.whereType<NavigatePush>().map((e) => e.path).toList(),
        ['$kPathForwardPerson/U-peer'],
      );
    });

    testWidgets('Request options navigates to person-forward route', (
      tester,
    ) async {
      const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
      const subject = Profile(id: 'U-peer', displayName: 'Peer', rScore: 1);
      await pumpBody(tester, subject: subject, viewer: viewer);

      final l10n = lookupL10n(const Locale('en'));
      await tester.tap(find.text(l10n.profileRequestOptions));
      await tester.pump();

      expect(
        effects.emitted.whereType<NavigatePush>().map((e) => e.path).toList(),
        ['$kPathForwardPerson/U-peer'],
      );
    });

    testWidgets('limited shows neutral status line and keeps Send primary', (
      tester,
    ) async {
      const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
      const subject = Profile(
        id: 'U-peer',
        displayName: 'Peer',
        score: 1,
        rScore: 1,
        availability: Availability(isLimited: true),
      );
      await pumpBody(tester, subject: subject, viewer: viewer);

      final l10n = lookupL10n(const Locale('en'));
      expect(find.text(l10n.availabilityLimitedTitle), findsOneWidget);
      expect(find.text(l10n.profileSendRequestTo), findsOneWidget);
      expect(find.text(l10n.profileRequestOptions), findsNothing);
    });

    testWidgets(
      'paused mutual MR removes send doors but keeps secondary Trust',
      (tester) async {
        final todayUtc = availabilityTodayUtc();
        const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
        final subject = Profile(
          id: 'U-peer',
          displayName: 'Peer',
          score: 1,
          rScore: 1,
          availability: Availability(
            resumeOn: todayUtc.add(const Duration(days: 3)),
          ),
        );
        await pumpBody(tester, subject: subject, viewer: viewer);

        final l10n = lookupL10n(const Locale('en'));
        expect(
          find.textContaining('Not taking new requests until'),
          findsOneWidget,
        );
        expect(find.text(l10n.profileSendRequestTo), findsNothing);
        expect(find.text(l10n.profileRequestOptions), findsNothing);
        expect(find.text(l10n.profileRequestUnavailable), findsNothing);
        expect(find.byTooltip(l10n.trustThisUser), findsOneWidget);
      },
    );

    testWidgets(
      'paused viewer-only removes unavailable copy and request options',
      (tester) async {
        final todayUtc = availabilityTodayUtc();
        const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
        final subject = Profile(
          id: 'U-peer',
          displayName: 'Peer',
          myVote: 1,
          score: 1,
          availability: Availability(
            resumeOn: todayUtc.add(const Duration(days: 3)),
          ),
        );
        await pumpBody(tester, subject: subject, viewer: viewer);

        final l10n = lookupL10n(const Locale('en'));
        expect(
          find.textContaining('Not taking new requests until'),
          findsOneWidget,
        );
        expect(find.text(l10n.profileRequestUnavailable), findsNothing);
        expect(find.text(l10n.profileRequestOptions), findsNothing);
        expect(find.text(l10n.profileSendRequestTo), findsNothing);
        expect(find.byTooltip(l10n.trustThisUser), findsNothing);
        expect(countFilledButtons(tester), 0);
      },
    );

    testWidgets(
      'paused subject-only keeps Trust primary without request options',
      (
        tester,
      ) async {
        final todayUtc = availabilityTodayUtc();
        const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
        final subject = Profile(
          id: 'U-peer',
          displayName: 'Peer',
          rScore: 1,
          availability: Availability(
            resumeOn: todayUtc.add(const Duration(days: 3)),
          ),
        );
        await pumpBody(tester, subject: subject, viewer: viewer);

        final l10n = lookupL10n(const Locale('en'));
        expect(find.byTooltip(l10n.trustThisUser), findsOneWidget);
        expect(find.text(l10n.profileRequestOptions), findsNothing);
        expect(find.text(l10n.profileSendRequestTo), findsNothing);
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

class _ProfileViewBodyHarness {
  _ProfileViewBodyHarness() {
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
      sharedContexts,
      env: const Env(),
      logger: Logger('test'),
    );
  }

  final authLocal = StreamingAuthLocal();
  final contactsRepository = FakeContactsRepository();
  final contactStore = ContactNameStore();
  final sharedContexts = FakePersonSharedContextPort();
  final profiles = _FakeProfileRepository();
  final likes = _FakeLikeRepository();
  final capabilities = _FakeCapabilityRepository();
  final blockCase = ControllableBlockCase();

  late final AuthCase authCase;
  late final TestRealtimeSyncPort realtimePort;
  late final RealtimeSyncCase realtimeCase;
  late final ContactsCase contactsCase;
  late final ProfileViewCase case_;
  ProfileViewCubit? _cubit;

  ProfileViewCubit get cubit => _cubit!;

  void start({required String id, bool autoFetch = true}) {
    _cubit = autoFetch
        ? ProfileViewCubit(
            id: id,
            profileViewCase: case_,
            blockCase: blockCase,
            effects: FakeUiEffectPort(),
          )
        : ProfileViewCubit.test(
            id: id,
            profileViewCase: case_,
            blockCase: blockCase,
            effects: FakeUiEffectPort(),
            autoFetch: false,
          );
  }

  Future<void> dispose() async {
    await _cubit?.close();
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
  final _changes = StreamController<RepositoryEvent<Profile>>.broadcast();

  @override
  Stream<RepositoryEvent<Profile>> get changes => _changes.stream;

  @override
  Future<Profile> fetchById(String id) async => const Profile();

  @override
  Future<List<Profile>> fetchProfilesByIds(Set<String> ids) async => const [];

  @override
  Future<void> update(
    Profile profile, {
    String? displayName,
    String? description,
    bool dropImage = false,
    dynamic image,
    bool updateHandle = false,
    String? handle,
  }) async {}

  @override
  Future<void> delete(String id) async {}

  @override
  Future<void> setAvailabilityLimited({
    required String profileId,
    required bool isLimited,
  }) async {}

  @override
  Future<void> pauseAvailability({
    required String profileId,
    required DateTime resumeOn,
  }) async {}

  @override
  Future<void> resumeAvailability({required String profileId}) async {}

  @override
  Future<void> dispose() => _changes.close();
}

final class _FakeLikeRepository implements LikeRemoteRepository {
  final _changes = StreamController<RepositoryEvent<Likable>>.broadcast();

  @override
  Stream<RepositoryEvent<Likable>> get changes => _changes.stream;

  @override
  Future<void> dispose() => _changes.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _FakeCapabilityRepository implements CapabilityRepositoryPort {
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
