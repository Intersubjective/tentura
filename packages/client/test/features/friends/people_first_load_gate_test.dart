import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/features/capability/ui/widget/network_person_card.dart';
import 'package:tentura/domain/entity/invitation_entity.dart';
import 'package:tentura/features/friends/ui/screen/friends_screen.dart';
import 'package:tentura/features/friends/ui/widget/people_without_accounts.dart';
import 'package:tentura/features/phantoms/domain/entity/phantom.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_handler.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/enums.dart';
import 'package:logging/logging.dart';

import 'package:tentura/data/repository/presence_repository.dart';
import 'package:tentura/domain/capability/friend_context.dart';
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/likable.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/person_visibility_state.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/port/people_context_repository_port.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/friends/data/repository/friends_remote_repository.dart';
import 'package:tentura/features/friends/domain/entity/person_list_meta.dart';
import 'package:tentura/features/friends/domain/use_case/friends_case.dart';
import 'package:tentura/features/friends/ui/bloc/friends_cubit.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/like/data/repository/like_remote_repository.dart';
import 'package:tentura/ui/widget/linear_pi_active.dart';
import 'package:tentura/ui/widget/presence_avatar.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

import '../../support/avatar_rating_paints.dart';
import '../../support/people_section_expectations.dart';
import '../../support/people_tags_widget_harness.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/root_title_expectations.dart';
import '../../support/profile_reach_wire.dart';
import 'package:tentura/features/profile/data/repository/profile_repository.dart';
import '../../support/fake_app_navigator.dart';
import '../../support/fake_block_case.dart';
import '../../support/phone_surface.dart';
import '../../support/typography_expectations.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../auth/auth_test_helpers.dart';
import '../contacts/contacts_case_test.dart';

class _ViewerCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(
    profile: Profile(id: 'viewer', displayName: 'Viewer'),
  );

  @override
  Stream<ProfileState> get stream => const Stream.empty();
}

class _PresenceCubit extends Mock implements PresenceCubit {
  @override
  Map<String, UserPresenceStatus> get state => const {};

  @override
  Stream<Map<String, UserPresenceStatus>> get stream => const Stream.empty();
}

Future<void> _flush(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump();
  }
}

