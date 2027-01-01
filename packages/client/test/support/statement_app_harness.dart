// The production DI graph over a fake GraphQL peer, for statement tests.
//
// Nothing between the HTTP response and the screen is replaced: the real
// Ferry client, mappers, repositories, session state, cubits and
// `ProfileViewScreen` run. Only the transport, the realtime source and the
// platform plugins are faked.
//
// Statement classes are looked up in GetIt by the members they offer, not
// imported, so these suites compile (and fail on the missing behaviour)
// before the feature exists. The members are the contract:
//
// * [StatementApp.operations]: one eager singleton with a method per GraphQL
//   operation. The name is the operation name without `statement`
//   (`statementOwnList` is `ownList`). Parameters are named exactly like the
//   GraphQL arguments and take the wire strings. A result has one getter per
//   selected field, named like the field; an enum's `name` is its wire value
//   and a date may be a `DateTime` or an ISO string.
// * [StatementApp.session]: one eager singleton that holds the signed-in
//   account's own statements and reviews and follows account changes by
//   itself, starting from its constructor: `ownStatements`, `reviews`,
//   `refreshOwnStatements()`, `refreshReviews()`,
//   `withdraw(statementId:)`, `decide(revisionId:, decision:, note:)`,
//   `newSubmission(subjectId:, text:, requestId:)`, which returns an object
//   that keeps its submission key, and `submit(submission)`.
//
// A failure is thrown to the caller.

// The contract above is only checked at run time.
// ignore_for_file: avoid_dynamic_calls

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ferry/ferry.dart'
    show FetchPolicy, JsonOperationRequest, OperationRequest;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:gql_exec/gql_exec.dart' show Operation;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
// Redirect the federated path provider to this test's temporary directory.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
// The federated plugin provides an in-memory backend for widget tests.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// Its platform store is replaced together with the backend.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:tentura/app/app.dart';
import 'package:tentura/app/di/di_current.config.dart';
import 'package:tentura/app/router/root_router.dart' show RootRouter;
import 'package:tentura/data/service/remote_api_service.dart'
    show RealtimeSocketFactory, RemoteApiService;
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/port/realtime_sync_port.dart';
import 'package:tentura/features/auth/domain/port/auth_local_repository_port.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile/ui/screen/profile_screen.dart';
import 'package:tentura/features/profile_view/ui/screen/profile_view_screen.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../data/service/_session_account_test_harness.dart'
    show NoopRealtimeSocketFactory;
import 'mock_stack_router_scope.dart';
import 'profile_reach_wire.dart';
import 'test_realtime_sync.dart';

/// The two accounts of this device, and the people they read about.
const accountA = Profile(id: 'Uaccount0000a', displayName: 'Vera Account');
const accountB = Profile(id: 'Uaccount0000b', displayName: 'Boris Account');
const alex = Profile(
  id: 'Ualex00000001',
  displayName: 'Alex Stone',
  myVote: 1,
  isMutualFriend: true,
  score: 1,
  rScore: 1,
);
const maria = Profile(id: 'Umaria0000001', displayName: 'Maria Novak');

const _contactId = 'Ucontact00001';

/// Wide enough for a phone layout, tall enough that no sliver is off screen.
const tallPhone = Size(375, 3000);
const smallPhone = Size(375, 667);

typedef StatementCall = ({
  String path,
  String field,
  Map<String, Object?> args,
  String account,
  String body,
});

typedef Outcome = ({Object? value, Object? error});

/// One root field of a request, for answers that depend on its variables.
typedef PeerRequest = ({
  String account,
  FieldNode field,
  Map<String, dynamic> variables,
});

/// A GraphQL error with the server's numeric exception [code].
final class PeerRejection implements Exception {
  const PeerRejection(this.code);
  final int code;
}

/// The server lost the connection before it answered.
Never connectionLost(StatementCall _) =>
    throw http.ClientException('Connection reset by peer');

/// Fakes the server. Requests are routed by the root field they select, so
/// the client is free to name its operations and variables.
class StatementPeer {
  /// Answers a request in the peer's place when it returns a response; lets a
  /// suite add routes or break one without another fake server.
  FutureOr<http.Response?> Function(http.Request)? intercept;

