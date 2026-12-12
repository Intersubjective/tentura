import 'package:injectable/injectable.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:logging/logging.dart';
import 'package:get_it/get_it.dart';
import 'package:rxdart/rxdart.dart';

import 'package:tentura/app/boot_step.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/settings/domain/port/settings_repository_port.dart';

import 'firebase_client_config.dart';
import 'firebase_web_sdk_import.dart';
import 'service_base.dart';

@singleton
class FirebaseService extends ServiceBase {
  FirebaseService({
    required super.env,
    required super.logger,
    bool isInitialized = false,
  }) : _ready = BehaviorSubject.seeded(isInitialized),
       _start = null;

  FirebaseService._({
    required super.env,
    required super.logger,
    required this._start,
  }) : _ready = BehaviorSubject.seeded(false);

  final BehaviorSubject<bool> _ready;
  final Future<bool> Function()? _start;
  Future<bool>? _initializing;

  bool get isInitialized => _ready.value;
  bool get canInitialize => isInitialized || _start != null;
  Stream<bool> get initializationChanges => _ready.stream.distinct();

  Future<bool> ensureInitialized() async {
    if (isInitialized) return true;
    final start = _start;
    if (start == null) return false;
    return _initializing ??= _initialize(start);
  }

  Future<bool> _initialize(Future<bool> Function() start) async {
    try {
      final ready = await start();
      if (!_ready.isClosed) _ready.add(ready);
      return ready;
    } finally {
      _initializing = null;
    }
  }

  @disposeMethod
  Future<void> dispose() => _ready.close();

  @FactoryMethod(preResolve: true)
  static Future<FirebaseService> bootstrap({
    required Env env,
    required Logger logger,
    required SettingsRepositoryPort settings,
  }) => create(env: env, logger: logger, settings: settings);

  static Future<FirebaseService> create({
    required Env env,
    required Logger logger,
    SettingsRepositoryPort? settings,
    Future<void> Function(FirebaseOptions options)? initializeApp,
    Future<void> Function()? assertWebSdkReachable,
    Duration initTimeout = kFirebaseInitTimeout,
  }) async {
    logFirebaseClientConfig(env);
    final deviceSettings =
        settings ?? GetIt.I.maybeGet<SettingsRepositoryPort>();
    final service = FirebaseService._(
      env: env,
      logger: logger,
      start: deviceSettings != null && isFirebaseClientConfigValid(env)
          ? () async {
              if (!await deviceSettings.getPushNotificationsEnabled()) {
                return false;
              }
              final options = FirebaseOptions(
                appId: env.firebaseAppId,
                apiKey: env.firebaseApiKey,
                projectId: env.firebaseProjectId,
                authDomain: env.firebaseAuthDomain,
                storageBucket: env.firebaseStorageBucket,
                messagingSenderId: env.firebaseMessagingSenderId,
              );
              try {
                await bootStep(
                  'firebase_init',
                  () => () async {
                    await (assertWebSdkReachable ??
                        assertFirebaseWebSdkReachable)();
                    await (initializeApp ?? _initializeApp)(options);
                  }().timeout(initTimeout),
                );
                return true;
              } on Object catch (e, st) {
                logger.warning(
                  'Firebase init failed; continuing without push notifications',
                  e,
                  st,
                );
                return false;
              }
            }
          : null,
    );
    await service.ensureInitialized();
    return service;
  }

  static Future<void> _initializeApp(FirebaseOptions options) =>
      Firebase.initializeApp(options: options);
}

/// Longest the startup waits for Firebase before going on without it (#878).
const kFirebaseInitTimeout = Duration(seconds: 15);
