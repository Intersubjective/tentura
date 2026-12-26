import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/auth/domain/port/auth_local_repository_port.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile_view/data/repository/profile_shared_beacons_repository.dart';
import 'package:tentura/features/profile_view/domain/use_case/profile_shared_beacons_case.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_shared_beacons_cubit.dart';
import 'package:tentura/features/profile_view/ui/widget/profile_shared_beacons_sliver.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_bus.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../../support/phone_surface.dart';
import '../../support/profile_screen_harness.dart' show LoadedOwnProfile;
import '../../support/profile_shared_requests_wire.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../contacts/contacts_case_test.dart' show StreamingAuthLocal;

const _viewerId = 'Uviewer000001';
const _otherAuthor = 'Uauthor000001';
const _incomingTitle = 'Починить дверь';
const _locale = Locale('ru');

void main() {
  final l10n = lookupL10n(_locale);
  for (final (label, title, description) in [
    (
      l10n.profileSharedBeaconsForwardedSection,
      sharedForwardedTitle,
      'Requests I forwarded to this person',
    ),
    (
      l10n.profileSharedBeaconsCoHelpOfferedSection,
      sharedTogetherTitle,
      'Requests we both offered to help on',
    ),
  ]) {
    testWidgets('See all makes the fourth of the $description reachable', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      await tester.runAsync(
        () => withRemoteWire(
          {},
          <WireSent>[],
          (remote) async {
            await _pumpProfilePreview(tester, remote);
            final header = find
                .ancestor(
                  of: find.textContaining(
                    RegExp('^${RegExp.escape(label)}\$', caseSensitive: false),
                    findRichText: true,
                  ),
                  matching: find.byType(Row),
                )
                .first;
            final seeAll = find.descendant(
              of: header,
              matching: find.text(l10n.profileSharedSeeAll),
            );
            final fourth = find.text(sharedTitleAt(title, 3));
            final incoming = find.text(_incomingTitle);
            expect(find.text(title), findsOneWidget);
            expect(fourth, findsNothing, reason: 'Only three in the preview');
            expect(incoming, findsNothing);
            await tester.ensureVisible(seeAll);
            await tester.pumpAndSettle();
            await tester.tap(seeAll);
            await tester.pumpAndSettle();

            // Allow either an expanded preview or a separate, lazily built
            // list. Bound the search so an absent title fails the assertion.
            for (
              var i = 0;
              i < 8 && fourth.hitTestable().evaluate().isEmpty;
              i++
            ) {
              await tester.dragFrom(
                const Offset(185, 555),
                const Offset(0, -235),
              );
              await tester.pumpAndSettle();
            }
            expect(tester.takeException(), isNull);
            expect(
              fourth.hitTestable(),
              findsOneWidget,
              reason: incoming.evaluate().isNotEmpty
                  ? 'See all shows a Request sent to me by this person instead'
                  : 'See all should show the Request omitted from the preview',
            );
            expect(incoming, findsNothing);
          },
          responseFor: _profileResponse,
        ),
      );
    });
  }
}