  /// The account behind the shared session cookie.
  String session = accountA.id;

  final people = {
    for (final person in [accountA, accountB, alex, maria]) person.id: person,
  };

  /// Every `statement*` and `feedbackPrompt*` root field the client asked for,
  /// in order.
  final calls = <StatementCall>[];

  /// Answers by root field. A list operation without one answers `[]`.
  final answers = <String, FutureOr<Object?> Function(StatementCall)>{};

  /// Answers, by root field, that replace what the rest of the client reads.
  /// A function is asked with the ID of the calling account, or with the
  /// whole [PeerRequest]; the latter may take its time or reject the request.
  final surroundings = <String, Object?>{};

  List<StatementCall> callsTo(String field) => [
    for (final call in calls)
      if (call.field == field) call,
  ];

  Future<http.Response> respond(http.Request request) async {
    // A server takes real time, whatever the clock of the test says. An
    // instant answer finds the client still joining an equal read, and is lost.
    await Zone.root.run(
      () => Future<void>.delayed(const Duration(milliseconds: 1)),
    );
    if (await intercept?.call(request) case final response?) return response;
    final path = request.url.path;
    if (path.endsWith('/session/access-token')) {
      return _json({
        'subject': session,
        'access_token': 'token-$session',
        'expires_in': 3600,
      });
    }
    if (!path.endsWith('/graphql') || request.body.isEmpty) return _json({});

    final payload = jsonDecode(request.body) as Map<String, dynamic>;
    final variables =
        (payload['variables'] as Map<String, dynamic>?) ?? const {};
    final document = parseString(payload['query'] as String);
    final operation = document.definitions
        .whereType<OperationDefinitionNode>()
        .singleWhere((op) => op.name?.value == payload['operationName']);
    final data = <String, Object?>{
      '__typename': operation.type == OperationType.mutation
          ? 'Mutation'
          : 'Query',
    };
    try {
      for (final field
          in operation.selectionSet.selections.whereType<FieldNode>()) {
        final name = field.name.value;
        if (name == '__typename') continue;
        final Object? answer;
        if (name.startsWith('statement') || name.startsWith('feedbackPrompt')) {
          final call = (
            path: path,
            field: name,
            args: _arguments(field, variables),
            account: _accountOf(request),
            body: request.body,
          );
          calls.add(call);
          final reply = answers[name];
          answer = reply != null
              ? await reply(call)
              : name.endsWith('List') || name == 'statementSharedRequests'
              ? const <Object?>[]
              : true;
        } else {
          answer = switch (surroundings[name]) {
            final Object? Function(String accountId) of => of(
              _accountOf(request),
            ),
            final FutureOr<Object?> Function(PeerRequest request) of =>
              await of((
                account: _accountOf(request),
                field: field,
                variables: variables,
              )),
            null when !surroundings.containsKey(name) => _surroundings(
              name,
              variables,
            ),
            final value => value,
          };
        }
        data[(field.alias ?? field.name).value] = _select(
          answer,
          field.selectionSet,
          document,
        );
      }
    } on PeerRejection catch (rejection) {
      return _json({
        'data': null,
        'errors': [
          {
            'message': 'error ${rejection.code}',
            'extensions': {'code': '${rejection.code}'},
          },
        ],
      });
    }
    return _json({'data': data});
  }

  static String _accountOf(http.Request request) =>
      (request.headers['authorization'] ?? '').replaceFirst(
        'Bearer token-',
        '',
      );

