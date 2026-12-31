@Tags(['repo-files'])
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura/data/repository/presence_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/friend_context.dart';
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/invitation_entity.dart';
import 'package:tentura/domain/entity/likable.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/domain/port/people_context_repository_port.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/friends/data/repository/friends_remote_repository.dart';
import 'package:tentura/features/friends/domain/use_case/friends_case.dart';
import 'package:tentura/features/friends/ui/bloc/friends_cubit.dart';
import 'package:tentura/features/friends/ui/screen/friends_screen.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/like/data/repository/like_remote_repository.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/features/people_tags/domain/port/people_tags_repository_port.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/profile/ui/screen/profile_screen.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/enums.dart';

import '../profile/profile_people_test_fixture.dart';
import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/fake_block_case.dart';
import '../../support/fake_wake_up_port.dart';
import '../../support/people_section_expectations.dart';
import '../../support/people_tags_widget_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/root_title_expectations.dart';
import '../../support/search_field_expectations.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../auth/auth_test_helpers.dart';
import '../contacts/contacts_case_test.dart';

const _anna = Profile(id: 'u-anna', displayName: 'Anna Keller');
const _boris = Profile(id: 'u-boris', displayName: 'Boris Volkov');
const _ninaId = 'Unina0000001';
const _nina = 'Nina Ross';
const _trustedBorisId = 'Uboris000001';
const _lena = 'Lena Smit';
const _viewerId = 'Uviewer000001';
const _en = Locale('en');
const _ru = Locale('ru');
const _trustedFriends = FriendsState(
  friends: {'u-anna': _anna, 'u-boris': _boris},
  firstLoadDone: true,
);
const _alias = Profile(
  id: 'u-alias',
  displayName: 'QA-FX 1389 JuPU',
  contactName: 'QA-FX 1389 Mlink',
);

class _FakePresenceCubit implements PresenceCubit {
  @override
  Map<String, UserPresenceStatus> get state => const {};

  @override
  Stream<Map<String, UserPresenceStatus>> get stream => Stream.value(state);

  @override
  Future<void> close() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Finder get _searchField => find.byKey(const Key('friends.people_search.field'));

Finder get _searchToggle =>
    find.byKey(TestIds.key(TestIds.friendsPeopleSearch));

class _FakePeopleContextRepository extends Fake
    implements PeopleContextRepositoryPort {
  @override
  Future<Map<String, FriendContext>> fetchFriendContextsBatch({
    required List<String> subjectIds,
  }) async => const {};
}

class _FakeLikeRemoteRepository extends Fake implements LikeRemoteRepository {
  @override
  Stream<RepositoryEvent<Likable>> get changes => const Stream.empty();
}

class _FakeFriendsRemoteRepository extends Fake
    implements FriendsRemoteRepository {}

class _FakePresenceRepository extends Fake implements PresenceRepository {
  @override
  void watch(String sourceKey, Set<String> userIds) {}

  @override
  void unwatch(String sourceKey) {}
}

class _FakeInvitationRepository extends Fake implements InvitationRepository {
  @override
  Stream<void> get changes => const Stream<void>.empty();

  @override
  Future<InvitationsFetchResult> fetchMine({
    int pendingOffset = 0,
    int pendingLimit = 0,
    int acceptedOffset = 0,
    int acceptedLimit = 0,
  }) async => (
    pending: <InvitationEntity>[],
    accepted: <InvitationEntity>[],
    pendingCount: 0,
  );
}

class _SignedInAuthLocal extends EmptyAuthLocal {
  @override
  Stream<String> currentAccountChanges() => Stream.value(_viewerId);
}

class _LoadedFriendsCubit extends Fake implements FriendsCubit {
  _LoadedFriendsCubit(this._state);

  final FriendsState _state;

  @override
  FriendsState get state => _state;

  @override
  Stream<FriendsState> get stream => Stream.value(_state);