void main() {
  group('Russian People list fits larger text on a compact phone', () {
    testWidgets(
      'repository-loaded Russian People rows show one context at 375×667 with larger text',
      (tester) async {
        const viewport = Size(375, 667);
        const scale = 1.3;
        const locale = Locale('ru');
        const newId = 'Ufriend000001';
        const trustedId = 'Ufriend000002';
        const reachId = 'Ufriend000003';
        const countedId = 'Ufriend000004';
        final now = DateTime.utc(2026, 11, 5, 15);
        RelativeTimestampTicker.debugClock = () => now;
        addTearDown(() => RelativeTimestampTicker.debugClock = null);
        useTitleTestViewport(tester, viewport, scale);
        await tester.runAsync(loadBundledBodyFont);

        final sent = <WireSent>[];
        final harness = await tester.runAsync(() async {
          late final _FriendsHarness result;
          await withRemoteWire(
            {
              'FriendsFetch': {
                'vote_user': [
                  _trustedPersonWire(newId, 'Анна', trustsViewer: true),
                  _trustedPersonWire(trustedId, 'Борис', trustsViewer: true),
                  _trustedPersonWire(reachId, 'Вера', trustsViewer: false),
                  _trustedPersonWire(countedId, 'Дарья', trustsViewer: true),
                ],
              },
              'PeopleListMetaFetch': {
                'peopleListMeta': [
                  {
                    '__typename': 'v2_PersonListMeta',
                    'id': newId,
                    'newSince': now
                        .subtract(const Duration(minutes: 1))
                        .toIso8601String(),
                    'newReason': 'invite',
                    'lastInteractionAt': null,
                  },
                  {
                    '__typename': 'v2_PersonListMeta',
                    'id': trustedId,
                    'newSince': null,
                    'newReason': null,
                    'lastInteractionAt': now
                        .subtract(const Duration(minutes: 1))
                        .toIso8601String(),
                  },
                ],
              },
            },
            sent,
            (remote) async {
              result = _FriendsHarness(remote: remote);
              addTearDown(result.dispose);
              result.capabilities.contexts = const {
                newId: FriendContext(activeForwardsToCount: 7),
                countedId: FriendContext(coInvolvedBeaconsCount: 2),
              };
              await _loadSectionFriends(result, count: 4);
            },
          );
          return result;
        });
        expect(
          sent.map((request) => request.operationName),
          containsAll(['FriendsFetch', 'PeopleListMetaFetch']),
        );

        final loaded = harness!;
        final screenCubit = ScreenCubit.local(loaded.effects);
        GetIt.I
          ..registerSingleton<FriendsCubit>(loaded.cubit)
          ..registerSingleton<FriendsCase>(loaded.friendsCase)
          ..registerSingleton<AuthCase>(loaded.authCase)
          ..registerSingleton<InvitationRepository>(loaded.invitations)
          ..registerSingleton<UiEffectPort>(loaded.effects);
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await screenCubit.close();
          await GetIt.I.unregister<FriendsCubit>();
          await GetIt.I.unregister<FriendsCase>();
          await GetIt.I.unregister<AuthCase>();
          await GetIt.I.unregister<InvitationRepository>();
          await GetIt.I.unregister<UiEffectPort>();
        });
        await tester.pumpPeopleTagsWidget(
          MaterialApp(
            locale: locale,
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: TenturaResponsiveScope(
              child: MultiBlocProvider(
                providers: [
                  BlocProvider<ScreenCubit>.value(value: screenCubit),
                  BlocProvider<ProfileCubit>.value(value: _ViewerCubit()),
                  BlocProvider<PresenceCubit>.value(value: _PresenceCubit()),
                ],
                child: const FriendsScreen(),
              ),
            ),
          ),
        );
        await _flush(tester);

        final screen = tester.element(find.byType(FriendsScreen));
        expect(MediaQuery.sizeOf(screen), viewport);
        expect(MediaQuery.textScalerOf(screen).scale(10), 10 * scale);
        expect(tester.takeException(), isNull);
        final l10n = lookupL10n(locale);
        final relative = l10n.relativeTimeMinutesAgo(1);
        Map<String, List<String>> copyFor(List<String> names) => {
          for (final name in names) name: personRowCopy(accountRow(name)),
        };
        const repositoryNames = ['Анна', 'Борис', 'Вера', 'Дарья'];
        final screenCopy = copyFor(repositoryNames);
        final repositoryCopy = {
          'Анна': ['Анна', l10n.friendsPeopleNewReasonInvite(relative)],
          'Борис': ['Борис', '${l10n.trustSentenceMutual} · $relative'],
          'Вера': ['Вера', l10n.personReachViewerOnly],
          'Дарья': ['Дарья', l10n.friendContextSharedShort(2)],
        };

        // The root's FriendsCubit supplies profiles, counts and New metadata,
        // but no person with forwards or without any relation. Exercise those
        // two row variants through the same list body's additional-people slot, with
        // the same loaded friends, viewport and text scale.
        await tester.pumpWidget(const SizedBox.shrink());
        await _pumpTrustedSections(
          tester,
          loaded,
          locale: locale,
          additionalPeople: const TenturaTechCard(
            child: Column(
              children: [
                NetworkPersonCard(
                  profile: Profile(id: 'forwarded-peer', displayName: 'Елена'),
                  friendContext: FriendContext(activeForwardsToCount: 3),
                ),
                NetworkPersonCard(
                  profile: Profile(id: 'unrelated-peer', displayName: 'Жанна'),
                ),
              ],
            ),
          ),
        );
        final body = tester.element(find.byType(FriendsListBody));
        expect(MediaQuery.sizeOf(body), viewport);
        expect(MediaQuery.textScalerOf(body).scale(10), 10 * scale);
        expect(tester.takeException(), isNull);
        final bodyCopy = copyFor(repositoryNames);
        final scroll = tester.state<ScrollableState>(
          verticalRootScroll(find.byType(FriendsListBody)),
        );
        scroll.position.jumpTo(scroll.position.maxScrollExtent);
        await _flush(tester);
        expect(tester.takeException(), isNull);
        for (final name in ['Елена', 'Жанна']) {
          expect(accountRow(name), findsOneWidget);
        }
        bodyCopy.addAll(copyFor(['Елена', 'Жанна']));
        expect(
          {
            'screen': screenCopy,
            'list body': bodyCopy,
          },
          {
            'screen': repositoryCopy,
            'list body': {
              ...repositoryCopy,
              'Елена': [
                'Елена',
                l10n.friendContextInboxShort(3),
              ],
              'Жанна': [
                'Жанна',
                l10n.trustSentenceNone,
              ],
            },
          },
        );
      },
    );
  });

  group('Trusted tab section cards', () {
    testWidgets('orders all three groups on a Russian phone with larger text', (
      tester,
    ) async {
      const viewport = Size(375, 667);
      const scale = 1.3;
      useTitleTestViewport(tester, viewport, scale);
      await tester.runAsync(loadBundledBodyFont);
      final now = DateTime.now().toUtc();
      final harness = _FriendsHarness();
      addTearDown(harness.dispose);
      harness.friendsRepository
        ..result = [_friend('Анна'), _friend('Борис')]
        ..listMetaResult = {
          'Анна': PersonListMeta(
            id: 'Анна',
            newSince: now.subtract(const Duration(days: 1)),
            newReason: PersonNewReason.invite,
          ),
        };
      await _loadSectionFriends(harness);
      const locale = Locale('ru');
      await _pumpTrustedSections(
        tester,
        harness,
        locale: locale,
        additionalPeople: PeopleWithoutAccounts(
          people: [
            for (final (id, name) in [
              ('PHolga', 'Ольга'),
              ('PHmaria', 'Мария'),
            ])
              Phantom(
                id: id,
                displayName: name,
                hasPrivateAvatar: false,
                ownTagIds: const [],
                inviteState: PhantomInviteState.none,
                createdAt: now,
              ),
          ],
          onInviteChanged: () async {},
          onOpenPerson: (_) {},
        ),
      );

      final body = tester.element(find.byType(FriendsListBody));
      expect(MediaQuery.sizeOf(body), viewport);
      expect(MediaQuery.textScalerOf(body).scale(10), 10 * scale);
      expect(tester.takeException(), isNull);
      for (final name in ['Анна', 'Борис', 'Ольга', 'Мария']) {
        expect(find.text(name), findsOneWidget);
      }
      final l10n = lookupL10n(locale);
      final newHeader = expectPeopleSectionHeader(
        tester,
        l10n.friendsPeopleSectionNew,
        1,
      );
      final trustedHeader = expectPeopleSectionHeader(tester, 'Доверенные', 1);
      expect(
        tester.widget<TenturaSectionHeader>(trustedHeader).label,
        l10n.friendsPeopleSectionTrusted,
      );
      final placeholdersHeader = expectPeopleSectionHeader(
        tester,
        l10n.peopleWithoutAccounts,
        2,
      );
      expect(find.byType(TenturaSectionHeader), findsNWidgets(3));
      expect(find.byType(TenturaTechCard), findsNWidgets(3));
      final newCard = expectPeopleSectionCard(tester, [accountRow('Анна')]);
      final trustedCard = expectPeopleSectionCard(tester, [
        accountRow('Борис'),
      ]);
      final placeholdersCard = expectPeopleSectionCard(tester, [
        find.text('Ольга'),
        find.text('Мария'),
      ]);
      expectPeopleVerticalOrder(tester, [
        newHeader,
        newCard,
        trustedHeader,
        trustedCard,
        placeholdersHeader,
        placeholdersCard,
      ]);
    });

    testWidgets('wire metadata puts the invitee in New and the other person in '
        'Trusted, with no placeholder section', (tester) async {
      const invitedId = 'Ufriend000001';
      const trustedId = 'Ufriend000002';
      final now = DateTime.now().toUtc();
      final sent = <WireSent>[];
      final harness = await tester.runAsync(() async {
        late final _FriendsHarness result;
        await withRemoteWire(
          {
            'FriendsFetch': {
              'vote_user': [
                _trustedPersonWire(invitedId, 'Ada', trustsViewer: true),
                _trustedPersonWire(trustedId, 'Boris', trustsViewer: true),
              ],
            },
            'PeopleListMetaFetch': {
              'peopleListMeta': [
                {
                  '__typename': 'v2_PersonListMeta',
                  'id': invitedId,
                  'newSince': now
                      .subtract(const Duration(days: 1))
                      .toIso8601String(),
                  'newReason': 'invite',
                  'lastInteractionAt': null,
                },
                {
                  '__typename': 'v2_PersonListMeta',
                  'id': trustedId,
                  'newSince': null,
                  'newReason': null,
                  'lastInteractionAt': now.toIso8601String(),
                },
              ],
            },
          },
          sent,
          (remote) async {
            result = _FriendsHarness(remote: remote);
            addTearDown(result.dispose);
            await _loadSectionFriends(result);
          },
        );
        return result;
      });
      expect(
        sent.map((request) => request.operationName),
        contains('PeopleListMetaFetch'),
      );
      await _pumpTrustedSections(tester, harness!);

      final l10n = lookupL10n(const Locale('en'));
      expect(peopleSectionText(l10n.peopleWithoutAccounts), findsNothing);
      expect(find.byType(PeopleWithoutAccounts), findsNothing);
      expect(accountRow('Ada'), findsOneWidget);
      expect(accountRow('Boris'), findsOneWidget);
      expectUniqueAccountRows(tester, [invitedId, trustedId]);
      expect(tester.takeException(), isNull);
      final newHeader = expectPeopleSectionHeader(
        tester,
        l10n.friendsPeopleSectionNew,
        1,
      );
      final trustedHeader = expectPeopleSectionHeader(tester, 'Trusted', 1);
      expect(find.byType(TenturaSectionHeader), findsNWidgets(2));
      expect(find.byType(TenturaTechCard), findsNWidgets(2));
      final newCard = expectPeopleSectionCard(tester, [accountRow('Ada')]);
      final trustedCard = expectPeopleSectionCard(tester, [
        accountRow('Boris'),
      ]);
      expectPeopleVerticalOrder(tester, [
        newHeader,
        newCard,
        trustedHeader,
        trustedCard,
      ]);
    });
  });

  testWidgets(
    'People moves its title from the list to the toolbar in Russian',
    (tester) async {
      await tester.runAsync(loadBundledBodyFont);
      useTitleTestViewport(tester, kPhoneSurface, 1.3);
      final harness = _FriendsHarness();
      final screenCubit = ScreenCubit.local(harness.effects);
      harness.friendsRepository.result = [
        for (var i = 0; i < 24; i++)
          _friend('person-$i').copyWith(displayName: 'Анна $i'),
      ];
      GetIt.I
        ..registerSingleton<FriendsCubit>(harness.cubit)
        ..registerSingleton<FriendsCase>(harness.friendsCase)
        ..registerSingleton<AuthCase>(harness.authCase)
        ..registerSingleton<InvitationRepository>(harness.invitations)
        ..registerSingleton<UiEffectPort>(harness.effects);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await screenCubit.close();
        await harness.dispose();
        await GetIt.I.unregister<FriendsCubit>();
        await GetIt.I.unregister<FriendsCase>();
        await GetIt.I.unregister<AuthCase>();
        await GetIt.I.unregister<InvitationRepository>();
        await GetIt.I.unregister<UiEffectPort>();
      });
      harness.signIn();
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          locale: const Locale('ru'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: TenturaResponsiveScope(
            child: MultiBlocProvider(
              providers: [
                BlocProvider<ScreenCubit>.value(value: screenCubit),
                BlocProvider<ProfileCubit>.value(value: _ViewerCubit()),
                BlocProvider<PresenceCubit>.value(value: _PresenceCubit()),
              ],
              child: const FriendsScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final screen = find.byType(FriendsScreen);
      await expectRootTitleHandoff(
        tester,
        screen: screen,
        // The outer scroll owns the heading; the inner scroll owns the rows.
        scroll: verticalRootScroll(screen).first,
        scrollDistance: tester
            .state<NestedScrollViewState>(find.byType(NestedScrollView))
            .outerController
            .position
            .maxScrollExtent,
        title: lookupL10n(const Locale('ru')).network,
        returnToTop: false,
      );
    },
  );

  testWidgets(
    'Roboto Flex typography fits the loaded People screen on a Russian phone',
    (tester) async {
      await tester.runAsync(loadBundledBodyFont);
      final harness = _FriendsHarness();
      final screen = ScreenCubit.local(harness.effects);
      harness.friendsRepository.result = [
        _friend('anna').copyWith(displayName: 'Анна'),
      ];
      GetIt.I
        ..registerSingleton<FriendsCubit>(harness.cubit)
        ..registerSingleton<FriendsCase>(harness.friendsCase)
        ..registerSingleton<AuthCase>(harness.authCase)
        ..registerSingleton<InvitationRepository>(harness.invitations)
        ..registerSingleton<UiEffectPort>(harness.effects);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await screen.close();
        await harness.dispose();
        GetIt.I
          ..unregister<FriendsCubit>()
          ..unregister<FriendsCase>()
          ..unregister<AuthCase>()
          ..unregister<InvitationRepository>()
          ..unregister<UiEffectPort>();
      });

      await usePhoneSurface(tester);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = kPhoneSurface;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      harness.signIn();
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          locale: const Locale('ru'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: TenturaResponsiveScope(
            child: MultiBlocProvider(
              providers: [
                BlocProvider<ScreenCubit>.value(value: screen),
                BlocProvider<ProfileCubit>.value(value: _ViewerCubit()),
                BlocProvider<PresenceCubit>.value(value: _PresenceCubit()),
              ],
              child: const FriendsScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle(
        const Duration(milliseconds: 16),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 10),
      );

      expect(find.text('Анна'), findsOneWidget);
      expect(find.text(lookupL10n(const Locale('ru')).network), findsOneWidget);
      expectRussianPhoneTypography(tester, find.byType(FriendsScreen));
    },
  );

  testWidgets(
    'People renders a rated mutual contact without avatar rating marks',
    (
      tester,
    ) async {
      const id = 'Ufriend000001';
      const name = 'Ada Lovelace';
      final sent = <WireSent>[];
      final harness = await tester.runAsync(() async {
        late final _FriendsHarness result;
        await withRemoteWire(
          {
            'FriendsFetch': {
              'vote_user': [
                {
                  '__typename': 'vote_user',
                  'user': {
                    '__typename': 'user',
                    'id': id,
                    'display_name': name,
                    'handle': null,
                    'description': '',
                    'my_vote': 1,
                    'trusts_viewer': true,
                    'is_mutual_friend': true,
                    'image': null,
                    'scores': [
                      {
                        '__typename': 'graph_score',
                        'src_score': 70.0,
                        'dst_score': 80.0,
                      },
                    ],
                    'user_presence': null,
                    'user_availability': null,
                  },
                },
              ],
            },
            'PeopleListMetaFetch': {
              'peopleListMeta': const <Map<String, Object?>>[],
            },
          },
          sent,
          (remote) async {
            result = _FriendsHarness(remote: remote);
            addTearDown(result.dispose);
            final loaded = result.cubit.stream
                .firstWhere((state) => state.firstLoadDone || state.hasError)
                .timeout(const Duration(seconds: 5));
            result.signIn();
            await loaded;
          },
        );
        return result;
      });
      final cubit = harness!.cubit;
      expect(
        sent.map((request) => request.operationName),
        contains('FriendsFetch'),
      );
      expect(cubit.state.loadError, isNull);
      expect(cubit.state.friends[id]?.isMutualFriend, isTrue);
      expect(cubit.state.friends[id]?.score, 80);

      final screen = ScreenCubit.local(harness.effects);
      addTearDown(screen.close);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: MultiBlocProvider(
            providers: [
              BlocProvider<ScreenCubit>.value(value: screen),
              BlocProvider<ProfileCubit>.value(value: _ViewerCubit()),
              BlocProvider<PresenceCubit>.value(value: _PresenceCubit()),
            ],
            child: Scaffold(body: FriendsListBody(friendsCubit: cubit)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final card = find.byType(NetworkPersonCard);
      expect(card, findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.text(name)),
        findsOneWidget,
      );
      final avatar = find.descendant(of: card, matching: avatarFor(id));
      expect(avatar, findsOneWidget);
      expect(avatarRatingPaints(tester, avatar), isEmpty);
    },
  );

  group('Reach text in People', () {
    testWidgets(
      'only a trusted person who cannot see the viewer gets a reach note',
      (
        tester,
      ) async {
        final sent = <WireSent>[];
        final harness = await tester.runAsync(() async {
          late final _FriendsHarness result;
          await withRemoteWire(
            {
              'FriendsFetch': {
                'vote_user': [
                  _trustedPersonWire(
                    'Uoneway00001',
                    'Анна',
                    trustsViewer: false,
                  ),
                  _trustedPersonWire(
                    'Umutual00001',
                    'Борис',
                    trustsViewer: true,
                  ),
                  _trustedPersonWire(
                    'Ureverse0001',
                    'Женя',
                    trustsViewer: false,
                    reverseScore: 1,
                  ),
                ],
              },
              'PeopleListMetaFetch': {
                'peopleListMeta': const <Map<String, Object?>>[],
              },
            },
            sent,
            (remote) async {
              result = _FriendsHarness(remote: remote);
              addTearDown(result.dispose);
              final loaded = result.cubit.stream
                  .firstWhere((state) => state.firstLoadDone || state.hasError)
                  .timeout(const Duration(seconds: 5));
              result.signIn();
              await loaded;
            },
          );
          return result;
        });
        final cubit = harness!.cubit;
        expect(
          sent.map((request) => request.operationName),
          contains('FriendsFetch'),
        );
        expect(cubit.state.loadError, isNull);
        expect(
          personVisibilityStateOf(cubit.state.friends['Uoneway00001']!),
          PersonVisibilityState.viewerOnly,
        );
        expect(
          personVisibilityStateOf(cubit.state.friends['Umutual00001']!),
          PersonVisibilityState.mutual,
        );
        expect(
          personVisibilityStateOf(cubit.state.friends['Ureverse0001']!),
          PersonVisibilityState.mutual,
        );

        final screen = ScreenCubit.local(harness.effects);
        addTearDown(screen.close);
        Future<void> pumpPeople(Widget body) async {
          await tester.pumpWidget(
            MaterialApp(
              locale: const Locale('ru'),
              theme: TenturaTheme.light(),
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              home: TenturaResponsiveScope(
                child: MultiBlocProvider(
                  providers: [
                    BlocProvider<ScreenCubit>.value(value: screen),
                    BlocProvider<ProfileCubit>.value(value: _ViewerCubit()),
                    BlocProvider<PresenceCubit>.value(value: _PresenceCubit()),
                  ],
                  child: Scaffold(body: body),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
        }

        List<String> cardLines(String name) {
          final card = find.ancestor(
            of: find.text(name),
            matching: find.byType(NetworkPersonCard),
          );
          expect(card, findsOneWidget);
          final avatarText = tester
              .widgetList<Text>(
                find.descendant(
                  of: find.descendant(
                    of: card,
                    matching: find.byType(PresenceAvatar),
                  ),
                  matching: find.byType(Text),
                ),
              )
              .toSet();
          return tester
              .widgetList<Text>(
                find.descendant(of: card, matching: find.byType(Text)),
              )
              .where((text) => !avatarText.contains(text))
              .map((text) => text.data ?? text.textSpan!.toPlainText())
              .toList();
        }

        // FriendsFetch only returns outgoing votes and omits the bond flag.
        // Fetch the other projections through the profile query before opening
        // their cards. Sending them as FriendsFetch rows would invent wire data.
        const otherPeople = [
          Profile(id: 'U-mr', displayName: 'Вера', score: 1),
          Profile(
            id: 'U-bond',
            displayName: 'Глеб',
            myVote: 1,
            sharesActiveContext: true,
          ),
          Profile(
            id: 'U-in',
            displayName: 'Дина',
            subjectExplicitlyTrustsViewer: true,
          ),
          Profile(id: 'U-neither', displayName: 'Егор'),
        ];
        final profileReads = <WireSent>[];
        final cardProfiles = await tester.runAsync(() async {
          final fetched = <Profile>[];
          await withRemoteWire(
            const {},
            profileReads,
            (remote) async {
              final repo = ProfileRepository(remote);
              addTearDown(repo.dispose);
              for (final person in otherPeople) {
                fetched.add(
                  await repo
                      .fetchById(person.id)
                      .timeout(const Duration(seconds: 5)),
                );
              }
            },
            responseFor: (request) async => profileReachWire(
              otherPeople.singleWhere(
                (person) => person.id == request.variables['id'],
              ),
            ),
          );
          return fetched;
        });
        expect(
          profileReads.map((request) => request.operationName),
          everyElement('UserFetchById'),
        );
        final otherProfiles = cardProfiles!;
        expect(otherProfiles.map(personVisibilityStateOf), [
          PersonVisibilityState.viewerOnly,
          PersonVisibilityState.sharedContext,
          PersonVisibilityState.subjectOnly,
          PersonVisibilityState.neither,
        ]);
        await pumpPeople(
          Column(
            children: [
              for (final profile in otherProfiles)
                NetworkPersonCard(profile: profile),
            ],
          ),
        );
        expect(cardLines('Вера'), ['Вера', 'Доверия пока нет']);
        expect(cardLines('Глеб'), ['Глеб', 'Вы доверяете этому человеку']);
        expect(cardLines('Дина'), ['Дина', 'Этот человек доверяет вам']);
        expect(cardLines('Егор'), ['Егор', 'Доверия пока нет']);

        await pumpPeople(FriendsListBody(friendsCubit: cubit));
        expect(cardLines('Борис'), ['Борис', 'Вы доверяете друг другу']);
        expect(cardLines('Женя'), ['Женя', 'Вы доверяете этому человеку']);
        expect(cardLines('Анна'), ['Анна', 'Не видит вас']);
      },
    );
  });

  for (final (locale, surface, scale) in [
    (const Locale('ru'), kPhoneSurface, 1.3),
    (const Locale('en'), const Size(390, 844), 1.0),
    (const Locale('en'), const Size(1440, 900), 1.0),
  ]) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'People shows count-free skeleton card groups until the first read '
        '(${locale.languageCode}, $surface, $brightness)',
        (tester) async {
          useTitleTestViewport(tester, surface, scale);
          final harness = _FriendsHarness();
          final initial = Completer<Iterable<Profile>>();
          harness.friendsRepository.pending.add(initial);
          harness.invitations.pendingCount = 2;
          harness.signIn();
          await _pumpPeopleScreen(tester, harness, locale, brightness);
          await _flush(tester);
          expect(harness.friendsRepository.fetchCalls, 1);
          final l10n = lookupL10n(locale);
          void expectSkeleton() {
            expect(initial.isCompleted, isFalse);
            expect(find.byType(CircularProgressIndicator), findsNothing);
            expect(find.byType(LinearProgressIndicator), findsNothing);
            expect(find.byType(LinearPiActive), findsNothing);
            expect(find.byType(TenturaEmptyState), findsNothing);
            expect(find.byType(TenturaCountBadge), findsNothing);
            expect(find.byType(NetworkPersonCard), findsNothing);
            expect(
              tester
                  .widget<TenturaPageTitle>(find.byType(TenturaPageTitle))
                  .subtitle,
              isNull,
            );
            final cards = find.byType(TenturaTechCard);
            expect(cards, findsNWidgets(2));
            for (var i = 0; i < 2; i++) {
              final rows = find.descendant(
                of: cards.at(i),
                matching: find.byType(TenturaListRow),
              );
              expect(rows, findsNWidgets(3));
              for (final row in tester.widgetList<TenturaListRow>(rows)) {
                expect(row.leading, isA<TenturaInsetBox>());
                expect(row.title, isA<TenturaInsetBox>());
                expect(row.minHeight, 72);
              }
            }
            expect(tester.takeException(), isNull);
          }

          await tester.pump(const Duration(milliseconds: 500));
          expectSkeleton();
          // Primary data must still be gated beyond the opt-in timeout.
          await tester.pump(const Duration(milliseconds: 2100));
          expectSkeleton();
          initial.complete([_friend('Ada'), _friend('Boris')]);
          await _flush(tester);
          expect(accountRow('Ada'), findsOneWidget);
          expect(accountRow('Boris'), findsOneWidget);
          expect(find.byType(TenturaInsetBox), findsNothing);
          expect(find.text(l10n.peopleRootSubtitle(2, 0)), findsOneWidget);
          expect(find.byType(TenturaCountBadge), findsNWidgets(2));
          expect(tester.takeException(), isNull);

          // Let a local event's debounced reconciliation finish before testing
          // a separate catch-up from a missed server notification.
          harness.friendsRepository.result = harness.cubit.state.friends.values;
          await tester.pump(const Duration(milliseconds: 101));
          await _flush(tester);
          final refresh = Completer<Iterable<Profile>>();
          harness.friendsRepository.pending.add(refresh);
          final reads = harness.friendsRepository.fetchCalls;
          harness.realtimePort.emitCatchUp();
          await _flush(tester);
          await tester.pump(const Duration(milliseconds: 101));
          await _flush(tester);
          expect(harness.friendsRepository.fetchCalls, reads + 1);
          for (var i = 0; i < 30; i++) {
            await tester.pump(const Duration(milliseconds: 100));
            expect(refresh.isCompleted, isFalse);
            expect(accountRow('Ada'), findsOneWidget);
            expect(accountRow('Boris'), findsOneWidget);
            expect(find.byType(TenturaInsetBox), findsNothing);
          }
          refresh.complete([
            _friend('ada').copyWith(displayName: 'Ada refreshed'),
            _friend('boris').copyWith(displayName: 'Boris'),
          ]);
          await _flush(tester);
          expect(find.text('Ada refreshed'), findsOneWidget);
          expect(find.text('Ada'), findsNothing);
          expect(find.text('Boris'), findsOneWidget);
          expect(find.byType(CircularProgressIndicator), findsNothing);
          expect(harness.effects.emitted, isEmpty);
        },
      );
    }
  }

  testWidgets('a failed wire refresh keeps rows and Retry fetches fresh data '
      'on a Russian phone', (tester) async {
    const locale = Locale('ru');
    useTitleTestViewport(tester, kPhoneSurface, 1.3);
    registerFakeAppNavigator();
    GetIt.I.registerSingleton<Logger>(Logger('people-refresh-test'));
    addTearDown(() => GetIt.I.unregister<Logger>());
    const id = 'Ufriend000001';
    var fail = false;
    var name = 'Анна';
    final sent = <WireSent>[];
    await withRemoteWire(
      const {},
      sent,
      (remote) async {
        final harness = _FriendsHarness(remote: remote)..signIn();
        await _pumpPeopleScreen(tester, harness, locale, Brightness.dark);
        await _flush(tester);
        expect(accountRow('Анна'), findsOneWidget);
        final reads = sent.where((r) => r.operationName == 'FriendsFetch');
        final loadedReads = reads.length;

        fail = true;
        await tester
            .widget<RefreshIndicator>(find.byType(RefreshIndicator))
            .onRefresh();
        await tester.pumpAndSettle();
        expect(reads.length, loadedReads + 1);
        expect(accountRow('Анна'), findsOneWidget);
        expect(find.byType(TenturaEmptyState), findsNothing);
        expect(find.byType(TenturaInsetBox), findsNothing);
        expect(find.byType(SnackBar), findsOneWidget);
        final retry = find.widgetWithText(
          SnackBarAction,
          lookupL10n(locale).myWorkRetry,
        );
        expect(retry, findsOneWidget);
        expect(tester.takeException(), isNull);

        fail = false;
        name = 'Вера';
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(reads.length, loadedReads + 2);
        expect(accountRow('Вера'), findsOneWidget);
        expect(accountRow('Анна'), findsNothing);
        expect(find.byType(SnackBar), findsNothing);
        expect(tester.takeException(), isNull);
      },
      errorFor: (r) => fail && r.operationName == 'FriendsFetch'
          ? {'message': 'People temporarily unavailable'}
          : null,
      responseFor: (r) async => switch (r.operationName) {
        'FriendsFetch' => {
          'vote_user': [_trustedPersonWire(id, name, trustsViewer: true)],
        },
        'PeopleListMetaFetch' => {'peopleListMeta': <Object>[]},
        _ => throw StateError('Unexpected operation: ${r.operationName}'),
      },
    );
  });
}

Future<void> _pumpPeopleScreen(
  WidgetTester tester,
  _FriendsHarness harness,
  Locale locale,
  Brightness brightness,
) async {
  final screen = ScreenCubit.local(harness.effects);
  GetIt.I
    ..registerSingleton<FriendsCubit>(harness.cubit)
    ..registerSingleton<FriendsCase>(harness.friendsCase)
    ..registerSingleton<AuthCase>(harness.authCase)
    ..registerSingleton<InvitationRepository>(harness.invitations)
    ..registerSingleton<UiEffectPort>(harness.effects);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await screen.close();
    await harness.dispose();
    await GetIt.I.unregister<FriendsCubit>();
    await GetIt.I.unregister<FriendsCase>();
    await GetIt.I.unregister<AuthCase>();
    await GetIt.I.unregister<InvitationRepository>();
    await GetIt.I.unregister<UiEffectPort>();
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: brightness == Brightness.dark
          ? TenturaTheme.dark()
          : TenturaTheme.light(),
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: UiEffectHandler(
        effects: harness.effects,
        child: TenturaResponsiveScope(
          child: MultiBlocProvider(
            providers: [
              BlocProvider<ScreenCubit>.value(value: screen),
              BlocProvider<ProfileCubit>.value(value: _ViewerCubit()),
              BlocProvider<PresenceCubit>.value(value: _PresenceCubit()),
            ],
            child: const FriendsScreen(),
          ),
        ),
      ),
    ),
  );
}