  /// What the rest of the signed-in client reads.
  Object? _surroundings(String field, Map<String, dynamic> variables) =>
      switch (field) {
        'user_by_pk' => _person(variables['id']),
        'user' => [
          for (final id in people.keys)
            if (jsonEncode(variables).contains(id)) _person(id),
        ],
        'dashboardFriends' => const {
          '__typename': 'v2_DashboardFriendsPage',
          'people': <Object?>[],
          'continuation': null,
        },
        'dashboardResults' => const {
          '__typename': 'v2_DashboardResultsPage',
          'results': <Object?>[],
          'continuation': null,
        },
        'constellationFieldEvents' => const {
          '__typename': 'v2_ConstellationFieldEvents',
          'capped': false,
          'events': <Object?>[],
        },
        'myContacts' => [
          {
            'subjectId': _contactId,
            'contactName': 'A contact',
            'updatedAt': '2026-01-01T12:00:00Z',
          },
        ],
        'personCapabilityCues' => {
          '__typename': 'v2_v2_PersonCapabilityCuesPayload',
          'privateLabels': <String>[],
          'forwardReasonsByMe': <Object>[],
          'commitRoles': <Object>[],
          'closeAckByMe': <Object>[],
          'closeAckAboutMe': <Object>[],
          'viewerVisible': <Object>[],
        },
        'personTagSuggestionState' => {
          '__typename': 'v2_PersonTagSuggestionState',
          'canSuggest': false,
          'disabled': true,
          'silencedUntil': null,
        },
        'personTagsOf' => {
          '__typename': 'v2_PersonTagsOf',
          'own': <String>[],
          'auto': <Object>[],
        },
        'fieldHiddenItems' ||
        'subjectiveTags' ||
        'personSharedContexts' ||
        'mutualFriends' ||
        'personTags' ||
        'personAutoTags' ||
        'personTagMemberships' ||
        'beacon_forward_edge' ||
        'beacon' ||
        'liveObligationBeacons' => const <Object?>[],
        'noisyWallEnabled' ||
        'emailDiscoverability' ||
        'emailDiscoverabilityExplainerDismissed' => false,
        _ => null,
      };

  Object? _person(Object? id) => switch (people[id]) {
    final person? => profileReachWire(person)['user_by_pk'],
    null => null,
  };

  static Map<String, Object?> _arguments(
    FieldNode field,
    Map<String, dynamic> variables,
  ) => {
    for (final argument in field.arguments)
      argument.name.value: switch (argument.value) {
        VariableNode(:final name) => variables[name.value],
        StringValueNode(:final value) => value,
        NullValueNode() => null,
        final other => throw StateError('Unexpected argument $other'),
      },
  };

  /// Only the fields the client selected, so a fixture cannot hide a field
  /// that is missing from the document.
  static Object? _select(
    Object? value,
    SelectionSetNode? selection,
    DocumentNode document,
  ) {
    final fragments = {
      for (final fragment
          in document.definitions.whereType<FragmentDefinitionNode>())
        fragment.name.value: fragment.selectionSet,
    };

    Object? select(Object? value, SelectionSetNode? set) {
      if (value == null || set == null) return value;
      if (value is List) return [for (final item in value) select(item, set)];
      final object = value as Map;
      final result = <String, Object?>{};
      void collect(SelectionSetNode set) {
        for (final node in set.selections) {
          switch (node) {
            case FieldNode():
              result[(node.alias ?? node.name).value] = select(
                object[node.name.value],
                node.selectionSet,
              );
            case InlineFragmentNode():
              collect(node.selectionSet);
            case FragmentSpreadNode():
              collect(fragments[node.name.value]!);
          }
        }
      }

      collect(set);
      return result;
    }

    return select(value, selection);
  }

  static http.Response _json(Map<String, Object?> body) => http.Response(
    jsonEncode(body),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
}

/// Declares a widget test that runs [body] in the signed-in app of
/// [accountA]. [arrange] prepares the server before the app signs in.
void statementTest(
  String description,
  Future<void> Function(WidgetTester tester, StatementApp app) body, {
  void Function(StatementApp app)? arrange,
  void Function(Directory directory)? beforeStartup,
  bool signedIn = true,
}) => testWidgets(description, (tester) async {
  final app = StatementApp._(tester);
  arrange?.call(app);
  await http.runWithClient(() async {
    try {
      await app._start(beforeStartup, signedIn);
      await body(tester, app);
    } on Object {
      // Report the failure of the test, not that of the clean-up after it.
      await app._stop().then<void>((_) {}, onError: (_) {});
      rethrow;
    }
    await app._stop();
  }, () => MockClient(app.peer.respond));
});

class StatementApp {
  StatementApp._(this._tester);