  @override
  Future<void> fetch({bool showLoading = true, bool showError = true}) async {}
}

class _MockProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(
    profile: Profile(id: _viewerId, displayName: 'Viewer'),
  );

  @override
  Stream<ProfileState> get stream => Stream.value(state);
}

void registerFriendsScreenDeps(
  FriendsState state,
  FriendsRemoteRepository? friendsRepository,
) {
  final authCase = buildTestAuthCase(_SignedInAuthLocal(), EmptyAuthRemote());
  final realtime = buildTestRealtimeSync();
  final invitations = _FakeInvitationRepository();
  final contactsCase = ContactsCase(
    FakeContactsRepository(),
    authCase,
    ContactNameStore(),
    realtime.case_,
    env: const Env(),
    logger: Logger('friends_people_search_test'),
  );
  final friendsCase = FriendsCase(
    _FakePeopleContextRepository(),
    invitations,
    _FakeLikeRemoteRepository(),
    friendsRepository ?? _FakeFriendsRemoteRepository(),
    _FakePresenceRepository(),
    contactsCase,
    authCase,
    realtime.case_,
    FakeBlockCase(),
  );
  final effects = FakeUiEffectPort();
  final cubit = friendsRepository == null
      ? _LoadedFriendsCubit(state)
      : FriendsCubit(friendsCase, effects);
  GetIt.I
    ..registerSingleton<FriendsCubit>(cubit)
    ..registerSingleton<AuthCase>(authCase)
    ..registerSingleton<InvitationRepository>(invitations)
    ..registerSingleton<FriendsCase>(friendsCase)
    ..registerSingleton<UiEffectPort>(effects);
  addTearDown(() async {
    if (friendsRepository != null) await cubit.close();
    await GetIt.I.reset();
    await contactsCase.dispose();
    await realtime.port.dispose();
  });
}

