import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura/data/repository/presence_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/friend_context.dart';
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/likable.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/port/capability_repository_port.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/capability/ui/widget/network_person_card.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/friends/data/repository/friends_remote_repository.dart';
import 'package:tentura/features/friends/domain/use_case/friends_case.dart';
import 'package:tentura/features/friends/ui/bloc/friends_cubit.dart';
import 'package:tentura/features/friends/ui/screen/friends_screen.dart';
import 'package:tentura/features/friends/ui/widget/accepted_invite_list_tile.dart';
import 'package:tentura/features/friends/ui/widget/people_detail_hint.dart';
import 'package:tentura/features/friends/ui/widget/people_list_pane.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/like/data/repository/like_remote_repository.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile/ui/widget/profile_identity_header.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_shared_beacons_cubit.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_statements_cubit.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_view_cubit.dart';
import 'package:tentura/features/profile_view/ui/screen/profile_view_screen.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/auto_leading_with_fallback.dart';
import 'package:tentura_root/domain/enums.dart';

import '../../support/fake_block_case.dart';
import '../../support/mock_stack_router_scope.dart';
import '../../support/people_tags_widget_harness.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/root_title_expectations.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../auth/auth_test_helpers.dart';
import '../contacts/contacts_case_test.dart' show FakeContactsRepository;
import '../../support/profile_screen_harness.dart' show NoStatements;

const _anna = 'Uanna0000001';
const _boris = 'Uboris000001';
const _people = {_anna: 'Anna Keller', _boris: 'Boris Volkov'};
final _root = find.byType(FriendsScreen);
final _rootPane = _in(_root, find.byKey(TenturaListDetailLayout.listPaneKey));
final _rootList = _in(_rootPane, find.byType(PeopleListPane));
final _cards = find.byType(NetworkPersonCard);
final _tabs = find.byType(TenturaPrimaryTabBar);
final _search = find.byType(TenturaSearchField);
final _hint = find.byWidget(peopleDetailHint);

Finder _in(Finder parent, Finder child) =>
    find.descendant(of: parent, matching: child);
Finder _card(String id) => find.byWidgetPredicate(
  (widget) => widget is NetworkPersonCard && widget.profile.id == id,
  description: 'person card for $id',
);

