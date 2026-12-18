@TestOn('vm')
library;

import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/port/attention_account_port.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_selection_layers.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_text_view.dart';
import 'package:tentura/features/graph/ui/bloc/graph_person_context_cubit.dart';
import 'package:tentura/features/home/domain/entity/post_join_destination.dart';
import 'package:tentura/features/home/domain/port/home_orientation_preferences_port.dart';
import 'package:tentura/features/home/domain/port/post_join_beacon_handoff_port.dart';
import 'package:tentura/features/home/ui/bloc/home_activation_cubit.dart';
import 'package:tentura/features/home/ui/bloc/home_attention_cubit.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/features/home/ui/widget/home_rail_layout.dart';
import 'package:tentura/features/inbox/ui/bloc/inbox_operational_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../../../support/constellation_composer_screen_harness.dart';
import '../../../../support/constellation_field_wire_fixture.dart';
import '../../../../support/constellation_store_fixture.dart';
import '../../../../support/fake_app_navigator.dart';
import '../../../../support/phone_surface.dart';
import '../../../../support/remote_wire_harness.dart';
import '../../../my_work/my_work_test_support.dart';

class _Accounts implements AttentionAccountPort {
  @override
  Stream<String> get currentAccountChanges => const Stream.empty();
}

class _SignedOutAuth extends Fake implements AuthCubit {
  @override
  AuthState get state => AuthState(updatedAt: DateTime.utc(2026));

  @override
  Stream<AuthState> get stream => const Stream.empty();
}

class _OrientationPreferences extends Fake
    implements HomeOrientationPreferencesPort {}

class _NoInviteHandoff implements PostJoinBeaconHandoffPort {
  @override
  PostJoinDestination? readAndClear() => null;
}

const _amy = 'Uamy000000001';
const _bob = 'Ubob000000001';
final _nav = find.byType(HomeBottomNavigationBar);
const _peoplePage = 'People tab content';

Future<ConstellationCubit> _load(WidgetTester tester) async {
  const viewerId = 'Uviewer000001';
  late ConstellationCubit field;
  final sent = <WireSent>[];
  await tester.runAsync(
    () => withRemoteWire(
      {
        'ConstellationFieldFetch': constellationFieldWire(
          now: DateTime.now().toUtc(),
          viewerId: viewerId,
          phantoms: const [],
          contacts: const {_amy: 'Анна', _bob: 'Борис'},
        ),
      },
      sent,
      (remote) async {
        final store = ConstellationStoreFixture(
          ConstellationRepository(remote),
          accountId: viewerId,
        );
        field = store.createCubit(
          viewer: const Profile(id: viewerId, displayName: 'Я'),
        );
        await store.ready();
        await field.load().timeout(const Duration(seconds: 15));
      },
    ),
  );
  expect(sent.map((r) => r.operationName), contains('ConstellationFieldFetch'));
  expect(
    field.state.field!.peers.map((p) => p.id),
    containsAll([_amy, _bob]),
  );
  return field;
}

// Real Home and Field; other tab pages are stubs.
class _HomeRouter extends RootStackRouter {
  _HomeRouter(this.field);

  final ConstellationCubit field;

  Widget _fieldPage() => MultiBlocProvider(
    providers: [
      BlocProvider.value(value: field),
      BlocProvider(create: (_) => ConstellationSelectionCubit()),
      BlocProvider<GraphPersonContextCubit>(
        create: (_) => ComposerHarnessContextCubit(),
      ),
    ],
    child: const ConstellationScreen(),
  );

  @override
  List<AutoRoute> get routes => [
    AutoRoute(
      path: '/',
      page: HomeRoute.page,
      children: [
        for (final spec in HomeTabSpec.all)
          AutoRoute(
            path: spec.tab.name,
            page: spec.shell.page,
            initial: spec.tab == HomeTab.work,
            children: [
              AutoRoute(
                path: '',
                initial: true,
                page: PageInfo(
                  spec.rootRoute().routeName,
                  builder: (_) => switch (spec.tab) {
                    HomeTab.constellation => _fieldPage(),
                    HomeTab.network => const Scaffold(body: Text(_peoplePage)),
                    _ => const Scaffold(),
                  },
                ),
              ),
            ],
          ),
      ],
    ),
  ];
}