  final WidgetTester _tester;
  final peer = StatementPeer();
  final realtime = TestRealtimeSyncPort();

  /// Puts what an earlier version of the app left on the device into the
  /// empty documents directory [path] and the preferences, before the app
  /// starts.
  Future<void> Function(String path)? restoreDevice;
  bool _started = false;

  /// The typed statement operations; see the contract at the top.
  dynamic get operations => _registered('typed statement operations', [
    (it) => it.profileList,
    (it) => it.ownList,
    (it) => it.reviewList,
    (it) => it.sharedRequests,
    (it) => it.responseReport,
  ]);

  /// The account-bound statement state; see the contract at the top.
  dynamic get session => _registered('account-bound statement state', [
    (it) => it.ownStatements,
    (it) => it.reviews,
    (it) => it.refreshOwnStatements,
    (it) => it.refreshReviews,
  ]);

  static Object _registered(
    String what,
    List<Object? Function(dynamic)> members,
  ) {
    bool offers(Object candidate) {
      try {
        return members.every((member) => member(candidate) != null);
      } on Object {
        return false;
      }
    }

    for (final candidate in GetIt.I.findAll<Object>(inAllScopes: true)) {
      if (offers(candidate)) return candidate;
    }
    fail('The production DI graph provides no $what.');
  }

  Future<void> _start(
    void Function(Directory)? beforeStartup,
    bool signedIn,
  ) async {
    _tester.view
      ..devicePixelRatio = 1
      ..physicalSize = tallPhone;
    addTearDown(_tester.view.reset);
    final directory = Directory.systemTemp.createTempSync('statement-app-');
    addTearDown(() => directory.deleteSync(recursive: true));
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    final preferences = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = preferences);
    final paths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Directories(directory.path);
    addTearDown(() => PathProviderPlatform.instance = paths);
    if (restoreDevice case final restore?) {
      await valueOf(() async {
        await restore(directory.path);
        return null;
      });
    }
    const location = MethodChannel('flutter.baseflow.com/geolocator');
    final messenger = _tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(location, (_) async => false);
    addTearDown(() => messenger.setMockMethodCallHandler(location, null));

    beforeStartup?.call(directory);
    _started = true;
    await valueOf(() async {
      final getIt = GetIt.I
        ..registerSingleton<RealtimeSocketFactory>(NoopRealtimeSocketFactory())
        ..registerSingleton<RealtimeSyncPort>(realtime)
        ..skipDoubleRegistration = true;
      try {
        await getIt.init(environment: 'dev');
      } finally {
        getIt.skipDoubleRegistration = false;
      }
      if (signedIn) await _contactsLoaded();
      return null;
    });
    expect(
      GetIt.I<AuthCubit>().state.currentAccountId,
      signedIn ? accountA.id : isEmpty,
    );
  }

  /// The contact cache is filled at sign-in; the database must not be closed
  /// under it.
  static Future<void> _contactsLoaded() async {
    final contacts = GetIt.I<ContactsCase>();
    if (contacts.nameOf(_contactId) == null) {
      await contacts.changes.firstWhere(
        (_) => contacts.nameOf(_contactId) != null,
      );
    }
    await contacts.refresh();
  }

  Future<void> _stop() async {
    if (!_started) return;
    _started = false;
    await _tester.pumpWidget(const SizedBox.shrink());
    await settle();
    // A subscription that a widget made ends on a turn of the test's own
    // clock, so the disposal needs frames to finish.
    await _runWithFrames(GetIt.I.reset);
    await _runWithFrames(realtime.dispose);
    SharedPreferences.resetStatic();
  }

  Future<void> _runWithFrames(Future<void> Function() action) async {
    var done = false;
    await begin(() => action().whenComplete(() => done = true));
    for (var attempt = 0; attempt < 200 && !done; attempt++) {
      await settle(rounds: 1);
    }
  }