Future<void> _loadSectionFriends(
  _FriendsHarness harness, {
  int count = 2,
}) async {
  final loaded = harness.cubit.stream
      .firstWhere((state) => state.firstLoadDone || state.hasError)
      .timeout(const Duration(seconds: 5));
  harness.signIn();
  final state = await loaded;
  expect(state.loadError, isNull);
  expect(state.friends, hasLength(count));
}

Future<void> _pumpTrustedSections(
  WidgetTester tester,
  _FriendsHarness harness, {
  Locale locale = const Locale('en'),
  Widget? additionalPeople,
}) async {
  final screen = ScreenCubit.local(harness.effects);
  addTearDown(screen.close);
  await tester.pumpPeopleTagsWidget(
    MaterialApp(
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: MultiBlocProvider(
          providers: [
            BlocProvider<ScreenCubit>.value(value: screen),
            BlocProvider<ProfileCubit>.value(value: _ViewerCubit()),
            BlocProvider<PresenceCubit>.value(value: _PresenceCubit()),
          ],
          child: Scaffold(
            body: FriendsListBody(
              friendsCubit: harness.cubit,
              additionalPeople: additionalPeople,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Map<String, dynamic> _trustedPersonWire(
  String id,
  String name, {
  required bool trustsViewer,
  double reverseScore = 0,
}) => {
  '__typename': 'vote_user',
  'user': {
    '__typename': 'user',
    'id': id,
    'display_name': name,
    'handle': null,
    'description': '',
    'my_vote': 1,
    'trusts_viewer': trustsViewer,
    'is_mutual_friend': trustsViewer,
    'image': null,
    'scores': [
      {
        '__typename': 'graph_score',
        'src_score': reverseScore,
        'dst_score': 0.0,
      },
    ],
    'user_presence': null,
    'user_availability': null,
  },
};

Profile _friend(String id, {bool isFriend = true}) => Profile(
  id: id,
  displayName: id,
  myVote: isFriend ? 1 : 0,
);

final class _FriendsHarness {
  _FriendsHarness({RemoteApiService? remote}) {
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
    friendsCase = FriendsCase(
      capabilities,
      invitations,
      likes,
      remote == null
          ? friendsRepository
          : FriendsRemoteRepository(
              remoteApiService: remote,
              log: Logger('test'),
            ),
      presence,
      contactsCase,
      authCase,
      realtimeCase,
      blockCase,
    );
    cubit = FriendsCubit(friendsCase, effects);
  }

  final authLocal = StreamingAuthLocal();
  final contactsRepository = FakeContactsRepository();
  final contactStore = ContactNameStore();
  final capabilities = _FakePeopleContextRepository();
  final invitations = _FakeInvitationRepository();
  final likes = _FakeLikeRepository();
  final friendsRepository = _FakeFriendsRepository();
  final presence = _FakePresenceRepository();
  final effects = FakeUiEffectPort();
  final blockCase = FakeBlockCase();

  late final AuthCase authCase;
  late final TestRealtimeSyncPort realtimePort;
  late final RealtimeSyncCase realtimeCase;
  late final ContactsCase contactsCase;
  late final FriendsCase friendsCase;
  late final FriendsCubit cubit;

  void signIn() => authLocal.emit('viewer');

  Future<void> dispose() async {
    await cubit.close();
    await contactsCase.dispose();
    await realtimePort.dispose();
    await contactStore.dispose();
    await likes.dispose();
    await invitations.dispose();
    await authLocal.dispose();
  }
}

final class _FakeFriendsRepository implements FriendsRemoteRepository {
  Iterable<Profile> result = const [];
  Map<String, PersonListMeta> listMetaResult = const {};
  Object? error;
  int fetchCalls = 0;
  final pending = <Completer<Iterable<Profile>>>[];

  @override
  Future<Iterable<Profile>> fetch() async {
    fetchCalls++;
    if (pending.isNotEmpty) return pending.removeAt(0).future;
    final failure = error;
    if (failure is Exception) throw failure;
    if (failure is Error) throw failure;
    return result;
  }

  @override
  Future<Map<String, PersonListMeta>> fetchPeopleListMeta() async =>
      listMetaResult;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _FakePeopleContextRepository
    implements PeopleContextRepositoryPort {
  Map<String, FriendContext> contexts = {};

  @override
  Future<Map<String, FriendContext>> fetchFriendContextsBatch({
    required List<String> subjectIds,
  }) async => {
    for (final id in subjectIds) id: ?contexts[id],
  };

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _FakeInvitationRepository implements InvitationRepository {
  final _changes = StreamController<void>.broadcast();
  final accepted = <String>[];
  int pendingCount = 0;

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<InvitationsFetchResult> fetchMine({
    int pendingOffset = 0,
    int pendingLimit = 0,
    int acceptedOffset = 0,
    int acceptedLimit = 0,
  }) async => (
    pending: <InvitationEntity>[],
    accepted: <InvitationEntity>[],
    pendingCount: pendingCount,
  );

  @override
  Future<void> accept(String id) async => accepted.add(id);

  @override
  Future<void> dispose() => _changes.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _FakeLikeRepository implements LikeRemoteRepository {
  final _changes = StreamController<RepositoryEvent<Likable>>.broadcast();
  final amounts = <int>[];

  @override
  Stream<RepositoryEvent<Likable>> get changes => _changes.stream;

  void emit(Profile profile) => _changes.add(RepositoryEventUpdate(profile));

  @override
  Future<T> setLike<T extends Likable>(
    T entity, {
    required int amount,
    bool confirmTrustLoss = false,
  }) async {
    amounts.add(amount);
    return entity;
  }

  @override
  Future<void> dispose() => _changes.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _FakePresenceRepository implements PresenceRepository {
  Set<String> lastWatched = {};

  @override
  void watch(String sourceKey, Set<String> userIds) {
    lastWatched = {...userIds};
  }

  @override
  void unwatch(String sourceKey) => lastWatched = {};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