Future<void> _pumpFriendsScreen(
  WidgetTester tester, {
  Locale locale = _en,
  Size viewport = kPhoneSurface,
  FriendsState state = _trustedFriends,
  FriendsRemoteRepository? friendsRepository,
  Brightness brightness = Brightness.light,
  double textScale = 1,
}) async {
  registerFriendsScreenDeps(state, friendsRepository);
  final screenCubit = ScreenCubit.local(FakeUiEffectPort());
  addTearDown(screenCubit.close);
  useTitleTestViewport(tester, viewport, textScale);
  await tester.pumpWidget(
    MaterialApp(
      theme: switch (brightness) {
        Brightness.light => TenturaTheme.light(),
        Brightness.dark => TenturaTheme.dark(),
      },
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: MultiBlocProvider(
          providers: [
            BlocProvider<ScreenCubit>.value(value: screenCubit),
            BlocProvider<ProfileCubit>.value(value: _MockProfileCubit()),
            BlocProvider<PresenceCubit>.value(value: _FakePresenceCubit()),
          ],
          child: const FriendsScreen(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openSearchWithNoMatch(
  WidgetTester tester, {
  required bool inline,
}) async {
  await _openSearch(tester, inline: inline);
  await _commitQuery(tester, 'zzz');
  expect(find.text('Anna Keller'), findsNothing);
  expect(find.text('Boris Volkov'), findsNothing);
}

Future<void> _expectFullListAndEmptyQuery(
  WidgetTester tester, {
  required bool inline,
}) async {
  expect(_searchField, inline ? findsOneWidget : findsNothing);
  expect(find.text('Anna Keller'), findsOneWidget);
  expect(find.text('Boris Volkov'), findsOneWidget);
  await _openSearch(tester, inline: inline);
  expect(_searchController(tester).text, isEmpty);
  if (inline) return;
  await tester.tap(_searchToggle);
  await tester.pumpAndSettle();
}

Finder get _noMatch => find.byKey(
  const Key('friends.people_search.no_match'),
);

Finder _section(String label) => find.byWidgetPredicate(
  (widget) => widget is TenturaSectionHeader && widget.label == label,
  description: 'section header "$label"',
);

EditableText _searchInput(WidgetTester tester) =>
    tester.widget<EditableText>(searchEditable(_searchField));

TextEditingController _searchController(WidgetTester tester) =>
    _searchInput(tester).controller;

Future<void> _openSearch(WidgetTester tester, {bool inline = false}) async {
  if (inline) {
    expect(_searchToggle, findsNothing);
    expect(_searchField.hitTestable(), findsOneWidget);
  } else {
    await tester.tap(_searchToggle);
    await tester.pumpAndSettle();
  }
  expect(_searchField, findsOneWidget);
}

Future<void> _commitQuery(WidgetTester tester, String query) async {
  await tester.enterText(_searchField, query);
  await tester.pumpAndSettle();
}

Map<String, Object?> _trustedPersonWire(String id, String name) => {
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
    'scores': <Object>[],
    'user_presence': null,
    'user_availability': null,
  },
};

/// Feed the placeholder through the same HTTP/Ferry, repository and Field
/// store path that FriendsScreen's PhantomFieldBuilder uses in the app.
/// When provided, friends responses go through FriendsRemoteRepository,
/// FriendsCase and FriendsCubit instead of a preloaded friends state.
Future<void> _withPlaceholderSearch(
  WidgetTester tester,
  Future<void> Function(L10n l10n) exercise, {
  Locale locale = _en,
  Size viewport = kPhoneSurface,
  FriendsState state = _trustedFriends,
  Map<String, Map<String, dynamic>> friendsWire = const {},
  Brightness brightness = Brightness.light,
  double textScale = 1,
  bool openSearch = true,
}) async {
  final now = DateTime.utc(2026, 6);
  final sent = <WireSent>[];
  await withRemoteWire(
    {
      ...friendsWire,
      'ConstellationFieldFetch': constellationFieldWire(
        now: now,
        viewerId: _viewerId,
        phantoms: [
          constellationPhantomWire('Pplaceholder1', _lena, now: now),
        ],
      ),
    },
    sent,
    (remote) async {
      final field = ConstellationStoreFixture(
        ConstellationRepository(remote),
        accountId: _viewerId,
        now: () => now,
        wakeUp: FakeWakeUpPort(),
      );
      GetIt.I.registerSingleton<ConstellationFieldStoreCase>(field.store);
      registerEmptyPeopleTags();
      try {
        await _pumpFriendsScreen(
          tester,
          locale: locale,
          viewport: viewport,
          state: state,
          friendsRepository: friendsWire.isEmpty
              ? null
              : FriendsRemoteRepository(
                  remoteApiService: remote,
                  log: Logger('friends_people_search_test'),
                ),
          brightness: brightness,
          textScale: textScale,
        );
        expect(tester.takeException(), isNull);
        expect(
          sent.map((call) => call.operationName),
          containsAll(['ConstellationFieldFetch', ...friendsWire.keys]),
        );
        expect(
          field.store.current.field?.phantoms.map((p) => p.displayName),
          contains(_lena),
          reason: 'The wire response reached the Field store',
        );
        if (openSearch) {
          await _openSearch(tester, inline: viewport.width == 1440);
        }
        await exercise(lookupL10n(locale));
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }
    },
  );
}

void _expectOnlyLena(L10n l10n) {
  expect(find.text(_lena), findsOneWidget);
  expect(_section(l10n.peopleWithoutAccounts), findsOneWidget);
  expect(find.text(_anna.displayName), findsNothing);
  expect(find.text(_boris.displayName), findsNothing);
  expect(_noMatch, findsNothing);
}

class _UnreachablePeopleTags extends Fake implements PeopleTagsRepositoryPort {
  @override
  Future<List<PersonTag>> personTags() async =>
      throw const ConnectionUplinkException();

  @override
  Future<List<PersonTagMembers>> personTagMemberships() async => const [];
}

void main() {
  setUpAll(initializeDateFormatting);
  for (final inline in [false, true]) {
    testWidgets(
      'Profile navigation: Back first clears ${inline ? "permanent" : "compact"} search, then shows Profile',
      (tester) async {
        await withNestedPeople(tester, (router) async {
          await _openSearch(tester, inline: inline);
          await _commitQuery(tester, 'Anna');
          expect(_searchController(tester).text, 'Anna');
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.byType(FriendsScreen), findsOneWidget);
          if (inline) {
            expect(_searchController(tester).text, isEmpty);
          } else {
            expect(_searchField, findsNothing);
          }
          expect(router.activeHomeTabIndex, 4);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.byType(FriendsScreen), findsNothing);
          expect(
            find.descendant(
              of: find.byType(ProfileScreen),
              matching: find.text(wireProfileName),
            ),
            findsOneWidget,
          );
          expect(router.activeHomeTabIndex, 4);
        }, surface: inline ? const Size(1280, 800) : const Size(375, 667));
      },
    );
  }

  for (final (name, state, bars) in [
    (
      'a People list that did not load says so once, with no bar over Retry',
      const FriendsState(friends: {}, loadError: ConnectionUplinkException()),
      findsNothing,
    ),
    (
      'tags that did not load are reported over a loaded People list',
      _trustedFriends,
      findsOneWidget,
    ),
  ]) {
    testWidgets(name, (tester) async {
      final realtime = buildTestRealtimeSync();
      final tags = PeopleTagsCase(
        _UnreachablePeopleTags(),
        realtime.case_,
        env: const Env(),
        logger: Logger('friends_people_search_test'),
      );
      GetIt.I
        ..registerSingleton<Logger>(Logger('friends_people_search_test'))
        ..registerSingleton<PeopleTagsCase>(tags);
      addTearDown(() async {
        await tags.dispose();
        await realtime.port.dispose();
      });
      await _withPlaceholderSearch(
        tester,
        (l10n) async {
          expect(find.byType(SnackBar), bars);
          expect(
            find.text(l10n.screenLoadErrorNetworkTitle),
            state.hasError ? findsOneWidget : findsNothing,
          );
        },
        state: state,
        openSearch: false,
      );
    });
  }

  testWidgets(
    'a People list with only a wire-loaded placeholder is not empty',
    (
      tester,
    ) async {
      await _withPlaceholderSearch(
        tester,
        (l10n) async {
          expectPeopleSectionHeader(tester, l10n.peopleWithoutAccounts, 1);
          expectPeopleSectionCard(tester, [find.text(_lena)]);
          expect(find.byType(TenturaEmptyState), findsNothing);
          expect(tester.takeException(), isNull);
        },
        locale: _ru,
        textScale: 1.3,
        openSearch: false,
        friendsWire: const {
          'FriendsFetch': {'vote_user': <Object>[]},
          'PeopleListMetaFetch': {'peopleListMeta': <Object>[]},
        },
      );
    },
  );

  group('Friends people search', () {
    testWidgets('typing filters the list by display name', (tester) async {
      await _pumpFriendsScreen(tester);
      await _openSearch(tester);
      expect(find.text('Anna Keller'), findsOneWidget);
      expect(find.text('Boris Volkov'), findsOneWidget);

      await tester.enterText(_searchField, 'bor');
      await tester.pump();

      expect(find.text('Anna Keller'), findsNothing);
      expect(find.text('Boris Volkov'), findsOneWidget);
    });

    testWidgets('clear button empties the field and list', (tester) async {
      await _pumpFriendsScreen(tester);
      await _openSearch(tester);
      await tester.enterText(_searchField, 'anna');
      await tester.pump();
      expect(find.text('Boris Volkov'), findsNothing);

      final clear = find.byTooltip(lookupL10n(_en).capabilitySearchClear);
      expect(clear.hitTestable(), findsOneWidget);
      await tester.tap(clear);
      await tester.pump();
      expect(_searchController(tester).text, isEmpty);
      expect(find.text('Anna Keller'), findsOneWidget);
      expect(find.text('Boris Volkov'), findsOneWidget);
    });

    testWidgets('typed text survives a viewport resize', (tester) async {
      await _pumpFriendsScreen(tester);
      await _openSearch(tester);
      await tester.enterText(_searchField, 'keller');
      await tester.pump();
      expect(find.text('Boris Volkov'), findsNothing);

      const resized = Size(390, 844);
      tester.view.physicalSize = resized;
      await tester.pumpAndSettle();
      expect(MediaQuery.sizeOf(tester.element(_searchField)), resized);

      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        'keller',
      );
      expect(find.text('Anna Keller'), findsOneWidget);
      expect(find.text('Boris Volkov'), findsNothing);
    });

    testWidgets('system back closes the search field', (tester) async {
      await _pumpFriendsScreen(tester);
      await _openSearch(tester);
      await tester.enterText(_searchField, 'zzz');
      await tester.pump();
      expect(find.text('Anna Keller'), findsNothing);

      final handled = await tester.binding.handlePopRoute();
      await tester.pump();
      expect(handled, isTrue);
      expect(_searchField, findsNothing);
      expect(find.text('Anna Keller'), findsOneWidget);
      expect(find.text('Boris Volkov'), findsOneWidget);
    });

    testWidgets('escape closes the search field', (tester) async {
      await _pumpFriendsScreen(tester);
      await _openSearch(tester);
      await tester.enterText(_searchField, 'zzz');
      await tester.pump();
      expect(find.text('Boris Volkov'), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(_searchField, findsNothing);
      expect(find.text('Anna Keller'), findsOneWidget);
      expect(find.text('Boris Volkov'), findsOneWidget);
    });

    testWidgets('search field is focused when search opens', (tester) async {
      await _pumpFriendsScreen(tester);
      await _openSearch(tester);
      expect(_searchField, findsOneWidget);
      final editable = tester.widget<EditableText>(
        searchEditable(_searchField),
      );
      expect(editable.focusNode.hasFocus, isTrue);
    });

    testWidgets('typing account display name finds aliased contact', (
      tester,
    ) async {
      await _pumpFriendsScreen(
        tester,
        state: const FriendsState(
          friends: {'u-alias': _alias},
          firstLoadDone: true,
        ),
      );
      await _openSearch(tester);

      final title = find.text('QA-FX 1389 Mlink · QA-FX 1389 JuPU');
      expect(title, findsOneWidget);

      await tester.enterText(_searchField, 'jupu');
      await tester.pump();

      expect(title, findsOneWidget);
    });

    testWidgets('no match copy at 375×667 ru', (tester) async {
      final ru = lookupL10n(const Locale('ru'));
      await _pumpFriendsScreen(tester, locale: _ru);
      await _openSearch(tester);
      await tester.enterText(_searchField, 'zzz');
      await tester.pump();

      expect(find.text(ru.friendsPeopleSearchNoMatch), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('filters at desktop width', (tester) async {
      await _pumpFriendsScreen(tester, viewport: const Size(1024, 800));
      await _openSearch(tester, inline: true);
      await tester.enterText(_searchField, 'anna');
      await tester.pump();
      expect(find.text('Boris Volkov'), findsNothing);
      expect(find.text('Anna Keller'), findsOneWidget);
    });
  });

  group('People search title and results', () {
    for (final closeWith in ['Escape', 'the search toggle', 'Back']) {
      testWidgets('the compact title returns after $closeWith', (tester) async {
        final l10n = lookupL10n(_en);
        await _pumpFriendsScreen(tester);
        final title = find.byType(TenturaPageTitle);
        final tabs = find.byType(TenturaPrimaryTabBar);
        expect(title, findsOneWidget);
        expect(
          find.descendant(of: title, matching: find.text(l10n.network)),
          findsOneWidget,
        );

        await _openSearch(tester);
        expect(title, findsNothing);
        final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
        expect(
          titleIn(find.byWidget(scaffold.body!), l10n.network),
          findsNothing,
        );
        expect(find.byType(TenturaSearchField), findsOneWidget);
        expect(find.byType(SearchBar), findsNothing);
        expect(tabs, findsOneWidget);
        expectPeopleVerticalOrder(tester, [_searchField, tabs]);
        for (final label in [l10n.friendsTitle, l10n.invitationScreenTitle]) {
          expect(titleIn(tabs, label).hitTestable(), findsOneWidget);
        }

        await _commitQuery(tester, 'anna');
        expect(find.text(_anna.displayName), findsOneWidget);
        expect(find.text(_boris.displayName), findsNothing);
        switch (closeWith) {
          case 'Escape':
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          case 'the search toggle':
            await tester.tap(_searchToggle);
          case 'Back':
            final backLabel = MaterialLocalizations.of(
              tester.element(_searchField),
            ).backButtonTooltip;
            final back = find.byTooltip(backLabel).hitTestable();
            expect(back, findsOneWidget);
            await tester.tap(back);
        }
        await tester.pumpAndSettle();
        expect(title, findsOneWidget);
        expect(_searchField, findsNothing);
        expect(find.text(_anna.displayName), findsOneWidget);
        expect(find.text(_boris.displayName), findsOneWidget);
        await _openSearch(tester);
        expect(_searchController(tester).text, isEmpty);
      });
    }

    testWidgets('query matching only a placeholder ignores name case', (
      tester,
    ) async {
      await _withPlaceholderSearch(tester, (l10n) async {
        await _commitQuery(tester, 'LENA');
        _expectOnlyLena(l10n);
      });
    });

    testWidgets('a section disappears when its last match is filtered out', (
      tester,
    ) async {
      await _withPlaceholderSearch(tester, (l10n) async {
        await _commitQuery(tester, 'LENA');
        final placeholderSection = _section(l10n.peopleWithoutAccounts);
        expect(placeholderSection, findsOneWidget);
        expect(find.text(_lena), findsOneWidget);

        await _commitQuery(tester, 'anna');
        expect(find.text(_anna.displayName), findsOneWidget);
        expect(find.text(_boris.displayName), findsNothing);
        expect(placeholderSection, findsNothing);
        expect(find.text(_lena), findsNothing);
        expect(_noMatch, findsNothing);
      });
    });

    for (final (locale, clearLabel) in [
      (_en, 'Clear search'),
      (_ru, 'Очистить поиск'),
    ]) {
      testWidgets('no match shows Clear search (${locale.languageCode})', (
        tester,
      ) async {
        await _withPlaceholderSearch(tester, locale: locale, (l10n) async {
          final anna = find.text(_anna.displayName);
          final boris = find.text(_boris.displayName);
          final lena = find.text(_lena);
          final placeholderSection = _section(l10n.peopleWithoutAccounts);
          final copy = find.text(l10n.friendsPeopleSearchNoMatch);
          final clear = find.text(clearLabel);
          await _commitQuery(tester, 'zzz');
          expect(_searchController(tester).text, 'zzz');
          expect(_noMatch, findsOneWidget);
          expect(copy, findsOneWidget);
          for (final result in [anna, boris, lena, placeholderSection]) {
            expect(result, findsNothing);
          }
          expect(_searchInput(tester).focusNode.hasFocus, isTrue);
          expect(clear.hitTestable(), findsOneWidget);
          await tester.tap(clear);
          await tester.pumpAndSettle();
          expect(_searchField, findsOneWidget);
          expect(_searchController(tester).text, isEmpty);
          expect(
            _searchInput(tester).focusNode.hasFocus,
            isTrue,
            reason: 'Clear search leaves the field ready for the next query',
          );
          expect(_noMatch, findsNothing);
          expect(copy, findsNothing);
          expect(clear, findsNothing);
          for (final result in [anna, boris, lena, placeholderSection]) {
            expect(result, findsOneWidget);
          }
        });
      });
    }

    testWidgets(
      '#1646: Invitations tab hides search and People tab keeps the filter',
      (tester) async {
        final l10n = lookupL10n(_en);
        await _pumpFriendsScreen(tester);
        await _openSearch(tester);
        await _commitQuery(tester, 'anna');
        final tabs = find.byType(TenturaPrimaryTabBar);
        await tester.tap(
          find.descendant(
            of: tabs,
            matching: find.text(l10n.invitationScreenTitle),
          ),
        );
        await tester.pumpAndSettle();
        expect(_searchField, findsNothing);
        await tester.tap(
          find.descendant(of: tabs, matching: find.text(l10n.friendsTitle)),
        );
        await tester.pumpAndSettle();
        expect(_searchController(tester).text, 'anna');
        expect(find.text(_anna.displayName), findsOneWidget);
        expect(find.text(_boris.displayName), findsNothing);
      },
    );

    testWidgets('only committed IME text filters people', (tester) async {
      // "Keller" also matches "le" in substring search; choose an account
      // name that does not match so the committed query isolates Lena.
      const anna = Profile(id: 'u-anna', displayName: 'Anna Novak');
      await _withPlaceholderSearch(
        tester,
        viewport: const Size(390, 844),
        state: const FriendsState(
          friends: {'u-anna': anna, 'u-boris': _boris},
          firstLoadDone: true,
        ),
        (l10n) async {
          final annaRow = find.text(anna.displayName);
          final borisRow = find.text(_boris.displayName);
          final lenaRow = find.text(_lena);
          final unfilteredRows = [annaRow, borisRow, lenaRow];
          for (final row in unfilteredRows) {
            expect(row, findsOneWidget);
          }
          await tester.showKeyboard(_searchField);
          const draft = TextEditingValue(
            text: 'le',
            selection: TextSelection.collapsed(offset: 2),
            composing: TextRange(start: 0, end: 2),
          );
          tester.testTextInput.updateEditingValue(draft);
          await tester.pumpAndSettle();
          expect(_searchController(tester).value, draft);
          for (final row in unfilteredRows) {
            expect(row, findsOneWidget);
          }
          expect(_noMatch, findsNothing);

          tester.testTextInput.updateEditingValue(
            draft.copyWith(composing: TextRange.empty),
          );
          await tester.pumpAndSettle();
          expect(_searchController(tester).text, 'le');
          expect(_searchController(tester).value.composing.isCollapsed, isTrue);
          expect(annaRow, findsNothing);
          expect(borisRow, findsNothing);
          expect(lenaRow, findsOneWidget);
          expect(_section(l10n.peopleWithoutAccounts), findsOneWidget);
          expect(_noMatch, findsNothing);
        },
      );
    });

    testWidgets('committed queries filter New, Trusted and placeholders', (
      tester,
    ) async {
      await _withPlaceholderSearch(
        tester,
        viewport: const Size(390, 844),
        friendsWire: {
          'FriendsFetch': {
            'vote_user': [
              _trustedPersonWire(_ninaId, _nina),
              _trustedPersonWire(_trustedBorisId, _boris.displayName),
            ],
          },
          'PeopleListMetaFetch': {
            'peopleListMeta': [
              {
                '__typename': 'v2_PersonListMeta',
                'id': _ninaId,
                'newSince': '2026-05-31T12:00:00Z',
                'newReason': 'invite',
                'lastInteractionAt': null,
              },
            ],
          },
        },
        (l10n) async {
          final cases = [
            ('nina', l10n.friendsPeopleSectionNew, _nina),
            ('bor', l10n.friendsPeopleSectionTrusted, _boris.displayName),
            ('lena', l10n.peopleWithoutAccounts, _lena),
          ];
          // Verify that the wire-loaded rows landed in all three groups
          // before proving that committing a query hides unmatched groups.
          for (final (_, label, name) in cases) {
            expect(_section(label), findsOneWidget);
            expect(find.text(name), findsOneWidget);
          }
          for (final (query, expectedSection, expectedName) in cases) {
            await _commitQuery(tester, query);
            for (final (_, label, name) in cases) {
              expect(
                _section(label),
                label == expectedSection ? findsOneWidget : findsNothing,
              );
              expect(
                find.text(name),
                name == expectedName ? findsOneWidget : findsNothing,
              );
            }
            expect(_noMatch, findsNothing);
          }
        },
      );
    });

    for (final (viewport, locale, scale, brightness) in [
      (kPhoneSurface, _ru, 1.3, Brightness.light),
      for (final viewport in [const Size(390, 844), const Size(1440, 900)])
        for (final brightness in Brightness.values)
          (viewport, _en, 1.0, brightness),
    ]) {
      final label =
          '${viewport.width.toInt()}×${viewport.height.toInt()}, '
          '${locale.languageCode}, ${brightness.name}, $scale× text';
      testWidgets('match and no match fit without overflow ($label)', (
        tester,
      ) async {
        await _withPlaceholderSearch(
          tester,
          viewport: viewport,
          locale: locale,
          brightness: brightness,
          textScale: scale,
          (l10n) async {
            await _commitQuery(tester, 'lena');
            expect(tester.takeException(), isNull);
            final placeholderWasVisible = find
                .text(_lena)
                .hitTestable()
                .evaluate()
                .isNotEmpty;
            await _commitQuery(tester, 'zzz');
            expect(tester.takeException(), isNull);
            expect(
              find.text(l10n.friendsPeopleSearchNoMatch).hitTestable(),
              findsOneWidget,
            );
            expect(
              placeholderWasVisible,
              isTrue,
              reason: 'The placeholder match must actually render',
            );
          },
        );
      });
    }
  });

  group('FriendsScreen resets people search', () {
    for (final locale in [const Locale('ru'), const Locale('en')]) {
      for (final width in [kPhoneSurface.width, 1024.0]) {
        final inline = width == 1024;
        final label = '${locale.languageCode}, ${width.toInt()}×800';

        testWidgets('escape restores full list ($label)', (tester) async {
          await _pumpFriendsScreen(
            tester,
            locale: locale,
            viewport: width == kPhoneSurface.width
                ? kPhoneSurface
                : Size(width, 800),
          );
          await _openSearchWithNoMatch(tester, inline: inline);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pump();
          await _expectFullListAndEmptyQuery(tester, inline: inline);
        });

        testWidgets('browser back restores full list ($label)', (tester) async {
          await _pumpFriendsScreen(
            tester,
            locale: locale,
            viewport: width == kPhoneSurface.width
                ? kPhoneSurface
                : Size(width, 800),
          );
          await _openSearchWithNoMatch(tester, inline: inline);
          final handled = await tester.binding.handlePopRoute();
          expect(handled, isTrue);
          await tester.pump();
          await _expectFullListAndEmptyQuery(tester, inline: inline);
        });

        final control = inline ? 'clear button' : 'search toggle';
        testWidgets('$control restores full list ($label)', (
          tester,
        ) async {
          await _pumpFriendsScreen(
            tester,
            locale: locale,
            viewport: width == kPhoneSurface.width
                ? kPhoneSurface
                : Size(width, 800),
          );
          await _openSearchWithNoMatch(tester, inline: inline);
          await tester.tap(
            inline
                ? find.byTooltip(lookupL10n(locale).capabilitySearchClear)
                : _searchToggle,
          );
          await tester.pumpAndSettle();
          await _expectFullListAndEmptyQuery(tester, inline: inline);
        });
      }
    }
  });
}
