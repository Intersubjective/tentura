import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logging/logging.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/beacon_view/ui/screen/beacon_view_screen.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/invitation/ui/bloc/accept_invite_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_bus.dart';
import 'package:tentura/ui/effect/ui_effect_handler.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../../data/service/_session_account_test_harness.dart';
import '../../support/people_tags_widget_harness.dart';
import '../../support/phone_surface.dart';
import '../beacon_view/beacon_view_screen_harness.dart';

const _code = 'I806d29daebbe';
const _unusedCode = 'I806d29daebbf';
const _request = 'B000000000042';
const _unrelated = 'B000000000043';
const _recipient = 'U000000000001';
const _bystander = 'U000000000002';
const _inviter = 'U000000000003';
const _titles = {_request: 'Fix the bike', _unrelated: 'Paint the fence'};
const _homeLabel = 'Home';

typedef _Screen = ({
  String location,
  String routeName,
  bool home,
  bool request,
  bool title,
  bool titleInRequest,
  bool notice,
  bool closedDialog,
  bool closedRequestTitle,
});

void main() {
  for (final (locale, invalidNotice) in [
    (const Locale('en'), 'This invite is no longer valid.'),
    (const Locale('ru'), 'Это приглашение больше недействительно.'),
  ]) {
    testWidgets(
      'closed Request dialog on available and used links (${locale.languageCode})',
      (tester) async {
        if (locale.languageCode == 'ru') {
          await usePhoneSurface(tester);
          tester.view
            ..physicalSize = kPhoneSurface
            ..devicePixelRatio = 1;
          addTearDown(tester.view.reset);
        }
        registerEmptyPeopleTags();

        final outcomes = <String, (bool, bool, bool, bool)>{};
        for (final (code, codeStatus, viewer, suggestedAction) in [
          (_unusedCode, 'available', _bystander, 'accept-as-existing'),
          (_code, 'consumed', _recipient, 'consumed'),
        ]) {
          final screen = await _openLink(
            tester,
            viewer,
            _request,
            locale,
            invalidNotice,
            code: code,
            previewBody: {
              'codeStatus': codeStatus,
              'callerStatus': 'existing-user',
              'suggestedAction': suggestedAction,
              'inviter': {
                'id': _inviter,
                'displayName': 'Morgan',
                'image': null,
              },
              'phantomInvite': true,
              'beacon': {
                'id': _request,
                'kind': 'request',
                'title': _titles[_request],
                'lapsed': true,
              },
            },
          );
          outcomes[codeStatus] = (
            screen.closedDialog,
            screen.closedRequestTitle,
            screen.notice,
            screen.routeName == BeaconViewRoute.name || screen.request,
          );
        }
        expect(
          outcomes,
          {
            'available': (true, true, false, false),
            'consumed': (true, true, false, false),
          },
          reason:
              'Each link should show the closed Request and its title '
              'without an invalid-invite snackbar or Request detail screen',
        );
      },
    );

    testWidgets(
      'used Request link opens the recipient’s Request and sends denied viewers home '
      '(${locale.languageCode})',
      (tester) async {
        if (locale.languageCode == 'ru') {
          await usePhoneSurface(tester);
          tester.view
            ..physicalSize = kPhoneSurface
            ..devicePixelRatio = 1;
          addTearDown(tester.view.reset);
        }
        registerEmptyPeopleTags();

        for (final (viewer, request, deniedViewer) in [
          (_bystander, _request, 'a signed-in bystander'),
          (
            _recipient,
            _unrelated,
            'the recipient with an unrelated Request ID',
          ),
        ]) {
          final denied = await _openLink(
            tester,
            viewer,
            request,
            locale,
            invalidNotice,
          );
          expect(
            denied.routeName,
            HomeRoute.name,
            reason: 'Opening the link as $deniedViewer returns to app home',
          );
          expect(
            Uri.parse(denied.location).path,
            anyOf(kPathHome, startsWith('$kPathHome/')),
          );
          expect(denied.home, isTrue);
          expect(
            denied.notice,
            isTrue,
            reason: 'App home displays "$invalidNotice" for $deniedViewer',
          );
          expect(denied.request, isFalse);
          expect(denied.title, isFalse);
        }

        final opened = [
          await _openLink(tester, _recipient, _request, locale, invalidNotice),
          await _openLink(tester, _recipient, _request, locale, invalidNotice),
        ];
        expect(
          opened.map((screen) => Uri.parse(screen.location).path),
          List.filled(2, '$kPathBeaconView/$_request'),
          reason: 'Both openings should end on the delivered Request',
        );
        for (final screen in opened) {
          expect(screen.routeName, BeaconViewRoute.name);
          expect(screen.request, isTrue);
          expect(screen.titleInRequest, isTrue);
          expect(screen.home, isFalse);
          expect(screen.notice, isFalse);
        }
      },
    );
  }
}

