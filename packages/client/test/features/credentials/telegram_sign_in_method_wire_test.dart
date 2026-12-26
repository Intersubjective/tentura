import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logging/logging.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/exception/credential_exception.dart';
import 'package:tentura/domain/exception/server_exception.dart';
import 'package:tentura/domain/port/platform_repository_port.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/credentials/data/repository/credentials_repository.dart';
import 'package:tentura/features/credentials/domain/use_case/credentials_case.dart';
import 'package:tentura/features/credentials/ui/bloc/credentials_cubit.dart';
import 'package:tentura/features/credentials/ui/screen/credentials_screen.dart';
import 'package:tentura/ui/effect/ui_effect_bus.dart';
import 'package:tentura/ui/effect/ui_effect_handler.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/widget/browser_context_menu_hold.dart';

import '../../support/fake_app_navigator.dart';
import '../../support/phone_surface.dart';
import '../auth/auth_test_helpers.dart';

// The Sign-in methods screen over the real service, repository, use case and
// cubit; only the HTTP transport and the URL launcher are faked.

const _telegram = 'oidc:telegram';
const _google = 'oidc:google';
const _telegramIntent = '/api/auth/telegram/link/intent';
const _googleIntent = '/api/auth/google/link/intent';
const _credentialsPath = '/api/v2/accounts/me/credentials';
const _launchUrl = 'https://provider.example.test/authorize?state=abc';

class _RecordingPlatform extends Fake implements PlatformRepositoryPort {
  final launched = <Uri>[];

  @override
  Future<void> launchUri(Uri uri) async => launched.add(uri);
}

class _Server {
  _Server({
    this.credentials = const [],
    this.linkableProviders,
    this.intentStatus = 200,
  });

  final List<Map<String, Object?>> credentials;

  /// `null` leaves the field out of the response.
  final List<String>? linkableProviders;

  final int intentStatus;

  final requests = <http.Request>[];

  int count(String method, String path) =>
      requests.where((r) => r.method == method && r.url.path == path).length;

  Future<http.Response> handle(http.Request request) async {
    requests.add(request);
    final path = request.url.path;
    if (path.endsWith('/session/access-token')) {
      return _json({
        'subject': 'Uviewer000001',
        'access_token': 'test-token',
        'expires_in': 3600,
      });
    }
    if (request.method == 'GET' && path == _credentialsPath) {
      return _json({
        'credentials': credentials,
        'linkableProviders': ?linkableProviders,
      });
    }
    if (request.method == 'POST' && path.endsWith('/link/intent')) {
      return intentStatus == 200
          ? _json({'url': _launchUrl})
          : http.Response('failure', intentStatus);
    }
    return http.Response('not found', 404);
  }

  static http.Response _json(Object body) => http.Response(
    jsonEncode(body),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
}

class _TestRouter extends RootStackRouter {
  @override
  List<AutoRoute> get routes => [
    AutoRoute(page: CredentialsRoute.page, initial: true),
  ];
}

Map<String, Object?> _credential(
  String type, {
  String? id,
  String identifier = 'identifier-1',
  String? deviceLabel,
  DateTime? createdAt,
}) => {
  'id': id ?? 'c-$type',
  'type': type,
  'identifier': identifier,
  'deviceLabel': deviceLabel,
  'createdAt': createdAt?.toUtc().toIso8601String(),
};

L10n _l10n(String language) => language == 'ru' ? L10nRu() : L10nEn();

/// Pumps the screen against [server] and runs [body] inside the zone that
/// routes `package:http` to the fake transport.
///
/// `kIsWeb` is always false in VM tests, so [web] is set through the client's
/// replaceable web check, `BrowserContextMenuHold.isWeb`.
Future<void> _withScreen(
  WidgetTester tester,
  _Server server,
  Future<void> Function(_RecordingPlatform platform) body, {
  bool web = true,
  String language = 'en',
  String? linked,
  Size? surface = const Size(400, 1600),
}) => http.runWithClient(() async {
  if (surface != null) {
    await tester.binding.setSurfaceSize(surface);
    addTearDown(() => tester.binding.setSurfaceSize(null));
  }

  final originalIsWeb = BrowserContextMenuHold.isWeb;
  BrowserContextMenuHold.isWeb = () => web;
  addTearDown(() => BrowserContextMenuHold.isWeb = originalIsWeb);

  const env = Env();
  final remote = RemoteApiService(
    env,
    const WebSocketClientRealtimeSocketFactory(),
  );
  await remote.setSessionAuth();
  final repository = CredentialsRepository(
    remoteApiService: remote,
    log: Logger('CredentialsRepository'),
    env: env,
  );
  final platform = _RecordingPlatform();
  final effects = UiEffectBus();
  GetIt.I.registerSingleton<Logger>(Logger('UiEffects'));
  GetIt.I.registerSingleton<AppNavigator>(FakeAppNavigator());
  GetIt.I.registerFactory<CredentialsCubit>(
    () => CredentialsCubit(
      CredentialsCase(repository, EmptyAuthLocal()),
      platform,
      effects,
    ),
  );
  addTearDown(GetIt.I.reset);

  final router = _TestRouter();
  addTearDown(router.dispose);
  await tester.pumpWidget(
    MaterialApp.router(
      locale: Locale(language),
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      builder: (context, child) => TenturaResponsiveScope(
        child: UiEffectHandler(
          effects: effects,
          child: child ?? const SizedBox.shrink(),
        ),
      ),
      routerConfig: router.config(
        deepLinkBuilder: (_) => DeepLink([CredentialsRoute(linked: linked)]),
      ),
    ),
  );
  await _settle(tester);
  expect(find.byType(CredentialsScreen), findsOneWidget);
  await body(platform);
}, () => MockClient(server.handle));

/// A snack bar is raised after the next frame, which an idle test binding
/// does not schedule by itself.
Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle();
  tester.binding.scheduleFrame();
  await tester.pumpAndSettle();
}