  /// Runs [action] with real I/O and reports what it returned or threw.
  Future<Outcome> run(Future<Object?> Function() action) async {
    Outcome outcome = (value: null, error: null);
    await _tester.runAsync(() async {
      try {
        final value = await action().timeout(const Duration(seconds: 30));
        outcome = (value: value, error: null);
      } on Object catch (error) {
        outcome = (value: null, error: error);
      }
    });
    return outcome;
  }

  /// The result of an [action] that must succeed.
  Future<Object?> valueOf(Future<Object?> Function() action) async {
    final outcome = await run(action);
    expect(outcome.error, isNull);
    return outcome.value;
  }

  /// The failure of an [action] that must not succeed.
  Future<Object> failureOf(Future<Object?> Function() action) async {
    final outcome = await run(action);
    expect(outcome.error, isNotNull, reason: 'Reported as done');
    expect(
      outcome.error,
      isNot(isA<NoSuchMethodError>()),
      reason: 'The operation itself must exist',
    );
    return outcome.error!;
  }

  /// Starts [action] and leaves it running.
  Future<void> begin(Future<Object?> Function() action) async {
    await _tester.runAsync(() async {
      unawaited(action().then<void>((_) {}, onError: (_) {}));
    });
    await settle(rounds: 3);
  }

  /// Lets I/O, debounce timers and frames run for a bounded while.
  Future<void> settle({int rounds = 12}) async {
    for (var round = 0; round < rounds; round++) {
      for (var turn = 0; turn < 3; turn++) {
        await _tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 4)),
        );
        await _tester.pump();
        // A read that equals one under way joins it on a real turn. It must
        // have joined before an answer comes or the clock moves: the client
        // gives the earlier read up by the clock, and would wait for ever.
        await _tester.runAsync(() async {});
        await _tester.pump();
      }
      await _tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> until(String reason, bool Function() condition) async {
    for (var attempt = 0; attempt < 60; attempt++) {
      if (condition()) return;
      await settle(rounds: 1);
    }
    fail('Never happened: $reason');
  }

  /// Starts the whole app on the address [path], once per test.
  Future<void> openAt(
    String path, {
    Locale locale = const Locale('en'),
  }) async {
    await valueOf(() async {
      final settings = GetIt.I<SettingsCubit>();
      await settings.setIntroEnabled(false);
      await settings.setLocalePreference(locale.languageCode);
      return null;
    });
    _tester.platformDispatcher.defaultRouteNameTestValue = path;
    addTearDown(_tester.platformDispatcher.clearDefaultRouteNameTestValue);
    await _tester.pumpWidget(const App());
    await settle();
  }

  /// The platform hands the running app a link to [path].
  Future<void> followLink(String path) async {
    await _tester.binding.handlePushRoute(path);
    await settle();
  }

  /// The system's Back.
  Future<void> goBack() async {
    await _tester.binding.handlePopRoute();
    await settle();
  }

  /// The path of the page that [openAt] has led to.
  String get address => Uri.parse(GetIt.I<RootRouter>().currentUrl).path;

  Future<void> openPeople(Widget list, {required Locale locale}) => _open(
    (_) => MultiBlocProvider(
      providers: [
        BlocProvider(create: (_) => ScreenCubit.local()),
        BlocProvider.value(value: GetIt.I<PresenceCubit>()),
      ],
      child: Scaffold(body: SingleChildScrollView(child: list)),
    ),
    shown: alex,
    locale: locale,
  );

  /// Opens the production screen of another person's profile.
  Future<void> openProfile({
    Profile subject = alex,
    Locale locale = const Locale('en'),
  }) => _open(
    ProfileViewScreen(id: subject.id).wrappedRoute,
    shown: subject,
    locale: locale,
  );

  /// Opens the production screen of the signed-in account's own profile.
  Future<void> openOwnProfile({
    Profile account = accountA,
    Locale locale = const Locale('en'),
  }) => _open(
    const ProfileScreen().wrappedRoute,
    shown: account,
    locale: locale,
  );

  Future<void> _open(
    WidgetBuilder screen, {
    required Profile shown,
    required Locale locale,
  }) async {
    await closeProfile();
    await _tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        locale: locale,
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        builder: (context, child) => MultiBlocProvider(
          providers: [
            BlocProvider<AuthCubit>.value(value: GetIt.I<AuthCubit>()),
            BlocProvider<SettingsCubit>.value(value: GetIt.I<SettingsCubit>()),
            BlocProvider<ProfileCubit>.value(value: GetIt.I<ProfileCubit>()),
          ],
          child: TenturaResponsiveScope(child: child!),
        ),
        home: wrapWithMockStackRouter(Builder(builder: screen)),
      ),
    );
    await until(
      'the profile of ${shown.displayName} is on screen',
      () => find
          .textContaining(shown.displayName, findRichText: true)
          .evaluate()
          .isNotEmpty,
    );
    await settle();
  }

  Future<void> closeProfile() async {
    await _tester.pumpWidget(const SizedBox.shrink());
    await settle(rounds: 3);
  }

  /// Another account signs in on this device.
  Future<void> switchTo(Profile account) async {
    peer.session = account.id;
    await valueOf(() async {
      await GetIt.I<AuthLocalRepositoryPort>().addSessionAccount(account.id);
      await GetIt.I<AuthCase>().signIn(userId: account.id);
      return null;
    });
    await settle();
    expect(GetIt.I<AuthCubit>().state.currentAccountId, account.id);
  }

  Future<void> signOut() async {
    await valueOf(GetIt.I<AuthCubit>().signOut);
    await settle();
    expect(GetIt.I<AuthCubit>().state.currentAccountId, isEmpty);
  }

  /// What the shared Ferry client has cached for a request it sent, or null.
  ///
  /// The very document and variables of [call] are looked up, so an answer
  /// that the client stored under them is found whatever they look like.
  /// Ferry keeps mutations the same way, with their arguments in the key.
  Future<Object?> cachedAnswerTo(StatementCall call) =>
      _repeat(call, FetchPolicy.CacheOnly);

  /// Sends [call] again in a way that does store the answer.
  Future<Object?> storeAnswerTo(StatementCall call) =>
      _repeat(call, FetchPolicy.NetworkOnly);

  /// Everything the shared Ferry client holds, keys and values, as text.
  ///
  /// The client keeps its cache private. But any cache lookup listens to the
  /// store, and the store hands each listener its entire contents before they
  /// are narrowed down to the entity asked for. A zone around one lookup sees
  /// that, and the optimistic patches next to it.
  Future<String> sharedCacheContents() async {
    final contents = <String>{};
    await valueOf(
      () => runZoned(
        () => GetIt.I<RemoteApiService>()
            .request(
              JsonOperationRequest(
                operation: Operation(
                  document: parseString('query CacheScan { __typename }'),
                  operationName: 'CacheScan',
                ),
                fetchPolicy: FetchPolicy.CacheOnly,
                vars: const {},
              ),
            )
            .first,
        zoneSpecification: ZoneSpecification(
          runUnary: <R, T>(self, parent, zone, action, argument) {
            if (argument is Map<String, Map<String, dynamic>?> ||
                argument
                    is Map<
                      OperationRequest,
                      Map<String, Map<String, dynamic>?>
                    >) {
              contents.add('$argument');
            }
            return parent.runUnary(zone, action, argument);
          },
        ),
      ),
    );
    expect(contents, isNotEmpty, reason: 'The store was not seen');
    return contents.join('\n');
  }

  Future<Object?> _repeat(StatementCall call, FetchPolicy policy) => valueOf(
    () async {
      final sent = jsonDecode(call.body) as Map<String, dynamic>;
      final response = await GetIt.I<RemoteApiService>()
          .request(
            JsonOperationRequest(
              operation: Operation(
                document: parseString(sent['query'] as String),
                operationName: sent['operationName'] as String?,
              ),
              fetchPolicy: policy,
              vars: (sent['variables'] as Map<String, dynamic>?) ?? const {},
            ),
          )
          .first;
      return response.data;
    },
  );
}