Future<void> _pumpHomeOnField(WidgetTester tester) async {
  await usePhoneSurface(tester);
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = kPhoneSurface;
  addTearDown(tester.view.reset);
  final field = await _load(tester);
  registerFakeAppNavigator();
  final attention = HomeAttentionCubit(
    buildStubAttentionCase(),
    _Accounts(),
    Logger('home-field-test'),
  );
  final postJoin = PostJoinNavigationCubit();
  final router = _HomeRouter(field);
  final screen = ScreenCubit.local();
  final activation = HomeActivationCubit(_OrientationPreferences());
  final inbox = InboxOperationalCubit();
  final reselect = HomeTabReselectCubit();
  GetIt.I
    ..registerSingleton<AuthCubit>(_SignedOutAuth())
    ..registerSingleton<ScreenCubit>(screen, dispose: (cubit) => cubit.close())
    ..registerSingleton<HomeTabReselectCubit>(
      reselect,
      dispose: (cubit) => cubit.close(),
    )
    ..registerSingleton<InboxOperationalCubit>(
      inbox,
      dispose: (cubit) => cubit.close(),
    )
    ..registerSingleton<HomeActivationCubit>(
      activation,
      dispose: (cubit) => cubit.close(),
    )
    ..registerSingleton<HomeAttentionCubit>(
      attention,
      dispose: (cubit) => cubit.close(),
    )
    ..registerSingleton<PostJoinNavigationCubit>(postJoin)
    ..registerSingleton<PostJoinBeaconHandoffPort>(_NoInviteHandoff());
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    router.dispose();
    await GetIt.I.reset();
  });
  await tester.pumpWidget(
    MaterialApp.router(
      theme: TenturaTheme.light(),
      locale: const Locale('ru'),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      builder: (_, child) => TenturaResponsiveScope(child: child!),
      routerConfig: router.config(
        deepLinkBuilder: (_) => DeepLink([
          HomeRoute(
            children: [
              constellationTabShell(children: [const ConstellationRoute()]),
            ],
          ),
        ]),
      ),
    ),
  );
  await tester.pumpAndSettle();
  field.dismissFieldHoldHint();
  await tester.pumpAndSettle();
  expect(
    MediaQuery.sizeOf(tester.element(find.byType(ConstellationBody))),
    kPhoneSurface,
  );
}

Finder _inHomeBottomSlot(WidgetTester tester, Finder control) {
  final layout = tester.widget<HomeRailLayout>(find.byType(HomeRailLayout));
  final bar = layout.bottomBar;
  if (bar == null) return find.byWidgetPredicate((_) => false);
  return find.descendant(
    of: find.byWidget(bar, skipOffstage: false),
    matching: control,
    matchRoot: true,
  );
}

void main() {
  testWidgets(
    'switching Field to List clears the map selection and shows Home tabs',
    (tester) async {
      await _pumpHomeOnField(tester);
      final field = find.byType(ConstellationScreen);
      final list = find.byType(ConstellationTextView);
      final fieldContext = tester.element(field);
      final l10n = L10n.of(fieldContext)!;
      final selection = fieldContext.read<ConstellationSelectionCubit>();
      expect(_nav, findsOneWidget);
      expect(list, findsNothing);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      try {
        for (final id in [_amy, _bob]) {
          await tester.tap(
            find.byKey(TestIds.key(TestIds.graphNode(id))),
            kind: PointerDeviceKind.mouse,
          );
          await tester.pumpAndSettle();
        }
      } finally {
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      }
      final selectionCount = find.text(l10n.constellationSelectionCount(2));
      final arrange = find.byTooltip(l10n.constellationArrangeSector);
      expect(selectionCount, findsOneWidget);
      expect(arrange.hitTestable(), findsOneWidget);
      final selectedIds = selection.state.targets.map((target) => target.id);
      expect(selectedIds, unorderedEquals([_amy, _bob]));

      await tester.tap(
        find.descendant(
          of: field,
          matching: find.byIcon(Icons.view_list_outlined),
        ),
      );
      await tester.pumpAndSettle();

      expect(list, findsOneWidget);
      final selectedInList = selection.state.targets
          .map((target) => target.id)
          .toList();
      expect(
        _inHomeBottomSlot(
          tester,
          find.byType(ConstellationSelectionBar, skipOffstage: false),
        ),
        findsNothing,
        reason: 'List must not leave the map group bar in the Home slot',
      );
      expect(
        _inHomeBottomSlot(
          tester,
          find.byTooltip(l10n.constellationArrangeSector, skipOffstage: false),
        ),
        findsNothing,
      );
      expect(
        _inHomeBottomSlot(tester, _nav),
        findsOneWidget,
        reason: 'List restores Home navigation in the bottom slot',
      );
      expect(selectionCount, findsNothing);
      expect(arrange, findsNothing, reason: 'group actions belong to the map');
      final people = find.descendant(
        of: _nav,
        matching: find.text(l10n.network),
      );
      expect(people.hitTestable(), findsOneWidget);
      await tester.tap(people);
      await tester.pumpAndSettle();
      expect(find.text(_peoplePage), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(
        selectedInList,
        isEmpty,
        reason: 'Switching to List ends the active map group selection',
      );
    },
  );
}
