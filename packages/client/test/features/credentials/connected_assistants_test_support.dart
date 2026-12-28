import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
// Redirect the federated path provider to this test's temporary app directory.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
// The federated plugin provides an in-memory backend for widget tests.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// Keep the same platform store when the test restarts the app.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:tentura/app/di/di_current.config.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/port/platform_repository_port.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/credentials/data/repository/credentials_repository.dart';
import 'package:tentura/features/credentials/domain/entity/credential_entity.dart';
import 'package:tentura/features/credentials/domain/entity/sign_in_methods.dart';
import 'package:tentura/features/credentials/domain/entity/credential_types.dart';
import 'package:tentura/features/notification/data/service/fcm_service.dart';
import 'package:tentura/features/notification/domain/entity/notification_permission_status.dart';
import 'package:tentura/features/notification/domain/entity/notification_permissions.dart';
import 'package:tentura/features/notification/domain/port/direct_notification_probe_port.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_handler.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../data/service/_session_account_test_harness.dart';
import '../../support/phone_surface.dart';

const assistantDiscoveryLocales = [Locale('en'), Locale('ru')];

enum AssistantDiscoveryMessage {
  guide('assistantConnectionGuide'),
  hint('assistantConnectionHint');

  const AssistantDiscoveryMessage(this.key);

  final String key;

  String localized(Locale locale) {
    final language = locale.languageCode;
    final catalog =
        jsonDecode(
              File('l10n/app_$language.arb').readAsStringSync(),
            )
            as Map<String, Object?>;
    final message = catalog[key];
    if (message is! String || message.trim().isEmpty) {
      fail('Missing localized assistant discovery message $key for $language');
    }

    // Keep the red tests compilable before gen-l10n has these members. There
    // is no fallback: only text from the actual generated getter can pass.
    final dynamic l10n = lookupL10n(locale);
    final String generated;
    try {
      generated = switch (this) {
        // ignore: avoid_dynamic_calls
        guide => l10n.assistantConnectionGuide as String,
        // ignore: avoid_dynamic_calls
        hint => l10n.assistantConnectionHint as String,
      };
    } on NoSuchMethodError {
      fail('Generated localizations do not expose $key for $language');
    }
    expect(generated, message, reason: '$key in the $language catalog');
    return generated;
  }
}

const credentialEmailAddress = 'owner@example.test';
const grantId = '70e1679e-4e15-4f82-aab6-c720109efabf';
// Deliberately opaque wire values: a client must echo what it read.
const grantVersions = ['v-f41c', 'v-823a', 'v-b716', 'v-182d'];
const retainedScope = 'tentura.read';
const removableScope = 'discussions.read';
const defaultPolicy = <String, Object?>{
  'confirmMode': 'negative_only',
  'admissionMode': 'any',
  'dailyOutwardBudget': 9,
};
const _accountId = 'Uviewer000001';
const _contactId = 'Ucontact00001';

Finder accessSectionHeading(String title) => find.textContaining(
  RegExp(
    '^${RegExp.escape(title)}(?: · [0-9]+)?\$',
    caseSensitive: false,
  ),
);

