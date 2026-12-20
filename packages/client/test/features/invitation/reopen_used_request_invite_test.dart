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
import 'package:tentura/features/invitation/ui/message/accept_invite_messages.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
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
      'a signed-in viewer sees the closure on a used Request invite '
      '(${locale.languageCode})',
      (tester) async {
        await usePhoneSurface(tester);
        tester.view
          ..physicalSize = kPhoneSurface
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        registerEmptyPeopleTags();

        const wireInput = String.fromEnvironment('TENTURA_USED_REQUEST_INVITE');
        final wire = wireInput.isEmpty
            ? null
            : jsonDecode(wireInput) as Map<String, Object?>;
        final link = Uri.parse(
          wire?['link'] as String? ?? '/invite/$_code?r=$_request',
        );
        final requestId = link.queryParameters['r']!;
        final title = wire?['title'] as String? ?? _titles[_request]!;
        final l10n = lookupL10n(locale);
        final screen = await _openLink(
          tester,
          _bystander,
          requestId,
          locale,
          invalidNotice,
          code: link.pathSegments.last,
          entryUri: link,
          requestTitle: title,
          previewBody:
              wire?['preview'] as Map<String, Object?>? ??
              {
                'codeStatus': 'consumed',
                'callerStatus': 'existing-user',
                'suggestedAction': 'consumed',
                'inviter': {'id': _inviter, 'displayName': 'Morgan'},
                'phantomInvite': true,
                'beacon': {
                  'id': requestId,
                  'kind': 'request',
                  'title': title,
                  'lapsed': true,
                },
              },
          inspect: (effects) {
            final dialog = find.bySubtype<AlertDialog>();
            expect(dialog, findsOneWidget);
            final alert = tester.widget<AlertDialog>(dialog);
            expect(
              find.descendant(
                of: dialog,
                matching: find.text(l10n.inviteLapsedTitle),
              ),
              findsOneWidget,
            );
            expect(
              find.descendant(
                of: dialog,
                matching: find.text(
                  l10n.inviteLapsedExistingBody('Morgan', title),
                ),
              ),
              findsOneWidget,
            );
            expect(alert.actions, hasLength(1));
            expect(
              find.descendant(
                of: dialog,
                matching: find.widgetWithText(TextButton, l10n.buttonClose),
              ),
              findsOneWidget,
            );
            expect(
              effects.whereType<ShowMessage>().map((effect) => effect.message),
              isNot(
                contains(
                  anyOf(
                    isA<InviteNotFoundMessage>(),
                    isA<InviteNoLongerValidMessage>(),
                  ),
                ),
              ),
            );
          },
        );
        expect(screen.routeName, isNot(BeaconViewRoute.name));
        expect(screen.request, isFalse);
      },
    );

    testWidgets(
      'a closed Request preview offers only Close (${locale.languageCode})',
      (tester) async {
        if (locale.languageCode == 'ru') {
          await usePhoneSurface(tester);
          tester.view
            ..physicalSize = kPhoneSurface
            ..devicePixelRatio = 1;
          addTearDown(tester.view.reset);
        }
        registerEmptyPeopleTags();
        final l10n = lookupL10n(locale);
        final actual = <String, Object?>{};
        for (final (codeStatus, suggestedAction) in [
          ('consumed', 'consumed'),
          ('invalid', 'invalid'),
          ('available', 'accept-as-existing'),
        ]) {
          await _openLink(
            tester,
            _recipient,
            _request,
            locale,
            invalidNotice,
            entryPath: kPathAcceptInvite,
            previewBody: {
              'codeStatus': codeStatus,
              'callerStatus': 'existing-user',
              'suggestedAction': suggestedAction,
              'inviter': {'id': _inviter, 'displayName': 'Morgan'},
              'phantomInvite': true,
              'beacon': {
                'id': _request,
                'kind': 'request',
                'title': _titles[_request],
                'lapsed': true,
              },
            },
            // An opened preview can still return the generic invalid result
            // after GET already supplied the closed Request.
            openedPreviewBody: codeStatus == 'invalid'
                ? {
                    'codeStatus': 'invalid',
                    'callerStatus': 'anonymous',
                    'suggestedAction': 'invalid',
                    'inviter': null,
                  }
                : null,
            inspect: (effects) {
              final dialog = find.bySubtype<AlertDialog>();
              actual[codeStatus] = {
                'title': find
                    .descendant(
                      of: dialog,
                      matching: find.text(l10n.inviteLapsedTitle),
                    )
                    .evaluate()
                    .isNotEmpty,
                'closure notice': find
                    .descendant(
                      of: dialog,
                      matching: find.text(
                        l10n.inviteLapsedExistingBody(
                          'Morgan',
                          _titles[_request]!,
                        ),
                      ),
                    )
                    .evaluate()
                    .isNotEmpty,
                'actions': [
                  for (final alert in tester.widgetList<AlertDialog>(dialog))
                    [
                      for (final action in alert.actions ?? const <Widget>[])
                        switch (action) {
                          TextButton(child: Text(:final data)) => data,
                          _ => action,
                        },
                    ],
                ],
                'invite errors': effects
                    .whereType<ShowMessage>()
                    .map((effect) => effect.message)
                    .where(
                      (message) =>
                          message is InviteNotFoundMessage ||
                          message is InviteNoLongerValidMessage,
                    )
                    .map((message) => message.runtimeType.toString())
                    .toList(),
              };
            },
          );
        }
        expect(actual, {
          for (final status in ['consumed', 'invalid', 'available'])
            status: {
              'title': true,
              'closure notice': true,
              'actions': [
                [l10n.buttonClose],
              ],
              'invite errors': isEmpty,
            },
        });
      },
    );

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