class _Directories extends PathProviderPlatform {
  _Directories(this.path);

  final String path;

  @override
  Future<String> getTemporaryPath() async => path;

  @override
  Future<String> getApplicationDocumentsPath() async => path;
}

/// Reads [field] of a statement domain value, in its wire form.
Object? wireField(dynamic value, String field) {
  final Object? read = switch (field) {
    'id' => value.id,
    'title' => value.title,
    'statementId' => value.statementId,
    'revisionId' => value.revisionId,
    'authorId' => value.authorId,
    'subjectId' => value.subjectId,
    'text' => value.text,
    'status' => value.status,
    'submittedAt' => value.submittedAt,
    'expiresAt' => value.expiresAt,
    'requestId' => value.requestId,
    'requestTitle' => value.requestTitle,
    'decision' => value.decision,
    'note' => value.note,
    'receipt' => value.receipt,
    _ => throw ArgumentError.value(field, 'field'),
  };
  if (read is Enum) return read.name;
  if (read is DateTime) return read.toUtc();
  if (read is String && field.endsWith('At')) {
    return DateTime.parse(read).toUtc();
  }
  return read;
}

List<Object?> wireFields(Object? values, String field) => [
  for (final value in values! as Iterable<dynamic>) wireField(value, field),
];

Map<String, Object?> profileRow(
  String id, {
  required Profile author,
  required String text,
  Profile subject = alex,
  String? requestId,
  String? requestTitle,
}) => {
  '__typename': 'v2_ProfileStatement',
  'statementId': 'S-$id',
  'revisionId': 'R-$id',
  'authorId': author.id,
  'subjectId': subject.id,
  'text': text,
  'requestId': requestId,
  'requestTitle': requestTitle,
};