Future<_Screen> _openLink(
  WidgetTester tester,
  String viewer,
  String requestId,
  Locale locale,
  String invalidNotice, {
  String code = _code,
  Map<String, Object?>? previewBody,
}) async {
  final previews = <http.Request>[];
  final accepts = <http.Request>[];
  final token = 'token-for-$viewer';
  final client = MockClient((request) async {
    if (request.method == 'POST' &&
        request.url.path == '/api/v2/session/access-token') {
      return _json({
        'subject': viewer,
        'access_token': token,
        'expires_in': 3600,
      });
    }
    if (request.method == 'GET' &&
        request.url.path == '/api/v2/invite/$code/preview') {
      previews.add(request);
      if (previewBody != null) return _json(previewBody);
      return _json({
        'codeStatus': 'consumed',
        'callerStatus': 'existing-user',
        'suggestedAction': 'consumed',
        'inviter': {'id': _inviter, 'displayName': 'Morgan'},
        'phantomInvite': true,
        if (viewer == _recipient &&
            request.url.queryParameters['r'] == _request)
          'beacon': {
            'id': _request,
            'title': _titles[_request],
            'kind': 'request',
            'lapsed': false,
          },
      });
    }
    if (request.method == 'POST' &&
        (request.url.path == '/api/v2/invite/$code/accept-as-existing' ||
            (request.url.path.endsWith('/graphql') &&
                request.body.contains('invitationAccept')))) {
      accepts.add(request);
      return http.Response('', 409);
    }
    fail('Unexpected HTTP request ${request.method} ${request.url}');
  });

  return http.runWithClient(() async {
    final remote = testRealtimeClient();
    final repository = InvitationRepository(remote);
    final effects = UiEffectBus();
    final postJoin = PostJoinNavigationCubit();
    final auth = _Auth(viewer);
    final router = RootRouter(
      Logger('UsedRequestInvite'),
      auth,
      _Settings(),
      postJoin,
    );
    final profile = Profile(id: viewer, displayName: 'Avery');
    final homePage = HomeRoute.page;
    final detailPage = BeaconViewRoute.page;
    GetIt.I.pushNewScope(
      init: (scope) => scope.registerSingleton<AppNavigator>(router),
    );
    try {
      await registerBeaconViewHarnessGetIt(profile: profile);
      await GetIt.I.unregister<UiEffectPort>();
      GetIt.I
        ..registerSingleton<UiEffectPort>(effects)
        ..registerFactory(
          () => AcceptInviteCubit(repository, effects, postJoin),
        );
      HomeRoute.page = PageInfo(
        HomeRoute.name,
        builder: (_) => const Scaffold(body: Text(_homeLabel)),
      );
      // Supply detail data at the Request route boundary. The actual Request
      // screen renders it and the same RootRouter handles both destinations.
      BeaconViewRoute.page = PageInfo(
        BeaconViewRoute.name,
        builder: (data) {
          final id = data.inheritedPathParams.getString('id', '');
          final state = beaconViewHarnessAuthorState(
            beaconId: id,
            authorId: _inviter,
          );
          return beaconViewHarnessRouteScope(
            beaconState: state.copyWith(
              beacon: state.beacon.copyWith(title: _titles[id] ?? ''),
              myProfile: profile,
            ),
            threadsState: beaconViewHarnessThreadsState(authorId: _inviter),
            child: const AutoRouter(),
          );
        },
      );

      await remote.setSessionAuth();
      tester.binding.platformDispatcher.defaultRouteNameTestValue =
          '/invite/$code?r=$requestId';
      await tester.pumpWidget(
        MaterialApp.router(
          locale: locale,
          theme: TenturaTheme.light(),
          scaffoldMessengerKey: snackbarKey,
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          builder: (_, child) => TenturaResponsiveScope(
            child: UiEffectHandler(effects: effects, child: child!),
          ),
          routerConfig: router.config(
            deepLinkBuilder: router.deepLinkBuilder,
            deepLinkTransformer: router.deepLinkTransformer,
            reevaluateListenable: router.reevaluateListenable,
            includePrefixMatches: false,
            navigatorObservers: () => [ClearSnackBarsOnPushObserver()],
          ),
        ),
      );
      for (var frame = 0; frame < 20; frame++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(tester.takeException(), isNull);
      expect(previews, hasLength(1));
      expect(previews.single.url.queryParameters, {'r': requestId});
      expect(previews.single.headers['authorization'], 'Bearer $token');
      expect(
        accepts,
        isEmpty,
        reason: 'Opening an invite preview is read-only',
      );
      final requestView = find.byType(BeaconViewScreen);
      final title = find.text(_titles[requestId]!, findRichText: true);
      final dialog = find.bySubtype<AlertDialog>();
      final closedDialog = find.descendant(
        of: dialog,
        matching: find.text(lookupL10n(locale).inviteLapsedTitle),
      );
      final closedRequestTitle = find.descendant(
        of: dialog,
        matching: find.textContaining(_titles[requestId]!, findRichText: true),
      );
      return (
        location: router.navigationHistory.urlState.url,
        routeName: router.stackData.last.name,
        home: find.text(_homeLabel).evaluate().isNotEmpty,
        request: requestView.evaluate().isNotEmpty,
        title: title.evaluate().isNotEmpty,
        titleInRequest: find
            .descendant(of: requestView, matching: title)
            .evaluate()
            .isNotEmpty,
        notice: find
            .text(invalidNotice, findRichText: true)
            .evaluate()
            .isNotEmpty,
        closedDialog: closedDialog.evaluate().isNotEmpty,
        closedRequestTitle: closedRequestTitle.evaluate().isNotEmpty,
      );
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      tester.binding.platformDispatcher.clearDefaultRouteNameTestValue();
      HomeRoute.page = homePage;
      BeaconViewRoute.page = detailPage;
      await GetIt.I.popScope();
      router.dispose();
      await auth.close();
      await repository.dispose();
      await remote.close();
    }
  }, () => client);
}

http.Response _json(Map<String, Object?> value) => http.Response(
  jsonEncode(value),
  200,
  headers: {'content-type': 'application/json'},
);

final class _Auth extends Cubit<AuthState> implements AuthCubit {
  _Auth(String viewer)
    : super(AuthState(currentAccountId: viewer, updatedAt: DateTime.utc(2026)));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _Settings extends Fake implements SettingsCubit {
  @override
  SettingsState get state => const SettingsState(introEnabled: false);

  @override
  Stream<SettingsState> get stream => const Stream.empty();
}
