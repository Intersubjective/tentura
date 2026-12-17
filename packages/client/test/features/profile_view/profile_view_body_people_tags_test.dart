import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/person_capability_cues.dart';
import 'package:tentura/domain/capability/tag_projection.dart';
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/likable.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/port/capability_repository_port.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/like/data/repository/like_remote_repository.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/people_tags/ui/widget/person_tags_block.dart';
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
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../auth/auth_test_helpers.dart';
import '../block/support/controllable_block_case.dart';
import '../contacts/contacts_case_test.dart';

const _neighbours = PersonTag(
  id: 'Ta',
  name: 'Neighbours',
  glyph: 'N',
  color: 0,
  ord: 0,
);

const _viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
const _friend = Profile(
  id: 'U-peer',
  displayName: 'Peer',
  myVote: 1,
  subjectExplicitlyTrustsViewer: true,
);

double _relativeLuminance(Color color) {
  double channel(double value) {
    final c = value / 255;
    return c <= 0.03928
        ? c / 12.92
        : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
  }

  final r = channel(color.r * 255);
  final g = channel(color.g * 255);
  final b = channel(color.b * 255);
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

double contrastRatio(Color a, Color b) {
  final l1 = _relativeLuminance(a);
  final l2 = _relativeLuminance(b);
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  group('person tags on the other-person profile', () {
    late _Harness harness;
    late PeopleTagsTestRig rig;
    late ScreenCubit screenCubit;

    setUp(() async {
      harness = _Harness();
      screenCubit = ScreenCubit(FakeUiEffectPort());
      rig = await PeopleTagsTestRig.create(
        FakePeopleTagsRepository(
          tagList: [_neighbours],
          memberList: const [
            PersonTagMembers(tagId: 'Ta', personIds: ['U-peer']),
          ],
          autoByPerson: {
            'U-peer': [
              PersonAutoTagOf(
                kind: PersonAutoTagKind.mutualContact.smallintValue,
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

    /// [peopleTagsEnabled] null leaves the body's own default (the gate).
    Future<void> pumpBody(
      WidgetTester tester, {
      Profile subject = _friend,
      Profile viewer = _viewer,
      bool? peopleTagsEnabled,
      Locale locale = const Locale('en'),
    }) async {
      harness.start(id: subject.id, autoFetch: false);
      harness.cubit.emit(
        ProfileViewState(
          profile: subject,
          cues: const PersonCapabilityCues(
            viewerVisible: [
              CapabilityWithSource(slug: 'transport', hasManualLabel: true),
            ],
          ),
        ),
      );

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
                  BlocProvider<ProfileViewCubit>.value(value: harness.cubit),
                  BlocProvider<ProfileCubit>(
                    create: (_) => _FakeProfileCubit(viewer),
                  ),
                  BlocProvider<ScreenCubit>.value(value: screenCubit),
                ],
                child: Scaffold(
                  body: CustomScrollView(
                    slivers: [
                      if (peopleTagsEnabled == null)
                        const ProfileViewBody()
                      else
                        ProfileViewBody(peopleTagsEnabled: peopleTagsEnabled),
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

    Finder capabilitySection(L10n l10n, String name) =>
        find.text(l10n.profileYourTagsFor(name));

    testWidgets(
      'automatic facts appear with the relationship while private tag controls stay in the tags block',
      (tester) async {
        await pumpBody(tester, peopleTagsEnabled: true);
        final l10n = lookupL10n(const Locale('en'));

        expect(
          find.text(l10n.profileYourTagsFor(_friend.displayName)),
          findsOneWidget,
        );
        expect(find.text(l10n.peopleTagsYourTags), findsNothing);
        expect(find.textContaining('Only you see'), findsNothing);
        expect(find.textContaining('видите только вы'), findsNothing);
        expect(find.text('Neighbours'), findsOneWidget);
        final mutualContact = find.text(l10n.constellationAutoTagMutualContact);
        expect(mutualContact, findsOneWidget);
        final tagsBlock = find.byType(PersonTagsBlock);
        expect(tagsBlock, findsOneWidget);
        expect(
          find.descendant(of: tagsBlock, matching: mutualContact),
          findsNothing,
          reason: 'automatic facts do not belong with editable private tags',
        );
        expect(
          find.descendant(of: tagsBlock, matching: find.byType(AutoTagChip)),
          findsNothing,
        );
        final relationshipCard = find.ancestor(
          of: find.byType(Switch),
          matching: find.byType(TenturaTechCard),
        );
        expect(relationshipCard, findsOneWidget);
        final automaticRow = find.descendant(
          of: relationshipCard,
          matching: find.byType(PersonAutoTagsRow),
        );
        expect(automaticRow, findsOneWidget);
        expect(
          find.descendant(of: automaticRow, matching: mutualContact),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.auto_awesome), findsNothing);
        expect(find.text(l10n.peopleTagsAutomatic), findsNothing);
        expect(find.text(l10n.constellationTagRowAdd), findsOneWidget);
        expect(
          find.descendant(
            of: tagsBlock,
            matching: find.byIcon(Icons.close),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets('+ Tag sheet has no only-you-see footer (EN)', (tester) async {
      await pumpBody(tester, peopleTagsEnabled: true);
      final l10n = lookupL10n(const Locale('en'));

      await tester.tap(find.text(l10n.constellationTagRowAdd));
      await tester.pumpAndSettle();

      expect(find.text(l10n.peopleTagsAddToTag), findsOneWidget);
      expect(find.textContaining('Only you see'), findsNothing);
      expect(find.textContaining('видите только вы'), findsNothing);
    });

    testWidgets('+ Тег sheet has no only-you-see footer (RU)', (tester) async {
      await usePhoneSurface(tester);
      await pumpBody(
        tester,
        locale: const Locale('ru'),
        peopleTagsEnabled: true,
      );
      final l10n = lookupL10n(const Locale('ru'));

      await tester.tap(find.text(l10n.constellationTagRowAdd));
      await tester.pumpAndSettle();

      expect(find.text(l10n.peopleTagsAddToTag), findsOneWidget);
      expect(find.textContaining('Only you see'), findsNothing);
      expect(find.textContaining('видите только вы'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('non-friend profile: people tags only, no footer (#897)', (
      tester,
    ) async {
      const stranger = Profile(id: 'U-stranger', displayName: 'Stranger');
      await pumpBody(
        tester,
        subject: stranger,
        peopleTagsEnabled: true,
      );
      final l10n = lookupL10n(const Locale('en'));

      expect(find.text(l10n.profileEditLabels), findsNothing);
      expect(find.text(l10n.peopleTagsYourTags), findsOneWidget);
      expect(find.text(l10n.constellationTagRowAdd), findsOneWidget);
      expect(find.textContaining('Only you see'), findsNothing);
      expect(find.textContaining('видите только вы'), findsNothing);
    });

    testWidgets('375×667 RU: one section, long labels, chip semantics (#897)', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      const longPeer = 'Алиса с очень длинным именем для проверки переноса';
      await pumpBody(
        tester,
        subject: _friend.copyWith(displayName: longPeer),
        locale: const Locale('ru'),
        peopleTagsEnabled: true,
      );
      final l10n = lookupL10n(const Locale('ru'));
      expect(find.text(l10n.profileYourTagsFor(longPeer)), findsOneWidget);
      expect(find.text(l10n.peopleTagsYourTags), findsNothing);
      expect(find.text(l10n.capabilityTagTransport), findsOneWidget);
      final semantics = tester.getSemantics(
        find.text(l10n.capabilityTagTransport),
      );
      expect(semantics.label, contains(l10n.capabilityTagTransport));
      expect(tester.takeException(), isNull);
    });

    testWidgets('capability chips on profile are not disabled-styled (#897)', (
      tester,
    ) async {
      await pumpBody(tester, peopleTagsEnabled: true);
      final chip = tester.widget<FilterChip>(find.byType(FilterChip).first);
      final labelStyle = chip.labelStyle!;
      final bg = chip.selectedColor ?? chip.backgroundColor;
      expect(bg, isNotNull);
      expect(labelStyle.color, isNotNull);
      expect(contrastRatio(labelStyle.color!, bg!), greaterThanOrEqualTo(4.5));
    });

    testWidgets('the × removes the tag from the person', (tester) async {
      await pumpBody(tester, peopleTagsEnabled: true);

      await tester.tap(
        find.descendant(
          of: find.byType(PersonTagsBlock),
          matching: find.byIcon(Icons.close),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Neighbours'), findsNothing);
      expect(
        rig.repository.appliedOps.single.map(
          (o) => (o.tagId, o.personId, o.add),
        ),
        [('Ta', 'U-peer', false)],
      );
    });

    testWidgets('people tags live inside the capability section', (
      tester,
    ) async {
      await pumpBody(tester, peopleTagsEnabled: true);
      final l10n = lookupL10n(const Locale('en'));
      final section = capabilitySection(l10n, _friend.displayName);

      expect(section, findsOneWidget);
      expect(
        find.descendant(
          of: find.ancestor(of: section, matching: find.byType(Column)).first,
          matching: find.byType(PersonTagsBlock),
        ),
        findsOneWidget,
      );
    });

    testWidgets('is absent on the own profile', (tester) async {
      await pumpBody(
        tester,
        subject: const Profile(id: 'U-viewer', displayName: 'Viewer'),
        peopleTagsEnabled: true,
      );

      expect(find.byType(PersonTagsBlock), findsNothing);
      expect(find.text('Your tags'), findsNothing);
    });

    testWidgets('is absent when the feature is switched off', (tester) async {
      await pumpBody(tester, peopleTagsEnabled: false);

      expect(find.byType(PersonTagsBlock), findsNothing);
      expect(find.text('Your tags'), findsNothing);
    });

    testWidgets('is absent when phase 1 is explicitly disabled', (
      tester,
    ) async {
      await pumpBody(tester, peopleTagsEnabled: false);

      expect(find.byType(PersonTagsBlock), findsNothing);
      expect(find.text('Your tags'), findsNothing);
    });

    group('long own tag on phone', () {
      const longTag = PersonTag(
        id: 'Tlong',
        name:
            'Очень длинное название тега для проверки переноса на узком экране',
        glyph: 'Д',
        color: 0,
        ord: 0,
      );

      setUp(() async {
        await GetIt.I.reset();
        await rig.dispose();
        rig = await PeopleTagsTestRig.create(
          FakePeopleTagsRepository(
            tagList: [longTag],
            memberList: const [
              PersonTagMembers(tagId: 'Tlong', personIds: ['U-peer']),
            ],
          ),
        );
        GetIt.I.registerSingleton<PeopleTagsCase>(rig.peopleTags);
      });

      testWidgets(
        '375×667 RU: long own tag name fits without overflow (#897)',
        (
          tester,
        ) async {
          await usePhoneSurface(tester);
          await pumpBody(
            tester,
            locale: const Locale('ru'),
            peopleTagsEnabled: true,
          );

          expect(find.text(longTag.name), findsOneWidget);
          expect(find.textContaining('видите только вы'), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    });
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
    _cubit = ProfileViewCubit.test(
      id: id,
      profileViewCase: case_,
      blockCase: blockCase,
      effects: FakeUiEffectPort(),
      autoFetch: autoFetch,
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
  List<TagProjection> subjectiveTags = const [];

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<PersonCapabilityCues> fetchCues(String subjectId) async =>
      PersonCapabilityCues.empty;

  @override
  Future<List<TagProjection>> fetchSubjectiveTags(String targetId) async =>
      subjectiveTags;

  @override
  Future<void> dispose() => _changes.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