Map<String, Object?> reviewRow(
  String id, {
  required String text,
  Profile author = maria,
  Profile subject = accountA,
  String? decision,
}) => {
  ...profileRow(id, author: author, subject: subject, text: text),
  '__typename': 'v2_StatementReview',
  'decision': decision,
};

Map<String, Object?> ownRow(
  String id, {
  required String text,
  Profile subject = alex,
  String status = 'submitted',
}) => {
  '__typename': 'v2_OwnStatement',
  'statementId': 'S-$id',
  'revisionId': 'R-$id',
  'subjectId': subject.id,
  'text': text,
  'status': status,
  'submittedAt': '2026-12-20T10:00:00.000Z',
  'expiresAt': null,
  'requestId': null,
  'requestTitle': null,
};

/// Answers every read of published statements from [rows], the statements by
/// and about anybody. Like the server, it gives the caller nothing about
/// themselves in the profile reads, but in their own lists.
void servePublished(
  StatementPeer peer,
  List<Map<String, Object?>> Function() rows, {
  required PeerRejection notFound,
}) {
  List<Map<String, Object?>> discovered(StatementCall call) => [
    for (final row in rows())
      if (row['subjectId'] != call.account) row,
  ];
  peer.answers.addAll({
    'statementProfileList': (call) => [
      for (final row in discovered(call))
        if (row['subjectId'] == call.args['subjectId']) row,
    ],
    'statementProfileDetail': (call) => discovered(call).firstWhere(
      (row) => row['revisionId'] == call.args['revisionId'],
      orElse: () => throw notFound,
    ),
    'statementOwnList': (call) => [
      for (final row in rows())
        if (row['authorId'] == call.account)
          {
            ...row,
            '__typename': 'v2_OwnStatement',
            'status': row['subjectId'] == call.account
                ? 'published'
                : 'submitted',
            'submittedAt': '2026-12-20T10:00:00.000Z',
            'expiresAt': null,
          },
    ],
    'statementReviewList': (call) => [
      for (final row in rows())
        if (row['subjectId'] == call.account && row['authorId'] != call.account)
          {
            ...row,
            '__typename': 'v2_StatementReview',
            'decision': 'approved',
          },
    ],
  });
}

Map<String, Object?> receiptRow(String id, {Profile subject = alex}) => {
  '__typename': 'v2_StatementReceipt',
  'statementId': 'S-$id',
  'revisionId': 'R-$id',
  'subjectId': subject.id,
  'receipt': 'submitted',
  'submittedAt': '2026-12-20T10:00:00.000Z',
  'expiresAt': null,
};