// Stub only the surrounding profile chrome. The preview, its navigation
// effect, route matching, and the destination (including its fetch) are real.
Future<void> _pumpProfilePreview(
  WidgetTester tester,
  RemoteApiService remote,
) async {
  final realtime = buildTestRealtimeSync();
  final repository = ProfileSharedBeaconsRepository(remote);
  final sharedCase = ProfileSharedBeaconsCase(repository, realtime.case_);
  final preview = ProfileSharedBeaconsCubit(
    meId: _viewerId,
    targetId: sharedTargetId,
    profileSharedBeaconsCase: sharedCase,
  );
  final viewer = LoadedOwnProfile(const Profile(id: _viewerId));
  final authLocal = StreamingAuthLocal(_viewerId);
  final beacons = BeaconRepository(remote, realtime.port);
  final router = RootRouter(
    Logger('Shared Requests'),
    _Auth(),
    _Settings(),
    PostJoinNavigationCubit(),
  );
  final effects = UiEffectBus();
  final screen = ScreenCubit(effects);
  final profilePage = ProfileViewRoute.page;
  ProfileViewRoute.page = PageInfo(
    ProfileViewRoute.name,
    builder: (_) => localScreenCubitScope(
      child: BlocProvider.value(
        value: preview,
        child: const Scaffold(
          body: CustomScrollView(slivers: [ProfileSharedBeaconsSliver()]),
        ),
      ),
    ),
  );
  final di = GetIt.I
    ..pushNewScope()
    ..registerSingleton<AppNavigator>(router)
    ..registerSingleton<BeaconRepository>(beacons)
    ..registerSingleton<AuthLocalRepositoryPort>(authLocal)
    ..registerSingleton<UiEffectPort>(effects)
    ..registerSingleton<ScreenCubit>(screen, dispose: (cubit) => cubit.close())
    ..registerSingleton<ProfileSharedBeaconsCase>(sharedCase)
    ..registerSingleton<ProfileSharedBeaconsRepository>(repository);
  addTearDown(() async {
    tester.binding.platformDispatcher.clearDefaultRouteNameTestValue();
    ProfileViewRoute.page = profilePage;
    router.dispose();
    await di.popScope();
    await preview.close();
    await viewer.close();
    await beacons.dispose();
    await authLocal.dispose();
    await realtime.port.dispose();
  });
  tester.binding.platformDispatcher.defaultRouteNameTestValue =
      '$kPathProfileView/$sharedTargetId';
  await tester.pumpWidget(
    MaterialApp.router(
      theme: TenturaTheme.light(),
      locale: _locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      builder: (_, child) => TenturaResponsiveScope(
        child: BlocProvider<ProfileCubit>.value(value: viewer, child: child),
      ),
      routerConfig: router.config(
        reevaluateListenable: router.reevaluateListenable,
      ),
    ),
  );
  if (preview.state.isLoading) {
    await preview.stream
        .firstWhere((state) => !state.isLoading)
        .timeout(const Duration(seconds: 10));
  }
  expect(preview.state.loadError, isNull);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Map<String, Object?> _request(String id, String title, String author) => {
  ...sharedRequestWireRow(id, title),
  'author': {
    '__typename': 'user',
    'id': author,
    'display_name': 'Саша',
    'description': '',
  },
};

Future<Map<String, dynamic>> _profileResponse(WireSent request) async {
  final correctPair =
      request.variables['meId'] == _viewerId &&
      request.variables['targetId'] == sharedTargetId;
  return {
    '__typename': 'query_root',
    ...switch (request.operationName) {
      'ProfileForwardedToUser' => {
        'beacon_forward_edge': [
          if (correctPair)
            for (var i = 0; i < 4; i++)
              {
                '__typename': 'beacon_forward_edge',
                'id': 'Fforward0000$i',
                'note': '',
                'recipient_rejected': false,
                'recipient_rejection_message': '',
                'created_at': '2026-06-30T12:00:00Z',
                'beacon': {
                  ..._request(
                    'Bforward0000$i',
                    sharedTitleAt(sharedForwardedTitle, i),
                    _otherAuthor,
                  ),
                  'help_offers': <Object>[],
                  'forward_edges': <Object>[],
                },
              },
        ],
      },
      'ProfileCoCommitted' => {
        'beacon': [
          if (correctPair)
            for (var i = 0; i < 4; i++)
              {
                ..._request(
                  'Btogether00$i',
                  sharedTitleAt(sharedTogetherTitle, i),
                  _otherAuthor,
                ),
                'help_offers': [
                  {
                    '__typename': 'beacon_help_offer',
                    'user_id': sharedTargetId,
                    'message': '',
                    'help_type': null,
                  },
                ],
              },
        ],
      },
      // A valid but unrelated result: authored by the person whose profile
      // is open and forwarded to the viewer, not one of their shared rows.
      'BeaconsInvolvedWithAuthor' => {
        'beacon': [
          if (request.variables['user_id'] == sharedTargetId &&
              request.variables['viewer_id'] == _viewerId &&
              request.variables['offset'] == 0)
            _request('Bincoming0001', _incomingTitle, sharedTargetId),
        ],
      },
      _ => throw StateError('Unexpected operation: ${request.operationName}'),
    },
  };
}

final class _Auth extends Fake implements AuthCubit {
  @override
  AuthState get state =>
      AuthState(updatedAt: DateTime(2026), currentAccountId: _viewerId);

  @override
  Stream<AuthState> get stream => const Stream.empty();
}

final class _Settings extends Fake implements SettingsCubit {
  @override
  SettingsState get state => const SettingsState(introEnabled: false);

  @override
  Stream<SettingsState> get stream => const Stream.empty();
}