void main() {
  for (final (language, dark, title, body) in [
    (
      'en',
      false,
      'Select a person',
      'Their profile and actions will appear here',
    ),
    (
      'en',
      true,
      'Select a person',
      'Their profile and actions will appear here',
    ),
    ('ru', false, 'Выберите человека', 'Здесь появятся профиль и действия'),
  ]) {
    testWidgets(
      'desktop People opens with remote friends in a 420 px list and a '
      'localized hint without loading a profile ($language, ${dark ? 'dark' : 'light'})',
      (tester) async {
        final observer = _ProfileCreations();
        final previous = Bloc.observer;
        Bloc.observer = observer;
        addTearDown(() => Bloc.observer = previous);
        await _withDesktop(tester, locale: Locale(language), dark: dark, (
          effects,
        ) async {
          expect(observer.count, 0);
          expect(effects.emitted.whereType<NavigatePush>(), isEmpty);
          expect(_cards, findsNWidgets(_people.length));
          for (final friend in _people.entries) {
            expect(
              _in(_card(friend.key), find.text(friend.value)).hitTestable(),
              findsOneWidget,
            );
          }
          expect(find.byType(TenturaListDetailLayout), findsOneWidget);
          expect(_rootPane, findsOneWidget);
          expect(
            tester.getSize(_rootPane).width,
            closeTo(
              TenturaSpacing.peopleListPaneWidth,
              tester.element(_rootPane).tt.tightGap,
            ),
          );
          expect(_rootList, findsOneWidget);
          expect(_in(_rootList, _cards), findsNWidgets(_people.length));
          expect(_hint, findsOneWidget);
          expect(_in(_hint, find.byType(Text)), findsNWidgets(2));
          for (final line in [title, body]) {
            final text = _in(_hint, find.text(line));
            expect(text.hitTestable(), findsOneWidget);
            expect(
              tester.getTopLeft(text).dx,
              greaterThan(tester.getTopRight(_rootPane).dx),
            );
          }
          expect(tester.takeException(), isNull);
        });
      },
    );
  }

  testWidgets(
    'the list places Add and More beside People, then tabs and inline search',
    (tester) async {
      await _withDesktop(tester, (effects) async {
        expect(_rootList, findsOneWidget);
        _expectHeader(tester, _rootList);
      });
    },
  );

  testWidgets('the tabs stay put when Invitations has no search', (
    tester,
  ) async {
    await _withDesktop(tester, (effects) async {
      final before = tester.getRect(_tabs);
      await _openInvitations(tester);
      expect(_search, findsNothing);
      expect(tester.getRect(_tabs), before);
    });
  });

  testWidgets(
    'inline name search filters trusted people without replacing the hint',
    (tester) async {
      await _withDesktop(tester, (effects) async {
        expect(_cards, findsNWidgets(2));
        final field = _in(_rootPane, _search);
        expect(field, findsOneWidget);
        await tester.enterText(field, 'kell');
        await _settle(tester);
        expect(_in(_rootPane, _cards), findsOneWidget);
        expect(_in(_rootPane, _card(_anna)).hitTestable(), findsOneWidget);
        expect(_card(_boris), findsNothing);
        expect(_hint, findsOneWidget);
      });
    },
  );

  testWidgets(
    'tapping a pending invitation keeps the hint without navigating',
    (tester) async {
      await _withDesktop(tester, (effects) async {
        await _openInvitations(tester);
        await tester.tap(find.text('Clara'));
        await _settle(tester);
        expect(effects.emitted, isEmpty);
        expect(_hint, findsOneWidget);
        expect(_in(_rootPane, find.text('Clara')), findsOneWidget);
      });
    },
  );

  testWidgets('an accepted invitation opens the invited profile from People', (
    tester,
  ) async {
    await _withDesktop(tester, (effects) async {
      await _openInvitations(tester);
      await tester.tap(find.byKey(const ValueKey('invites-segment-accepted')));
      await _settle(tester);
      final accepted = find.byType(AcceptedInviteListTile);
      expect(
        _in(accepted, find.textContaining('Boris Volkov')),
        findsOneWidget,
      );
      await tester.tap(accepted);
      await tester.pump();
      _expectProfilePath(effects, _boris);
    });
  });

  testWidgets(
    'tapping a trusted row in the desktop list requests that profile with People as the entry',
    (tester) async {
      await _withDesktop(tester, (effects) async {
        final row = _in(_root, _card(_anna));
        expect(row.hitTestable(), findsOneWidget);
        expect(effects.emitted.whereType<NavigatePush>(), isEmpty);
        await tester.tap(row);
        await tester.pump();
        _expectProfilePath(effects, _anna);
        // The recording port does not push a route. The source of this
        // navigation must be the desktop list alongside the unselected hint.
        expect(_in(_rootList, row), findsOneWidget);
        expect(_in(_root, _hint), findsOneWidget);
      });
    },
  );

  testWidgets(
    'opening a trusted profile keeps the People header and highlights only that person',
    (tester) async {
      await _withDesktop(tester, (effects) async {
        final list = await _select(tester, effects, _in(_root, _card(_boris)));
        expect(_in(list, _cards), findsNWidgets(2));
        for (final id in _people.keys) {
          final card = _in(list, _card(id));
          final selection = tester.element(card).tt.selection;
          final fill = find.byWidgetPredicate(
            (w) => w is Material && w.color == selection,
          );
          expect(_in(card, fill), id == _boris ? findsOneWidget : findsNothing);
        }
        _expectHeader(tester, list);
      });
    },
  );

  testWidgets(
    'opening a profile restores the scrolled Trusted list under the same storage key',
    (tester) async {
      await _withDesktop(tester, extraFriends: 24, (effects) async {
        final rootBody = _in(_root, find.byType(FriendsListBody));
        final scroll = verticalRootScroll(rootBody);
        final key = _listKey(tester, rootBody);
        expect(key, isA<PageStorageKey<Object>>());
        await tester.drag(scroll, const Offset(0, -600));
        await _settle(tester);
        final offset = tester.state<ScrollableState>(scroll).position.pixels;
        expect(offset, greaterThan(0));
        final list = await _select(
          tester,
          effects,
          _in(rootBody, _cards).hitTestable().at(2),
        );
        final selectedBody = _in(list, find.byType(FriendsListBody));
        expect(_listKey(tester, selectedBody), key);
        final restored = tester
            .state<ScrollableState>(verticalRootScroll(selectedBody))
            .position
            .pixels;
        expect(restored, closeTo(offset, 1));
      });
    },
  );

  testWidgets(
    'the People route scrolls independently and hides Back only beside the list',
    (tester) async {
      await _withDesktop(tester, extraFriends: 24, (effects) async {
        const profilePath = '$kPathProfileView/$_anna';
        const peopleEntry =
            '$profilePath?$kQueryProfileEntry=$kProfileEntryPeople';
        const requestPath = '$kPathBeaconView/Brequest00001';
        final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
        final router = RootStackRouter.build(
          routes: [
            // Only the source route's history matters here; its Request
            // content is not a dependency of the profile's navigation.
            NamedRouteDef(
              name: 'RequestSourceRoute',
              path: '$kPathBeaconView/:id',
              builder: (context, _) => Scaffold(
                body: TextButton(
                  onPressed: () =>
                      unawaited(context.router.pushPath<void>(profilePath)),
                  child: Text(_people[_anna]!),
                ),
              ),
            ),
            NamedRouteDef(
              name: 'PersonProfileRoute',
              path: '$kPathProfileView/:id',
              builder: (_, data) {
                final id = data.params.getString('id');
                return MultiBlocProvider(
                  providers: [
                    BlocProvider<ProfileViewCubit>(
                      create: (_) => GetIt.I<ProfileViewCubit>(param1: id),
                    ),
                    BlocProvider<ProfileStatementsCubit>(
                      create: (_) => NoStatements(),
                    ),
                    BlocProvider<ProfileSharedBeaconsCubit>.value(
                      value: _Shared(),
                    ),
                  ],
                  child: ProfileViewScreen(
                    id: id,
                    entry: data.queryParams.optString(kQueryProfileEntry),
                  ),
                );
              },
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          MaterialApp.router(
            theme: app.theme,
            locale: app.locale,
            localizationsDelegates: app.localizationsDelegates,
            supportedLocales: app.supportedLocales,
            builder: app.builder,
            routerConfig: router.config(
              deepLinkBuilder: (_) => const DeepLink.path(peopleEntry),
            ),
          ),
        );
        await _settle(tester);
        expect(tester.takeException(), isNull);
        final screen = find.byType(ProfileViewScreen);
        final list = _in(screen, find.byType(PeopleListPane));
        final bar = _in(screen, find.byType(TenturaTopBar));
        final leading = _in(bar, find.byType(AutoLeadingWithFallback));
        expect(list, findsOneWidget);
        expect(bar, findsOneWidget);
        final materialBack = _in(bar, find.byType(BackButtonIcon));
        final fallbackBack = _in(bar, find.byIcon(Icons.arrow_back));
        expect(materialBack, findsNothing, reason: 'People is already visible');
        expect(fallbackBack, findsNothing, reason: 'People is already visible');
        expect(leading, findsNothing, reason: 'People is already visible');
        final listScroll = verticalRootScroll(
          _in(list, find.byType(FriendsListBody)),
        );
        final detailViewport = find.ancestor(
          of: _in(screen, find.byType(ProfileIdentityHeader)),
          matching: find.byType(CustomScrollView),
        );
        final detailScroll = verticalRootScroll(detailViewport);
        ScrollPosition position(Finder scroll) =>
            tester.state<ScrollableState>(scroll).position;
        expect(position(detailScroll).pixels, 0);
        expect(position(listScroll).pixels, 0);
        await tester.drag(listScroll, const Offset(0, -300));
        await _settle(tester);
        expect(position(listScroll).pixels, greaterThan(250));
        expect(position(detailScroll).pixels, 0);

        tester.view.physicalSize = const Size(390, 844);
        await _settle(tester);
        expect(list, findsNothing);
        expect(fallbackBack.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);

        tester.view.physicalSize = const Size(1440, 900);
        unawaited(router.replacePath<void>(requestPath));
        await _settle(tester);
        final authorLink = find.widgetWithText(TextButton, _people[_anna]!);
        await tester.tap(authorLink);
        await _settle(tester);
        expect(screen, findsOneWidget);
        expect(list, findsNothing);
        expect(bar, findsOneWidget);
        expect(materialBack.hitTestable(), findsOneWidget);
        await tester.tap(materialBack);
        await _settle(tester);
        expect(authorLink.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    },
  );
}

Key? _listKey(WidgetTester tester, Finder body) =>
    tester.widget<ScrollView>(_in(body, find.bySubtype<ScrollView>())).key;

void _expectHeader(WidgetTester tester, Finder list) {
  final title = _in(list, find.byType(TenturaPageTitle));
  final label = _in(title, find.text('People'));
  final field = _in(list, _search);
  final tabs = _in(list, _tabs);
  expect(label.hitTestable(), findsOneWidget);
  expect(_in(list, find.byType(TenturaTopBar)), findsNothing);
  expect(
    _in(list, find.byKey(TestIds.key(TestIds.friendsPeopleSearch))),
    findsNothing,
  );
  expect(
    _in(list, find.widgetWithIcon(IconButton, Icons.search)),
    findsNothing,
  );
  for (final id in [TestIds.friendsAddPerson, TestIds.friendsMore]) {
    final action = _in(list, find.byKey(TestIds.key(id)));
    expect(action.hitTestable(), findsOneWidget);
    expect(
      tester.getCenter(action).dx,
      greaterThan(tester.getTopRight(label).dx),
    );
    expect(
      tester.getCenter(action).dy,
      inInclusiveRange(
        tester.getTopLeft(title).dy,
        tester.getBottomLeft(title).dy,
      ),
    );
  }
  expect(_in(field, find.byType(EditableText)).hitTestable(), findsOneWidget);
  expect(_in(tabs, find.text('Trusted')), findsOneWidget);
  expect(_in(tabs, find.text('Invitations')), findsOneWidget);
  expect(
    tester.getBottomLeft(title).dy,
    lessThanOrEqualTo(tester.getTopLeft(tabs).dy),
  );
  expect(
    tester.getBottomLeft(tabs).dy,
    lessThanOrEqualTo(tester.getTopLeft(field).dy),
  );
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 5),
  );
}

Future<void> _openInvitations(WidgetTester tester) async {
  await tester.tap(_in(_tabs, find.text('Invitations')));
  await _settle(tester);
  expect(find.text('Clara').hitTestable(), findsOneWidget);
}

Uri _expectProfilePath(FakeUiEffectPort effects, String id) {
  final pushes = effects.emitted.whereType<NavigatePush>();
  expect(pushes, hasLength(1));
  final uri = Uri.parse(pushes.single.path);
  expect(uri.path, '$kPathProfileView/$id');
  expect(uri.queryParameters[kQueryProfileEntry], kProfileEntryPeople);
  return uri;
}

// Follow the actual navigation effect onto a new route (and thus a different
// PageStorage bucket). Only the unrelated profile data sources are stubbed.
Future<Finder> _select(
  WidgetTester tester,
  FakeUiEffectPort effects,
  Finder row,
) async {
  final id = tester.widget<NetworkPersonCard>(row).profile.id;
  await tester.tap(row);
  await tester.pump();
  final uri = _expectProfilePath(effects, id);
  final navigator = Navigator.of(tester.element(_root));
  navigator.push<void>(
    MaterialPageRoute(
      builder: (_) => wrapWithMockStackRouter(
        MultiBlocProvider(
          providers: [
            BlocProvider<ProfileViewCubit>(
              create: (_) => GetIt.I<ProfileViewCubit>(param1: id),
            ),
            BlocProvider<ProfileStatementsCubit>(create: (_) => NoStatements()),
            BlocProvider<ProfileSharedBeaconsCubit>.value(value: _Shared()),
          ],
          child: ProfileViewScreen(
            id: uri.pathSegments.last,
            entry: uri.queryParameters[kQueryProfileEntry],
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
  expect(tester.takeException(), isNull);
  final profile = find.byType(ProfileViewScreen);
  expect(profile, findsOneWidget);
  final pane = _in(profile, find.byKey(TenturaListDetailLayout.listPaneKey));
  final list = _in(pane, find.byType(PeopleListPane));
  expect(list, findsOneWidget);
  return list;
}

Future<void> _withDesktop(
  WidgetTester tester,
  Future<void> Function(FakeUiEffectPort effects) scenario, {
  Locale locale = const Locale('en'),
  bool dark = false,
  int extraFriends = 0,
}) async {
  useTitleTestViewport(tester, const Size(1440, 900), 1);
  final sent = <WireSent>[];
  final logger = Logger.detached('DesktopPeople');
  await withRemoteWire(
    const {},
    sent,
    (remote) async {
      final auth = buildTestAuthCase(_SignedIn(), EmptyAuthRemote());
      final realtime = buildTestRealtimeSync();
      final effects = FakeUiEffectPort();
      final screen = ScreenCubit.local(effects);
      final invitations = InvitationRepository(remote);
      final presence = _Presence();
      final names = ContactNameStore();
      final contacts = ContactsCase(
        FakeContactsRepository(),
        auth,
        names,
        realtime.case_,
        env: const Env(),
        logger: logger,
      );
      final friendsCase = FriendsCase(
        _Capabilities(),
        invitations,
        _Likes(),
        FriendsRemoteRepository(remoteApiService: remote, log: logger),
        presence,
        contacts,
        auth,
        realtime.case_,
        FakeBlockCase(),
      );
      final friends = FriendsCubit(friendsCase, effects);
      GetIt.I.pushNewScope(
        init: (scope) => scope
          ..registerSingleton<AuthCase>(auth)
          ..registerSingleton<UiEffectPort>(effects)
          ..registerSingleton<InvitationRepository>(invitations)
          ..registerSingleton<FriendsCase>(friendsCase)
          ..registerSingleton<FriendsCubit>(friends)
          ..registerFactoryParam<ProfileViewCubit, String, void>(
            (id, _) => _Profile(friends.state.friends[id]!),
          ),
      );
      addTearDown(() async {
        await GetIt.I.popScope();
        await friends.close();
        await screen.close();
        await contacts.dispose();
        await names.dispose();
        await realtime.port.dispose();
      });
      registerEmptyPeopleTags();
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: dark ? TenturaTheme.dark() : TenturaTheme.light(),
            locale: locale,
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            builder: (_, child) => TenturaResponsiveScope(
              child: MultiBlocProvider(
                providers: [
                  BlocProvider<ScreenCubit>.value(value: screen),
                  BlocProvider<ProfileCubit>.value(value: _Viewer()),
                  BlocProvider(create: (_) => PresenceCubit(presence)),
                ],
                child: child!,
              ),
            ),
            home: const FriendsScreen(),
          ),
        );
        await _settle(tester);
        expect(tester.takeException(), isNull);
        expect(
          sent.map((request) => request.operationName),
          containsAll(['FriendsFetch', 'PeopleListMetaFetch']),
        );
        expect(friends.state.friends, hasLength(_people.length + extraFriends));
        await scenario(effects);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }
    },
    responseFor: (request) async => switch (request.operationName) {
      'FriendsFetch' => {
        'vote_user': [
          for (final entry in _people.entries) _friend(entry.key, entry.value),
          for (var i = 0; i < extraFriends; i++)
            _friend('Uextra${100000 + i}', 'Friend $i'),
        ],
      },
      'PeopleListMetaFetch' => {'peopleListMeta': <Object>[]},
      'InvitationTtl' => {'__typename': 'query_root', 'invitationTtlHours': 48},
      'InvitationsFetchByUserId' => {
        '__typename': 'query_root',
        'pending': [
          if (request.variables['pending_offset'] == 0 &&
              request.variables['pending_limit'] != 0)
            _invitation(accepted: false),
        ],
        'accepted': [
          if (request.variables['accepted_offset'] == 0 &&
              request.variables['accepted_limit'] != 0)
            _invitation(accepted: true),
        ],
        'pending_count': {
          '__typename': 'invitation_aggregate',
          'aggregate': {
            '__typename': 'invitation_aggregate_fields',
            'count': 1,
          },
        },
      },
      _ => throw StateError('Unexpected operation ${request.operationName}'),
    },
  );
}

Map<String, Object?> _friend(String id, String name) => {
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

Map<String, Object?> _invitation({required bool accepted}) {
  final now = DateTime.timestamp().toIso8601String();
  return {
    '__typename': 'invitation',
    'id': accepted ? 'Iabc123def451' : 'Iabc123def450',
    'beacon_id': null,
    'invited_id': accepted ? _boris : null,
    'phantom_id': null,
    'addressee_name': accepted ? null : 'Clara',
    'invite_origin': accepted ? 'existing_account' : null,
    'accepted_at': accepted ? now : null,
    'created_at': now,
    'updated_at': now,
    'invited': accepted
        ? {
            '__typename': 'user',
            'display_name': _people[_boris],
            'image_id': null,
          }
        : null,
    'beacon': null,
  };
}

class _SignedIn extends EmptyAuthLocal {
  @override
  Stream<String> currentAccountChanges() => Stream.value('Uviewer000001');
}

class _Viewer extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(
    profile: Profile(id: 'Uviewer000001', displayName: 'Viewer'),
  );

  @override
  Stream<ProfileState> get stream => const Stream.empty();
}

// Also catches direct construction, as on the production profile route.
class _ProfileCreations extends BlocObserver {
  int count = 0;

  @override
  void onCreate(BlocBase<dynamic> bloc) {
    super.onCreate(bloc);
    if (bloc is ProfileViewCubit) count++;
  }
}

class _Profile extends Cubit<ProfileViewState> implements ProfileViewCubit {
  _Profile(Profile person) : super(ProfileViewState(profile: person));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Shared extends Mock implements ProfileSharedBeaconsCubit {
  @override
  ProfileSharedBeaconsState get state => const ProfileSharedBeaconsState();

  @override
  Stream<ProfileSharedBeaconsState> get stream => const Stream.empty();
}

class _Presence extends Fake implements PresenceRepository {
  @override
  Stream<Map<String, UserPresenceStatus>> get presenceChanges =>
      const Stream.empty();

  @override
  void watch(String sourceKey, Set<String> userIds) {}

  @override
  void unwatch(String sourceKey) {}
}

class _Capabilities extends Fake implements CapabilityRepositoryPort {
  @override
  Future<Map<String, FriendContext>> fetchFriendContextsBatch({
    required List<String> subjectIds,
  }) async => const {};
}

class _Likes extends Fake implements LikeRemoteRepository {
  @override
  Stream<RepositoryEvent<Likable>> get changes => const Stream.empty();
}