/// Snack bar copy is drawn as `RichText`.
Finder _message(String text) => find.text(text, findRichText: true);

Finder _group(String title) => find.byWidgetPredicate(
  (w) => w is TenturaMenuGroup && w.title == title,
);

List<TenturaMenuTile> _tiles(WidgetTester tester, String groupTitle) => tester
    .widgetList<TenturaMenuTile>(
      find.descendant(
        of: _group(groupTitle),
        matching: find.byType(TenturaMenuTile),
      ),
    )
    .toList();

List<String> _addTitles(WidgetTester tester, L10n l10n) => [
  for (final tile in _tiles(tester, l10n.addSignInMethod)) tile.title,
];

Finder _addRow(L10n l10n, String title) => find.descendant(
  of: _group(l10n.addSignInMethod),
  matching: find.widgetWithText(TenturaMenuTile, title),
);

Future<void> _tapAddRow(WidgetTester tester, L10n l10n, String title) async {
  expect(_addRow(l10n, title), findsOneWidget);
  await tester.tap(_addRow(l10n, title));
  await _settle(tester);
}

void main() {
  group('which "Add a sign-in method" rows are offered', () {
    testWidgets('web offers Telegram when the server lists it', (
      tester,
    ) async {
      for (final language in ['en', 'ru']) {
        final l10n = _l10n(language);
        await _withScreen(
          tester,
          _Server(linkableProviders: [_google, _telegram]),
          language: language,
          (_) async {
            expect(_addTitles(tester, l10n), [
              'Google',
              'Telegram',
              l10n.credentialEmail,
              l10n.credentialRecoverySeed,
            ]);
            final icons = [
              for (final tile in _tiles(tester, l10n.addSignInMethod))
                tile.icon,
            ];
            final icon = icons.removeAt(1);
            expect(icon.fontFamily, 'MaterialIcons');
            expect(icons, isNot(contains(icon)));
            expect(icon, isNot(Icons.key_outlined));
          },
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await GetIt.I.reset();
      }
    });

    for (final (name, providers) in <(String, List<String>?)>[
      ('is missing', null),
      ('is empty', <String>[]),
      ('lists only Google', [_google]),
    ]) {
      testWidgets('no Telegram row when linkableProviders $name', (
        tester,
      ) async {
        await _withScreen(tester, _Server(linkableProviders: providers), (
          _,
        ) async {
          expect(_addTitles(tester, L10nEn()), isNot(contains('Telegram')));
          expect(find.text('Telegram'), findsNothing);
        });
      });
    }

    testWidgets('native never offers Telegram', (tester) async {
      await _withScreen(
        tester,
        _Server(linkableProviders: [_google, _telegram]),
        web: false,
        (_) async {
          expect(_addTitles(tester, L10nEn()), contains('Google'));
          expect(find.text('Telegram'), findsNothing);
        },
      );
    });

    for (final web in [true, false]) {
      for (final (name, providers) in <(String, List<String>?)>[
        ('missing', null),
        ('empty', <String>[]),
        ('only Telegram', [_telegram]),
      ]) {
        testWidgets('Google is offered on ${web ? 'web' : 'native'} with '
            'linkableProviders $name, until it is linked', (tester) async {
          await _withScreen(
            tester,
            _Server(linkableProviders: providers),
            web: web,
            (_) async {
              expect(_addTitles(tester, L10nEn()), contains('Google'));
            },
          );
          await tester.pumpWidget(const SizedBox.shrink());
          await GetIt.I.reset();
          await _withScreen(
            tester,
            _Server(
              credentials: [_credential(_google)],
              linkableProviders: providers,
            ),
            web: web,
            (_) async {
              expect(_addTitles(tester, L10nEn()), isNot(contains('Google')));
            },
          );
        });
      }
    }
  });

  group('a linked Telegram credential', () {
    for (final language in ['en', 'ru']) {
      testWidgets('is listed as Telegram with the @username ($language)', (
        tester,
      ) async {
        final l10n = _l10n(language);
        await _withScreen(
          tester,
          _Server(linkableProviders: [_telegram]),
          language: language,
          (_) async {},
        );
        final addIcon = _tiles(
          tester,
          l10n.addSignInMethod,
        ).where((t) => t.title == 'Telegram').map((t) => t.icon).toList();
        await tester.pumpWidget(const SizedBox.shrink());
        await GetIt.I.reset();

        await _withScreen(
          tester,
          _Server(
            credentials: [
              _credential(
                _telegram,
                identifier: '7000000123',
                deviceLabel: '@handle',
              ),
              _credential(
                'ed25519_device',
                identifier: 'AAAAAAAAAAAAAAAAAAAA',
                deviceLabel: 'Chrome on Linux',
              ),
              _credential('email_otp', identifier: 'person@example.test'),
              _credential(_google, identifier: 'google-sub-1'),
            ],
            linkableProviders: [_google, _telegram],
          ),
          language: language,
          (_) async {
            // No order is promised for the linked methods.
            final listed = _tiles(tester, l10n.signInMethodsYours);
            expect(
              listed.map((t) => (t.title, t.subtitle)),
              unorderedEquals([
                ('Telegram', '@handle'),
                (
                  l10n.credentialRecoverySeed,
                  'Chrome on Linux · AAAAAAAAAAAAAAAA…',
                ),
                (l10n.credentialEmail, 'person@example.test'),
                ('Google', 'google-sub-1'),
              ]),
            );
            final row = listed.singleWhere((t) => t.title == 'Telegram');
            expect([row.icon], addIcon);
            expect(row.icon, isNot(Icons.key_outlined));
            expect(find.textContaining('7000000123'), findsNothing);
            expect(find.text(_telegram), findsNothing);
            expect(_addTitles(tester, l10n), isNot(contains('Telegram')));
          },
        );
      });
    }

    testWidgets('shows the age after the @username', (tester) async {
      final created = DateTime(DateTime.now().year - 2, 3, 14, 12);
      await _withScreen(
        tester,
        _Server(
          credentials: [
            _credential(
              _telegram,
              identifier: '7000000123',
              deviceLabel: '@handle',
              createdAt: created,
            ),
          ],
        ),
        (_) async {
          final age = CredentialsScreen.formatTimestamp(
            created.toUtc(),
            now: DateTime.now(),
            l10n: L10nEn(),
          );
          expect(find.text('@handle · $age'), findsOneWidget);
          expect(find.textContaining('7000000123'), findsNothing);
        },
      );
    });

    testWidgets('without a username shows the identifier', (tester) async {
      await _withScreen(
        tester,
        _Server(
          credentials: [_credential(_telegram, identifier: '7000000123')],
        ),
        (_) async {
          expect(find.text('7000000123'), findsOneWidget);
        },
      );
    });
  });

  group('adding a sign-in method on web', () {
    testWidgets('Telegram posts its link intent and opens the returned URL', (
      tester,
    ) async {
      final server = _Server(linkableProviders: [_google, _telegram]);
      await _withScreen(tester, server, (platform) async {
        await _tapAddRow(tester, L10nEn(), 'Telegram');

        expect(server.count('POST', _telegramIntent), 1);
        expect(server.count('POST', _googleIntent), 0);
        expect(platform.launched, [Uri.parse(_launchUrl)]);
      });
    });

    testWidgets('Google posts its link intent and opens the returned URL', (
      tester,
    ) async {
      final server = _Server(linkableProviders: [_google, _telegram]);
      await _withScreen(tester, server, (platform) async {
        await _tapAddRow(tester, L10nEn(), 'Google');

        expect(server.count('POST', _googleIntent), 1);
        expect(server.count('POST', _telegramIntent), 0);
        expect(platform.launched, [Uri.parse(_launchUrl)]);
      });
    });

    for (final (status, message) in [
      (500, const ServerUnknownException().toEn),
      (409, const CredentialConflictException().toEn),
    ]) {
      testWidgets('a $status from the link intent is shown and the row can be '
          'tapped again', (tester) async {
        final server = _Server(
          linkableProviders: [_telegram],
          intentStatus: status,
        );
        await _withScreen(tester, server, (platform) async {
          await _tapAddRow(tester, L10nEn(), 'Telegram');

          expect(_message(message), findsOneWidget);
          expect(platform.launched, isEmpty);
          expect(
            tester.widget<TenturaMenuTile>(_addRow(L10nEn(), 'Telegram')).onTap,
            isNotNull,
          );

          ScaffoldMessenger.of(
            tester.element(find.byType(Scaffold).first),
          ).removeCurrentSnackBar();
          await tester.pumpAndSettle();
          await _tapAddRow(tester, L10nEn(), 'Telegram');

          expect(server.count('POST', _telegramIntent), 2);
        });
      });
    }
  });

  group('returning from a provider redirect', () {
    for (final (language, text) in [
      ('en', 'Telegram linked'),
      ('ru', 'Telegram привязан'),
    ]) {
      testWidgets('linked=telegram says "$text" and reloads the list', (
        tester,
      ) async {
        final plain = _Server();
        await _withScreen(tester, plain, language: language, (_) async {});
        await tester.pumpWidget(const SizedBox.shrink());
        await GetIt.I.reset();

        final server = _Server();
        await _withScreen(
          tester,
          server,
          language: language,
          linked: 'telegram',
          (_) async {
            expect(_message(text), findsOneWidget);
            // One more load than the same screen opened without a redirect.
            expect(
              server.count('GET', _credentialsPath),
              greaterThan(plain.count('GET', _credentialsPath)),
            );
          },
        );
      });
    }

    for (final (language, text) in [
      ('en', 'Google linked'),
      ('ru', 'Google привязан'),
    ]) {
      testWidgets('linked=google says "$text"', (tester) async {
        await _withScreen(
          tester,
          _Server(),
          language: language,
          linked: 'google',
          (_) async {
            expect(_message(text), findsOneWidget);
          },
        );
      });
    }

    for (final (language, linked, text) in [
      ('en', 'error', 'Could not add this sign-in method. Please try again.'),
      ('ru', 'error', 'Не удалось добавить способ входа. Попробуйте ещё раз.'),
      (
        'en',
        'conflict',
        'This sign-in method is already linked to another account',
      ),
      (
        'ru',
        'conflict',
        'Этот способ входа уже привязан к другому аккаунту',
      ),
    ]) {
      testWidgets('linked=$linked explains the failure ($language)', (
        tester,
      ) async {
        await _withScreen(
          tester,
          _Server(),
          language: language,
          linked: linked,
          (_) async {
            expect(_message(text), findsOneWidget);
            expect(find.byType(SnackBar), findsOneWidget);
            // Neither the other failure's text nor any success message.
            final otherFailure = switch ((language, linked)) {
              ('en', 'error') =>
                'This sign-in method is already linked to another account',
              ('ru', 'error') =>
                'Этот способ входа уже привязан к другому аккаунту',
              ('en', _) =>
                'Could not add this sign-in method. Please try again.',
              _ => 'Не удалось добавить способ входа. Попробуйте ещё раз.',
            };
            for (final absent in [
              otherFailure,
              'Telegram linked',
              'Google linked',
              'Sign-in method linked',
              'Telegram привязан',
              'Google привязан',
              'Способ входа привязан',
            ]) {
              expect(_message(absent), findsNothing, reason: absent);
            }
          },
        );
      });
    }
  });

  group('on a 375×667 phone in Russian nothing overflows', () {
    testWidgets('with the Telegram row offered', (tester) async {
      await usePhoneSurface(tester);
      final l10n = L10nRu();
      await _withScreen(
        tester,
        _Server(linkableProviders: [_google, _telegram]),
        language: 'ru',
        surface: null,
        (_) async {
          expect(find.text('Telegram'), findsOneWidget);
          expect(_group(l10n.addSignInMethod), findsOneWidget);
          await tester.drag(find.byType(ListView), const Offset(0, -2000));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        },
      );
    });

    testWidgets('with a long Telegram username linked', (tester) async {
      await usePhoneSurface(tester);
      const handle = '@abcdefghijklmnopqrstuvwxyz_12345';
      await _withScreen(
        tester,
        _Server(
          credentials: [
            _credential(
              _telegram,
              identifier: '7000000123',
              deviceLabel: handle,
              createdAt: DateTime(2020, 3, 14),
            ),
            _credential(_google),
          ],
          linkableProviders: [_google, _telegram],
        ),
        language: 'ru',
        surface: null,
        (_) async {
          expect(find.text('Telegram'), findsOneWidget);
          expect(find.textContaining('$handle · '), findsOneWidget);
          await tester.drag(find.byType(ListView), const Offset(0, -2000));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        },
      );
    });
  });
}
