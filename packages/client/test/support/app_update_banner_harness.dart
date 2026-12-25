import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:tentura_root/domain/entity/auth_request_intent.dart';

import 'package:tentura/app/app.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/data/repository/app_update_repository.dart';
import 'package:tentura/data/repository/platform_repository.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/domain/port/platform_repository_port.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/notification/domain/use_case/notification_offer_case.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/bloc/app_update_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/realtime_status_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_bus.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../features/auth/auth_test_helpers.dart';
import 'phone_surface.dart';
import 'test_realtime_sync.dart';

const _accountId = 'Uviewer000001';

Future<int> updateBannerCount(
  WidgetTester tester, {
  required String floor,
  String? installedVersion,
  bool repeatPong = false,
  VoidCallback? beforeReconnect,
  bool rejectSignIn = false,
}) async {
  final socket = _PongSocket();
  final remote = RemoteApiService(const Env(), socket);
  final update = AppUpdateCubit(
    appUpdateRepository: AppUpdateRepository(remote),
    platformRepository: installedVersion == null
        ? PlatformRepository(log: Logger.root)
        : _InstalledPlatform(installedVersion),
  );
  final sync = buildTestRealtimeSync();
  final realtime = RealtimeStatusCubit.forTesting(
    sync.case_,
    pausedDelay: Duration.zero,
  );
  final effects = UiEffectBus();
  final screen = ScreenCubit(effects);
  final auth = _SignedInAuth();
  final settings = _AppSettings();
  final postJoin = PostJoinNavigationCubit();
  final router = _AppRouter(auth, settings, postJoin);
  addTearDown(() async {
    await update.dispose();
    await remote.close();
    await realtime.close();
    await sync.port.dispose();
    await screen.close();
  });
  GetIt.I.pushNewScope(
    init: (getIt) {
      getIt
        ..registerSingleton<RootRouter>(router)
        ..registerSingleton<AuthCubit>(auth)
        ..registerSingleton<SettingsCubit>(settings)
        ..registerSingleton<ProfileCubit>(_UnusedProfile())
        ..registerSingleton<PresenceCubit>(_UnusedPresence())
        ..registerSingleton<ScreenCubit>(screen)
        ..registerSingleton<UiEffectPort>(effects)
        ..registerSingleton<AppUpdateCubit>(update)
        ..registerSingleton<RealtimeStatusCubit>(realtime)
        ..registerSingleton<AuthCase>(
          buildTestAuthCase(EmptyAuthLocal(), EmptyAuthRemote()),
        )
        ..registerSingleton<NotificationOfferCase>(_NoNotificationOffers());
    },
  );
  try {
    await usePhoneSurface(tester);
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    final signedInPage = find.text('Signed-in page');
    expect(signedInPage, findsOneWidget);
    final context = tester.element(signedInPage);
    expect(Localizations.localeOf(context), const Locale('ru'));
    final l10n = L10n.of(context);
    if (l10n == null) fail('Russian localizations were not loaded.');

    await remote.bindRealtimeAccount(_accountId);
    if (installedVersion != null) {
      socket.pong(installedVersion);
      await tester.pumpAndSettle();
      expect(find.byType(MaterialBanner), findsNothing);
    }
    if (beforeReconnect != null) {
      socket.pong(floor);
      await tester.pumpAndSettle();
      expect(find.byType(MaterialBanner), findsNothing);
      beforeReconnect();
      socket.reconnect();
    }

    if (rejectSignIn) {
      socket.receive({
        'type': 'auth',
        'intent': AuthRequestIntent.cnameSignIn,
        'result': 'upgrade_required',
      });
    }
    socket.pong(floor);
    await tester.pumpAndSettle();
    if (repeatPong) {
      final bannersBeforeRepeat = find.byType(MaterialBanner).evaluate().length;
      for (var repeat = 0; repeat < 3; repeat++) {
        socket.pong(floor);
        await tester.pumpAndSettle();
        expect(
          find.byType(MaterialBanner),
          findsExactly(bannersBeforeRepeat),
          reason: 'A repeated announcement preserves the initial banner count.',
        );
      }
    }
    final banners = find.byType(MaterialBanner);
    final count = banners.evaluate().length;
    if (count != 0) {
      expect(
        find.descendant(
          of: banners,
          matching: find.text(
            kIsWeb ? l10n.appUpdateBannerWeb : l10n.appUpdateBannerNative,
          ),
        ),
        findsOneWidget,
      );
      if (kIsWeb) {
        expect(
          find.descendant(
            of: banners,
            matching: find.widgetWithText(
              TextButton,
              l10n.appUpdateBannerRefresh,
            ),
          ),
          findsOneWidget,
        );
      }
      expect(
        find.descendant(of: banners, matching: find.text(l10n.buttonDismiss)),
        findsOneWidget,
      );
    }
    return count;
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    if (beforeReconnect != null || rejectSignIn) {
      await tester.runAsync(remote.unbindRealtimeAccount);
    }
    router.dispose();
    await GetIt.I.popScope();
  }
}

class _PongSocket implements RealtimeSocket, RealtimeSocketFactory {
  final _incoming = StreamController<String>.broadcast();
  final _connection =
      StreamController<RealtimeSocketConnectionState>.broadcast();

  @override
  RealtimeSocket create(Uri uri) => this;

  @override
  Stream<RealtimeSocketConnectionState> get connection => _connection.stream;

  @override
  Stream<String> get messages => _incoming.stream;

  void receive(Map<String, String> frame) => _incoming.add(jsonEncode(frame));

  void pong(String floor) =>
      receive({'type': 'pong', 'min_client_version': floor});

  void reconnect() =>
      _connection.add(RealtimeSocketConnectionState.reconnected);

  @override
  void send(Object message) {}

  @override
  Future<void> close() async {
    await _incoming.close();
    await _connection.close();
  }
}

// The app's notification offer host listens for completed actions; this
// harness signs nobody in and completes none.
class _NoNotificationOffers extends Fake implements NotificationOfferCase {
  @override
  Stream<NotificationOfferTrigger> get moments => const Stream.empty();
}

class _InstalledPlatform extends Fake implements PlatformRepositoryPort {
  _InstalledPlatform(this.version);

  final String version;

  @override
  Future<String> getAppVersion() async => version;
}

class _SignedInAuth extends Fake implements AuthCubit {
  @override
  final state = AuthState(
    updatedAt: DateTime.utc(2026),
    currentAccountId: _accountId,
  );

  @override
  Stream<AuthState> get stream => const Stream.empty();
}

class _AppSettings extends Fake implements SettingsCubit {
  @override
  SettingsState get state => const SettingsState(localePreference: 'ru');

  @override
  Stream<SettingsState> get stream => const Stream.empty();
}

class _UnusedProfile extends Fake implements ProfileCubit {}

class _UnusedPresence extends Fake implements PresenceCubit {}

class _AppRouter extends RootRouter {
  _AppRouter(
    AuthCubit auth,
    SettingsCubit settings,
    PostJoinNavigationCubit postJoin,
  ) : super(Logger('AppUpdateBannerTest'), auth, settings, postJoin);

  @override
  List<AutoRoute> get routes => [
    NamedRouteDef(
      name: 'SignedInPage',
      path: '/',
      builder: (_, _) => const Scaffold(body: Text('Signed-in page')),
    ),
  ];
}