Future<void> expectClosedRequestFromCopiedInvite(
  WidgetTester tester,
  Uri copiedLink,
) async {
  const locale = Locale('ru');
  final screen = await _openLink(
    tester,
    _recipient,
    _request,
    locale,
    const InviteNoLongerValidMessage().toRu,
    entryUri: copiedLink,
    code: copiedLink.pathSegments.last,
    previewBody: {
      'codeStatus': 'consumed',
      'callerStatus': 'existing-user',
      'suggestedAction': 'consumed',
      'inviter': {'id': _inviter, 'displayName': 'Morgan'},
      'phantomInvite': true,
      'beacon': {
        'id': _request,
        'kind': 'request',
        'title': _titles[_request],
        'lapsed': true,
      },
    },
  );
  expect(
    (screen.closedDialog, screen.closedRequestTitle, screen.notice),
    (true, true, false),
    reason: 'Opening the copied URL should show the closed Request',
  );
}

Future<_Screen> _openLink(
  WidgetTester tester,
  String viewer,
  String requestId,
  Locale locale,
  String invalidNotice, {
  String code = _code,
  String entryPath = '/invite',
  Uri? entryUri,
  String? requestTitle,
  Map<String, Object?>? previewBody,
  Map<String, Object?>? openedPreviewBody,
  void Function(List<UiEffect>)? inspect,
}) async {
  final link =
      entryUri ??
      Uri(
        path: '$entryPath/$code',
        queryParameters: {'r': requestId},
      );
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
    if (request.url.path == '/api/v2/invite/$code/preview' &&
        (request.method == 'GET' || request.method == 'POST')) {
      previews.add(request);
      if (request.method == 'POST') {
        // Opening a closed Request's dialog consumes the invite.
        return _json(
          openedPreviewBody ?? {...?previewBody, 'codeStatus': 'consumed'},
        );
      }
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
    final effects = _RecordingEffects();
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
              beacon: state.beacon.copyWith(
                title: id == requestId && requestTitle != null
                    ? requestTitle
                    : _titles[id] ?? '',
              ),
              myProfile: profile,
            ),
            threadsState: beaconViewHarnessThreadsState(authorId: _inviter),
            child: const AutoRouter(),
          );
        },
      );

      await remote.setSessionAuth();
      tester.binding.platformDispatcher.defaultRouteNameTestValue =
          link.path + (link.hasQuery ? '?${link.query}' : '');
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
      expect(
        previews.where((request) => request.method == 'GET'),
        hasLength(1),
      );
      for (final request in previews) {
        expect(request.url.queryParameters, link.queryParameters);
        expect(request.headers['authorization'], 'Bearer $token');
      }
      expect(
        accepts,
        isEmpty,
        reason: 'Opening an invite preview is read-only',
      );
      inspect?.call(effects.observed);
      final requestView = find.byType(BeaconViewScreen);
      final expectedTitle = requestTitle ?? _titles[requestId]!;
      final title = find.text(expectedTitle, findRichText: true);
      final dialog = find.bySubtype<AlertDialog>();
      final closedDialog = find.descendant(
        of: dialog,
        matching: find.text(lookupL10n(locale).inviteLapsedTitle),
      );
      final closedRequestTitle = find.descendant(
        of: dialog,
        matching: find.textContaining(expectedTitle, findRichText: true),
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

final class _RecordingEffects extends UiEffectBus {
  final observed = <UiEffect>[];

  @override
  void emit(UiEffect effect) {
    observed.add(effect);
    super.emit(effect);
  }
}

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