Future<void> settleAccessScreen(WidgetTester tester) async {
  // Advance route transitions without waiting for unrelated repeating
  // animations elsewhere in the signed-in shell.
  for (var frame = 0; frame < 20; frame++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(tester.takeException(), isNull);
}

Future<void> tapAccessControl(WidgetTester tester, Finder finder) async {
  expect(finder, findsOneWidget);
  await tester.ensureVisible(finder);
  // ensureVisible only moves the scroll offset; lay the list out at the new
  // offset so the tap lands on the control instead of its old position.
  await tester.pump();
  await tester.tap(finder);
  await settleAccessScreen(tester);
}

void accessWidgetTest(
  String description,
  Future<void> Function(WidgetTester, AccessApp) body,
) {
  testWidgets(description, (tester) async {
    await usePhoneSurface(tester);
    tester.view
      ..physicalSize = kPhoneSurface
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = AccessApp.create(tester);
    await body(tester, app);
  });
}

/// Exercises the malformed reply against the real client and checks the
/// request deadlines before GetIt or any other test teardown can cancel them.
void accessMalformedResponseWidgetTest(
  String description,
  Future<bool> Function(WidgetTester, AccessApp) body,
) {
  accessWidgetTest(description, (tester, app) async {
    final deadlines = <Timer>[];
    final start = tester.binding.clock.now();
    final reported = await runZoned(
      () async {
        app.server.returnNullEmailExplainerDismissal = true;
        final reported = await body(tester, app);
        expect(app.server.nullEmailExplainerReplies, 1);
        await tester.pumpWidget(const SizedBox.shrink());
        return reported;
      },
      zoneSpecification: ZoneSpecification(
        createTimer: (_, parent, zone, duration, callback) {
          final timer = parent.createTimer(zone, duration, callback);
          if (duration == const Duration(seconds: kRequestTimeout)) {
            deadlines.add(timer);
          }
          return timer;
        },
      ),
    );
    expect(
      tester.binding.clock.now().difference(start),
      lessThan(const Duration(seconds: kRequestTimeout)),
      reason: 'Deadline timers must be cancelled, not allowed to expire.',
    );
    expect(
      (
        reported: reported,
        activeDeadlines: deadlines.where((t) => t.isActive).length,
      ),
      (reported: true, activeDeadlines: 0),
      reason:
          'Show the error while Settings is mounted and clear its request deadlines before teardown.',
    );
  });
}

void expectDiscoveryPhone(WidgetTester tester, Finder screen) {
  expect(screen, findsOneWidget);
  expect(MediaQuery.sizeOf(tester.element(screen)), const Size(375, 667));
  expect(tester.view.devicePixelRatio, 1);
  expect(tester.takeException(), isNull);
}

// Fail on an actual miss rather than relying on tester.tap's warning.
Future<void> tapVisibleDiscoveryControl(
  WidgetTester tester,
  Finder control, {
  bool settle = true,
}) async {
  expect(control, findsOneWidget);
  await tester.ensureVisible(control);
  await tester.pump();
  expect(control.hitTestable(), findsOneWidget);
  await tester.tap(control.hitTestable());
  if (settle) await settleAccessScreen(tester);
}

class AccessApp {
  AccessApp._(this.tester, this.server);

  factory AccessApp.create(WidgetTester tester) {
    final dir = Directory.systemTemp.createTempSync(
      'connected-assistants-test-',
    );
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    final previousPreferences = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(
      () => SharedPreferencesAsyncPlatform.instance = previousPreferences,
    );
    final previousPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TestDirectories(dir.path);
    addTearDown(() => PathProviderPlatform.instance = previousPathProvider);
    const location = MethodChannel('flutter.baseflow.com/geolocator');
    final messenger = tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(location, (_) async => false);
    addTearDown(() => messenger.setMockMethodCallHandler(location, null));
    PackageInfo.setMockInitialValues(
      appName: 'Tentura',
      packageName: 'tentura',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    final app = AccessApp._(tester, GrantServer());
    addTearDown(() => dir.deleteSync(recursive: true));
    addTearDown(app.stop);
    return app;
  }

  final WidgetTester tester;
  final GrantServer server;
  RootRouter? _router;
  RootRouter get router => _router!;
  bool _initialized = false;

  Future<void> start({
    String path = kPathSignInMethods,
    Locale locale = const Locale('en'),
    List<Map<String, Object?>> grants = const [],
    NotificationRequests? notifications,
    PlatformRepositoryPort? platformRepository,
  }) async {
    grants.forEach(server.addGrant);
    await tester.runAsync(() async {
      final getIt = GetIt.I;
      _initialized = true;
      getIt
        ..registerSingleton<RealtimeSocketFactory>(NoopRealtimeSocketFactory())
        ..skipDoubleRegistration = true;
      if (platformRepository != null) {
        getIt.registerSingleton<PlatformRepositoryPort>(platformRepository);
      }
      if (notifications != null) {
        getIt
          ..registerSingleton<DirectNotificationProbePort>(notifications)
          ..registerSingleton<FcmService>(notifications);
      }
      try {
        await http.runWithClient(
          () => getIt
              .init(environment: 'dev')
              .timeout(const Duration(seconds: 15)),
          () => MockClient((request) async => server.respond(request)),
        );
      } finally {
        getIt.skipDoubleRegistration = false;
      }
      // Startup also fills the unrelated contact cache. Let it finish before
      // any test can unmount and close the database.
      final contacts = getIt<ContactsCase>();
      if (server.signedIn) await _waitForContacts(contacts);
      await getIt<SettingsCubit>().setIntroEnabled(false);
      getIt.pushNewScope(
        init: (scope) => scope.registerSingleton<CredentialsRepository>(
          _SignInMethods(),
        ),
      );
      _router = getIt<RootRouter>();
    });
    expect(
      GetIt.I<AuthCubit>().state.currentAccountId,
      server.signedIn ? _accountId : '',
    );
    final router = _router!;
    await tester.pumpWidget(
      MaterialApp.router(
        locale: locale,
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        routerConfig: router.config(
          deepLinkBuilder: (_) => DeepLink.path(path),
          includePrefixMatches: false,
        ),
        builder: (context, child) => MultiBlocProvider(
          providers: [
            BlocProvider.value(value: GetIt.I<ScreenCubit>()),
            BlocProvider.value(value: GetIt.I<AuthCubit>()),
            BlocProvider.value(value: GetIt.I<SettingsCubit>()),
            BlocProvider.value(value: GetIt.I<ProfileCubit>()),
            BlocProvider.value(value: GetIt.I<PresenceCubit>()),
          ],
          child: UiEffectHandler(
            effects: GetIt.I<UiEffectPort>(),
            child: TenturaResponsiveScope(child: child!),
          ),
        ),
      ),
    );
    await settleAccessScreen(tester);
  }

  Future<void> signInExisting() async {
    server.signedIn = false;
    await start(path: kPathSignIn);
    final auth = GetIt.I<AuthCubit>();
    expect(auth.state.currentAccountId, isEmpty);
    await tester.runAsync(
      () => http.runWithClient(() async {
        await auth
            .recoverAndSignIn(base64UrlEncode(List.filled(kSeedLength, 7)))
            .timeout(const Duration(seconds: 10));
        expect(auth.state.currentAccountId, _accountId);
        await _waitForContacts(GetIt.I<ContactsCase>());
      }, () => MockClient((request) async => server.respond(request))),
    );
    expect(server.mutations, contains('signIn'));
    expect(server.mutations, isNot(contains('signUp')));
    await router.replaceAll([const HomeRoute()]);
    await settleAccessScreen(tester);
  }

  static Future<void> _waitForContacts(ContactsCase contacts) async {
    if (contacts.nameOf(_contactId) == null) {
      await contacts.changes
          .firstWhere((_) => contacts.nameOf(_contactId) != null)
          .timeout(const Duration(seconds: 5));
    }
    await contacts.refresh().timeout(const Duration(seconds: 5));
  }

  /// Submit registration through the real cubit and Ferry GraphQL transport.
  Future<void> registerWithoutInvite() async {
    await tester.runAsync(
      () => http.runWithClient(
        () async {
          await GetIt.I<AuthCubit>()
              .signUp(
                displayName: 'Mira New Member',
                invitationCode: '',
                discoverability: false,
              )
              .timeout(const Duration(seconds: 10));
          expect(GetIt.I<AuthCubit>().state.currentAccountId, _accountId);
          await _waitForContacts(GetIt.I<ContactsCase>());
          final profile = GetIt.I<ProfileCubit>();
          if (profile.state.profile.id != _accountId) {
            await profile.stream
                .firstWhere((s) => s.profile.id == _accountId)
                .timeout(const Duration(seconds: 5));
          }
        },
        () => MockClient((request) async => server.respond(request)),
      ),
    );
    expect(server.mutations, contains('signUp'));
    expect(GetIt.I<AuthCubit>().state.currentAccountId, _accountId);
    await router.replaceAll([const HomeRoute()]);
    await settleAccessScreen(tester);
  }

  Future<void> stop() async {
    if (!_initialized) return;
    await tester.pumpWidget(const SizedBox.shrink());
    await settleAccessScreen(tester);
    await tester.runAsync(
      () => GetIt.I.reset().timeout(const Duration(seconds: 10)),
    );
    SharedPreferences.resetStatic();
    _initialized = false;
    _router = null;
  }
}

/// Records the browser-local display path and Firebase permission requests.
/// Push sends are observed separately at the HTTP peer.
final class NotificationRequests
    implements DirectNotificationProbePort, FcmService {
  final calls = <String>[];

  @override
  Future<void> show() async => calls.add('show local notification');

  @override
  Future<NotificationPermissions> requestPermission() async {
    calls.add('request push permission');
    return const NotificationPermissions(authorized: true);
  }

  @override
  Future<NotificationPermissionStatus> permissionStatus() async =>
      NotificationPermissionStatus.granted;

  @override
  Stream<String> get onTokenRefresh => const Stream.empty();

  @override
  Future<String?> getToken() async => null;
}

// Keep the existing REST-backed sign-in methods populated while exercising
// assistant grants through the production DI graph and the HTTP fixture.
class _SignInMethods extends Fake implements CredentialsRepository {
  @override
  Future<SignInMethods> fetchCredentials() async => const SignInMethods(
    credentials: [
      CredentialEntity(
        id: 'email-credential',
        type: CredentialTypes.emailOtp,
        identifier: credentialEmailAddress,
      ),
    ],
  );
}

class _TestDirectories extends PathProviderPlatform {
  _TestDirectories(this.path);

  final String path;

  @override
  Future<String> getTemporaryPath() async => path;

  @override
  Future<String> getApplicationDocumentsPath() async => path;
}

Map<String, Object?> assistantGrant({
  String id = grantId,
  String name = 'Claude',
  bool verified = true,
  bool revoked = false,
  int preapprovalCount = 0,
  DateTime? lastUsed,
  List<String> scopes = const [retainedScope, removableScope],
}) => {
  '__typename': 'AgentGrant',
  'id': id,
  'version': grantVersions.first,
  'clientName': name,
  'verified': verified,
  'scopes': scopes,
  'policy': {'__typename': 'AgentGrantPolicy', ...defaultPolicy},
  'createdAt': '2026-01-01T12:00:00Z',
  'lastUsedAt': lastUsed?.toUtc().toIso8601String(),
  'revoked': revoked,
  'preapprovalCount': preapprovalCount,
  'revokedAt': revoked ? '2026-01-02T12:00:00Z' : null,
};

/// Fakes the HTTP peer of the real app's GraphQL client. Operation aliases
/// and variable names are chosen by the app. Grant edits record server arguments;
/// the activity tests also check the variables sent on the wire.
class GrantServer {
  // Deliberately opaque: clients must echo the cursor, not derive it from a row.
  static const activityCursor = '41271dcc-0324-47e1-ba80-0ae4f332b95c';
  final _grants = <Map<String, Object?>>[];
  final updates = <Map<String, Object?>>[];
  final revocations = <Object?>[];
  final activityByGrant = <String, List<Map<String, Object?>>>{};
  // In the combined check, serve the unmodified pages from the server's
  // GraphQL endpoint instead of slicing a local list of operations.
  final capturedPages = <String?, Map<String, dynamic>>{};
  final activityReads = <Map<String, dynamic>>[];
  // Extra replies by root field name, for suites that drive other screens.
  final replies = <String, Object? Function()>{};
  final undoRequests = <Map<String, dynamic>>[];
  bool rejectUndo = false;
  bool agentApiAvailable = true;
  bool signedIn = true;
  List<Map<String, Object?>>? authoredRequests;
  final mutations = <String>[];
  bool returnNullEmailExplainerDismissal = false;
  int nullEmailExplainerReplies = 0;
  int notificationSends = 0;
  int reads = 0;
  List<Object?> lastReadVersions = const [];
  int _revision = 0;

  void editPolicyInAnotherTab(String id, Map<String, Object?> changes) {
    final grant = _grants.singleWhere((grant) => grant['id'] == id);
    _storePolicy(grant, {
      ...(grant['policy']! as Map<String, Object?>),
      ...changes,
    });
  }

  void _storePolicy(Map<String, Object?> grant, Map<String, Object?> policy) {
    grant['policy'] = {'__typename': 'AgentGrantPolicy', ...policy};
    grant['version'] = grantVersions[++_revision];
  }

  void addGrant(Map<String, Object?> grant) {
    _grants.add(Map.of(grant));
  }

  http.Response respond(http.Request request) {
    final path = request.url.path;
    if (path.endsWith('/session/access-token')) {
      if (!signedIn) {
        return http.Response(
          '{}',
          401,
          headers: {
            'content-type': 'application/json',
          },
        );
      }
      return _json(_session);
    }
    if (request.body.isEmpty) return _json({});

    final payload = jsonDecode(request.body) as Map<String, dynamic>;
    final document = parseString(payload['query'] as String);
    final operation = document.definitions
        .whereType<OperationDefinitionNode>()
        .singleWhere((op) => op.name?.value == payload['operationName']);
    final variables = (payload['variables'] as Map<String, dynamic>?) ?? {};
    final fields = operation.selectionSet.selections.whereType<FieldNode>();
    for (final field in fields) {
      if (operation.type == OperationType.mutation) {
        mutations.add(field.name.value);
      }
      switch (field.name.value) {
        case 'agentOperations':
          expect(operation.type, OperationType.query);
          expect(payload['operationName'], 'AgentOperations');
        case 'agentOperationUndo':
          expect(operation.type, OperationType.mutation);
          undoRequests.add(payload);
      }
    }
    try {
      return _json({
        'data': {
          for (final field in fields)
            (field.alias?.value ?? field.name.value):
                const {
                  'myAgentGrants',
                  'agentOperations',
                }.contains(field.name.value)
                ? _selectResponseFields(
                    _resolve(path, field, variables),
                    field.selectionSet,
                    document,
                  )
                : _resolve(path, field, variables),
        },
      });
    } on _AgentApiUnavailable {
      return _json({
        'data': null,
        'errors': [
          {'message': 'Cannot query field "myAgentGrants" on type "Query".'},
        ],
      });
    } on _StaleGrantVersion {
      return _json({
        'data': null,
        'errors': [
          {'message': 'The grant has changed since it was read.'},
        ],
      });
    } on _UndoRejected {
      return _json({
        'data': null,
        'errors': [
          {'message': 'This operation could not be undone.'},
        ],
      });
    }
  }

  // Return only fields the production query selects, so the fixture cannot
  // hide a missing field in the GraphQL document or its generated mapper.
  static Object? _selectResponseFields(
    Object? result,
    SelectionSetNode? selectionSet,
    DocumentNode document,
  ) {
    final fragments = {
      for (final fragment
          in document.definitions.whereType<FragmentDefinitionNode>())
        fragment.name.value: fragment.selectionSet,
    };

    Iterable<FieldNode> fields(SelectionSetNode set) sync* {
      for (final selection in set.selections) {
        switch (selection) {
          case FieldNode():
            yield selection;
          case InlineFragmentNode():
            yield* fields(selection.selectionSet);
          case FragmentSpreadNode():
            yield* fields(fragments[selection.name.value]!);
        }
      }
    }

    Object? select(Object? value, SelectionSetNode? set) {
      if (set == null || value == null) return value;
      if (value is List<Object?>) {
        return [for (final item in value) select(item, set)];
      }
      final object = value as Map<String, Object?>;
      return {
        for (final field in fields(set))
          (field.alias ?? field.name).value: select(
            object[field.name.value],
            field.selectionSet,
          ),
      };
    }

    return select(result, selectionSet);
  }

  Object? _resolve(String path, FieldNode field, Map<String, dynamic> vars) {
    final name = field.name.value;
    if (replies[name] case final reply?) return reply();
    switch (name) {
      case 'signUp':
        expect(signedIn, isFalse, reason: 'registration starts signed out');
        signedIn = true;
        return {'subject': _accountId, 'requestLapsed': false};
      case 'signIn':
        signedIn = true;
        return _session;
      case 'myAgentGrants':
        expect(path, kPathGraphQLEndpointV2);
        reads++;
        if (!agentApiAvailable) throw const _AgentApiUnavailable();
        lastReadVersions = [for (final grant in _grants) grant['version']];
        return _grants;
      case 'agentOperations':
        expect(path, kPathGraphQLEndpointV2);
        activityReads.add(vars);
        final args = _arguments(field, vars);
        final items = activityByGrant[args['grantId']] ?? [];
        final cursor = args['cursor'];
        if (capturedPages.isNotEmpty) {
          expect(activityByGrant, contains(args['grantId']));
          expect(capturedPages, contains(cursor));
          return capturedPages[cursor];
        }
        expect(cursor, anyOf(isNull, activityCursor));
        final offset = cursor == null ? 0 : 50;
        return {
          '__typename': 'AgentOperationPage',
          'items': items.skip(offset).take(50).toList(),
          'nextCursor': items.length > offset + 50 ? activityCursor : null,
        };
      case 'agentOperationUndo':
        expect(path, kPathGraphQLEndpointV2);
        final id = _arguments(field, vars)['id'];
        if (!rejectUndo) {
          for (final items in activityByGrant.values) {
            for (final row in items) {
              if (row['id'] == id &&
                  row['undoable'] == true &&
                  row['undone'] == false) {
                row['undone'] = true;
                return true;
              }
            }
          }
        }
        throw const _UndoRejected();
      case 'fcmSendTestNotification':
        notificationSends++;
        return {
          '__typename': 'v2_FcmTestSendResult',
          'ok': true,
          'devices': 0,
          'sent': 0,
          'mock': true,
          'reason': null,
        };
      case 'agentGrantUpdate':
        expect(path, kPathGraphQLEndpointV2);
        final args = _arguments(field, vars);
        updates.add(args);
        final grant = _grants.singleWhere((grant) => grant['id'] == args['id']);
        if (args['version'] != grant['version']) {
          throw const _StaleGrantVersion();
        }
        grant['scopes'] = args['scopes'];
        _storePolicy(grant, args['policy']! as Map<String, Object?>);
        return true;
      case 'agentGrantRevoke':
        expect(path, kPathGraphQLEndpointV2);
        final id = _arguments(field, vars)['id'];
        revocations.add(id);
        _grants.singleWhere((grant) => grant['id'] == id)
          ..['revoked'] = true
          ..['revokedAt'] = DateTime.now().toUtc().toIso8601String();
        return true;
      case 'user_by_pk':
        return {
          '__typename': 'user',
          'id': _accountId,
          'created_at': '2026-01-01T12:00:00Z',
          'display_name': 'Mira',
          'handle': 'mira',
          'description': '',
          'my_vote': 0,
          'trusts_viewer': false,
          'is_mutual_friend': false,
          'image': null,
          'scores': <Object>[],
          'user_presence': null,
          'user_availability': null,
        };
      case 'myContacts':
        return [
          {
            'subjectId': _contactId,
            'contactName': 'A contact',
            'updatedAt': '2026-01-01T12:00:00Z',
          },
        ];
      case 'noisyWallEnabled':
      case 'emailDiscoverability':
        return false;
      case 'emailDiscoverabilityExplainerDismissed':
        if (returnNullEmailExplainerDismissal) {
          // Reproduce the original wire response: a complete HTTP reply with
          // null for a non-nullable field, not a held network request.
          nullEmailExplainerReplies++;
          return null;
        }
        return false;
      case 'beacon' when authoredRequests != null:
        return switch (field.alias?.value) {
          'authoredNonArchived' => authoredRequests,
          'obligationBeacons' => <Object>[],
          _ => null,
        };
      case 'beacon_help_offer'
          when authoredRequests != null &&
              field.alias?.value == 'helpOfferedNonArchived':
      case 'beacon_archived'
          when authoredRequests != null &&
              field.alias?.value == 'archivedIdHints':
      case 'myWorkAttention' ||
              'myWorkLastActivityEvent' ||
              'InboxRoomContextBatch' ||
              'beaconDisplayStatuses'
          when authoredRequests != null:
        return <Object>[];
      case 'liveObligationBeacons':
        return <String>[];
      case '__typename':
        return path == kPathGraphQLEndpointV2 ? 'Query' : 'query_root';
      default:
        return null;
    }
  }

  static Map<String, Object?> _arguments(
    FieldNode field,
    Map<String, dynamic> vars,
  ) => {
    for (final arg in field.arguments) arg.name.value: _value(arg.value, vars),
  };

  static Object? _value(ValueNode node, Map<String, dynamic> vars) =>
      switch (node) {
        VariableNode(:final name) => vars[name.value],
        StringValueNode(:final value) => value,
        IntValueNode(:final value) => int.parse(value),
        NullValueNode() => null,
        ListValueNode(:final values) => [
          for (final item in values) _value(item, vars),
        ],
        ObjectValueNode(:final fields) => {
          for (final field in fields)
            field.name.value: _value(field.value, vars),
        },
        _ => throw StateError('Unexpected grant argument: ${node.runtimeType}'),
      };

  static const _session = <String, Object?>{
    'subject': _accountId,
    'access_token': 'test-token',
    'expires_in': 3600,
  };

  static http.Response _json(Map<String, Object?> payload) => http.Response(
    jsonEncode(payload),
    200,
    headers: {'content-type': 'application/json'},
  );
}

class _StaleGrantVersion implements Exception {
  const _StaleGrantVersion();
}

class _UndoRejected implements Exception {
  const _UndoRejected();
}

class _AgentApiUnavailable implements Exception {
  const _AgentApiUnavailable();
}
