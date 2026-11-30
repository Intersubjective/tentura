@TestOn('vm')
library;

import 'dart:convert';

import 'package:ferry/ferry.dart' show JsonOperationRequest;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:gql_exec/gql_exec.dart' show Operation;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logging/logging.dart';
import 'package:tentura/app/app.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/data/service/remote_api_client/remote_request_client.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/port/platform_repository_port.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/domain/port/auth_remote_repository_port.dart';
import 'package:tentura/features/auth/domain/use_case/account_case.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/auth/ui/bloc/register_invite_cubit.dart';
import 'package:tentura/features/auth/ui/screen/auth_register_screen.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/invitation/domain/entity/invite_preview.dart';
import 'package:tentura/features/invitation/domain/port/invitation_accept_port.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/bloc/app_update_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/realtime_status_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_bus.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/phone_surface.dart';
import '../../support/test_realtime_sync.dart';
import '../auth/auth_test_helpers.dart';

const _env = Env(needInviteCode: true);
const _invite = 'I806d29daebbe';
const _viewer = 'Uviewer000001';
const _profile = 'Signed-in profile';
const _heading = '2 people already had you on their map';
const _proposal = 'Is this you?';
const _accept = "That's me";
const _reject = 'Not me';
const _continue = 'Continue';
const _remove = "Remove me from everyone's maps";
const _firstProposal = 'LP000000000001';
const _secondProposal = 'LP000000000002';
const _answerField = 'phantomLinkProposalAnswer';
const _removeField = 'phantomLinkProposalRemoveMe';
const _publicCopy = [_heading, _proposal, _accept, _reject, _continue, _remove];
final _privateTerm = RegExp('phantom|фантом', caseSensitive: false);

void main() {
  testWidgets('Signup shows the number and names of people who mapped you', (
    tester,
  ) async {
    final server = _ReviewServer(
      owners: {'U000000000001': 'Vadim', 'U000000000002': 'Ivan'},
    );
    await _signUp(tester, server, (_) async {
      expect(find.text(_heading, findRichText: true), findsOneWidget);
      expect(find.text('Vadim', findRichText: true), findsOneWidget);
      expect(find.text('Ivan', findRichText: true), findsOneWidget);
      expect(server.mutations, isEmpty);
    });
  });

  testWidgets(
    'Signup shows the person asking for confirmation and both answers',
    (
      tester,
    ) async {
      final server = _ReviewServer(proposals: {_firstProposal: 'Vadim'});
      await _signUp(tester, server, (_) async {
        _expectProposals(['Vadim']);
        expect(find.text(_accept), findsOneWidget);
        expect(find.text(_reject), findsOneWidget);
        expect(server.mutations, isEmpty);
      });
    },
  );

  for (final (label, confirm) in [(_accept, true), (_reject, false)]) {
    testWidgets(
      '$label sends one answer for the selected proposal and clears it',
      (
        tester,
      ) async {
        final server = _ReviewServer(proposals: {_firstProposal: 'Vadim'});
        await _signUp(tester, server, (_) async {
          _expectProposals(['Vadim']);
          await _tap(tester, find.text(label));
          expect(server.mutations.map((call) => call.$1), [_answerField]);
          expect(server.mutations.single.$2, {
            'id': _firstProposal,
            'confirm': confirm,
          });
          expect(find.text(_proposal, findRichText: true), findsNothing);
          expect(find.text('Vadim', findRichText: true), findsNothing);
        });
      },
    );
  }

  testWidgets('Continue opens the profile and leaves both proposals pending', (
    tester,
  ) async {
    final server = _ReviewServer(
      proposals: {_firstProposal: 'Vadim', _secondProposal: 'Ivan'},
    );
    await _signUp(tester, server, (remote) async {
      _expectProposals(['Vadim', 'Ivan']);
      await _tap(tester, find.text(_continue));
      expect(find.text(_proposal, findRichText: true), findsNothing);
      expect(find.text(_profile).hitTestable(), findsOneWidget);
      expect(server.mutations, isEmpty);

      final response = await remote
          .request(
            JsonOperationRequest(
              operation: Operation(
                document: parseString(
                  'query FollowUp { joinerReview { pendingProposals { id } } }',
                ),
                operationName: 'FollowUp',
              ),
              vars: const {},
              fetchPolicy: FetchPolicy.NoCache,
            ),
          )
          .firstWhere((result) => result.dataSource == DataSource.Link)
          .timeout(const Duration(seconds: 5));
      // The test's direct Ferry read schedules a zero-duration cleanup timer.
      await tester.pump(Duration.zero);
      final review =
          response.dataOrThrow(label: 'FollowUp')['joinerReview']
              as Map<String, dynamic>;
      final proposals = (review['pendingProposals'] as List)
          .cast<Map<String, dynamic>>();
      expect(
        proposals.map((row) => row['id']),
        unorderedEquals([_firstProposal, _secondProposal]),
      );
    });
  });

  testWidgets(
    'Removing yourself from all maps sends one request and clears every proposal',
    (
      tester,
    ) async {
      final server = _ReviewServer(
        proposals: {_firstProposal: 'Vadim', _secondProposal: 'Ivan'},
      );
      await _signUp(tester, server, (_) async {
        _expectProposals(['Vadim', 'Ivan']);
        await _removeFromMaps(tester);
        expect(server.mutations.map((call) => call.$1), [_removeField]);
        expect(server.mutations.single.$2, isEmpty);
        expect(find.text(_proposal, findRichText: true), findsNothing);
        expect(find.text('Vadim', findRichText: true), findsNothing);
        expect(find.text('Ivan', findRichText: true), findsNothing);
      });
    },
  );

  for (final (action, field) in [
    (_accept, _answerField),
    (_remove, _removeField),
  ]) {
    testWidgets(
      'A failed $action request shows an error and keeps proposals pending',
      (
        tester,
      ) async {
        final server = _ReviewServer(
          proposals: {_firstProposal: 'Vadim', _secondProposal: 'Ivan'},
          failingField: field,
        );
        await _signUp(tester, server, (_) async {
          _expectProposals(['Vadim', 'Ivan']);
          if (field == _removeField) {
            await _removeFromMaps(tester);
          } else {
            await _tap(tester, find.text(action).first);
          }
          expect(server.mutations.map((call) => call.$1), [field]);
          final snackbar = find.byType(SnackBar);
          expect(
            find.descendant(
              of: snackbar,
              matching: find.text(
                lookupL10n(const Locale('en')).errorGenericAction,
              ),
            ),
            findsOneWidget,
          );
          _expectProposals(['Vadim', 'Ivan']);
        });
      },
    );
  }

  testWidgets('Signup with nothing to review goes directly to the profile', (
    tester,
  ) async {
    final server = _ReviewServer();
    await _signUp(tester, server, (_) async {
      expect(find.text(_profile).hitTestable(), findsOneWidget);
      for (final text in _publicCopy) {
        expect(find.text(text, findRichText: true), findsNothing);
      }
      expect(
        server.reviewReads,
        greaterThan(0),
        reason: 'Check the signed-in account for a review before skipping it.',
      );
      expect(server.mutations, isEmpty);
    });
  });

  testWidgets('Existing Field ties do not appear in the signup review', (
    tester,
  ) async {
    final server = _ReviewServer(
      proposals: {_firstProposal: 'Vadim'},
      withTies: true,
    );
    await _signUp(tester, server, (_) async {
      _expectProposals(['Vadim']);
      final l10n = lookupL10n(const Locale('en'));
      for (final text in [
        'Ties',
        'Suggested ties',
        'Suggested edges',
        'Mira',
        'Alex',
        l10n.suggestedTieKnowEachOther,
        l10n.suggestedTieFromVouchesTo('Mira', 'Alex'),
      ]) {
        expect(find.textContaining(text, findRichText: true), findsNothing);
      }
    });
  });

  testWidgets('Russian review labels and feedback use public terms', (
    tester,
  ) async {
    final server = _ReviewServer(
      owners: {'U000000000001': 'Vadim', 'U000000000002': 'Ivan'},
      proposals: {_firstProposal: 'Oleg'},
      failingField: _answerField,
    );
    await _signUp(tester, server, (_) async {
      for (final name in ['Vadim', 'Ivan', 'Oleg']) {
        expect(find.text(name, findRichText: true), findsOneWidget);
      }
      for (final pattern in [
        '(?=.*(?:2|дв[аое]))(?=.*(?:человек|люд|пользоват))(?=.*карт)',
        r'^(?:это вы|вы ли это)\s*\?',
        r'^(?:да,\s*)?это я[.!]?$',
        r'^(?:нет,\s*)?(?:это )?не я[.!]?$',
        r'^продолжить[.!]?$',
        '(?=.*(?:удал|убра))(?=.*(?:меня|себя))(?=.*(?:всех|кажд))(?=.*карт)',
      ]) {
        expect(
          find.textContaining(
            RegExp(pattern, caseSensitive: false),
            findRichText: true,
          ),
          findsOneWidget,
        );
      }
      for (final text in _publicCopy) {
        expect(find.text(text, findRichText: true), findsNothing);
      }
      _expectPublicCopy();
      await _tap(
        tester,
        find.textContaining(
          RegExp(r'^(?:да,\s*)?это я[.!]?$', caseSensitive: false),
        ),
      );
      final snackbar = find.byType(SnackBar);
      for (final (language, matcher) in [
        ('ru', findsOneWidget),
        ('en', findsNothing),
      ]) {
        expect(
          find.descendant(
            of: snackbar,
            matching: find.text(
              lookupL10n(Locale(language)).errorGenericAction,
            ),
          ),
          matcher,
        );
      }
      expect(find.text('Oleg', findRichText: true), findsOneWidget);
      _expectPublicCopy();
      expect(tester.takeException(), isNull);
    }, locale: const Locale('ru'));
  });

  testWidgets('English review labels use public terms', (tester) async {
    final server = _ReviewServer(
      owners: {'U000000000001': 'Vadim', 'U000000000002': 'Ivan'},
      proposals: {_firstProposal: 'Oleg'},
    );
    await _signUp(tester, server, (_) async {
      for (final text in _publicCopy) {
        expect(find.text(text, findRichText: true), findsOneWidget);
      }
      _expectPublicCopy();
    });
  });
}

void _expectProposals(List<String> ownerNames) {
  expect(
    find.text(_proposal, findRichText: true),
    findsNWidgets(ownerNames.length),
  );
  for (final name in ownerNames) {
    expect(find.text(name, findRichText: true), findsOneWidget);
  }
}

void _expectPublicCopy() {
  expect(find.textContaining(_privateTerm, findRichText: true), findsNothing);
  expect(
    find.byWidgetPredicate(
      (widget) =>
          widget is Tooltip &&
          _privateTerm.hasMatch(
            widget.message ?? widget.richMessage?.toPlainText() ?? '',
          ),
    ),
    findsNothing,
  );
}

Future<void> _settle(WidgetTester tester) => tester.pumpAndSettle(
  const Duration(milliseconds: 100),
  EnginePhase.sendSemanticsUpdate,
  const Duration(seconds: 5),
);

Future<void> _tap(WidgetTester tester, Finder button) async {
  expect(button, findsOneWidget);
  await tester.ensureVisible(button);
  await tester.pump();
  expect(button.hitTestable(), findsOneWidget);
  await tester.tap(button);
  await _settle(tester);
}

Future<void> _removeFromMaps(WidgetTester tester) async {
  await _tap(tester, find.text(_remove));
  final dialog = find.byType(AlertDialog);
  if (dialog.evaluate().isNotEmpty) {
    await _tap(
      tester,
      find.descendant(
        of: dialog,
        matching: find.textContaining(
          RegExp(r'^(?:OK|Remove|Yes|Confirm|Remove me)$'),
        ),
      ),
    );
  }
}

Future<void> _signUp(
  WidgetTester tester,
  _ReviewServer server,
  Future<void> Function(RemoteApiService remote) verify, {
  Locale locale = const Locale('en'),
}) => http.runWithClient(() async {
  await usePhoneSurface(tester);
  final remote = RemoteApiService(
    _env,
    const WebSocketClientRealtimeSocketFactory(),
  );
  await remote.setSessionAuth();
  final fixture = ConstellationStoreFixture(
    ConstellationRepository(remote),
    accountId: _viewer,
  );
  final signup = _SuccessfulSignup();
  final effects = UiEffectBus();
  final local = EmptyAuthLocal();
  final profiles = _Profiles();
  final log = Logger('JoinerMapReviewTest');
  final auth = await AuthCubit.hydrated(
    _env,
    buildTestAuthCase(local, signup),
    AccountCase(local, signup, _Clipboard(), profiles, env: _env, logger: log),
    profiles,
    effects,
  );
  final settings = _Settings(locale);
  final screen = ScreenCubit(effects);
  final sync = buildTestRealtimeSync();
  final realtime = RealtimeStatusCubit.forTesting(
    sync.case_,
    pausedDelay: Duration.zero,
  );
  final postJoin = PostJoinNavigationCubit();
  final router = RootRouter(log, auth, settings, postJoin);
  final homePage = HomeRoute.page;
  final workPage = MyWorkRoute.page;
  final profilePage = ProfileRoute.page;
  HomeRoute.page = PageInfo(
    HomeRoute.name,
    builder: (_) => AutoTabsRouter(
      routes: [for (final tab in HomeTabSpec.all) tab.shell()],
      duration: Duration.zero,
      builder: (_, child) => child,
    ),
  );
  MyWorkRoute.page = PageInfo(
    MyWorkRoute.name,
    builder: (_) => const Scaffold(body: Center(child: Text('My Work'))),
  );
  ProfileRoute.page = PageInfo(
    ProfileRoute.name,
    builder: (_) => const Scaffold(body: Center(child: Text(_profile))),
  );
  final services = GetIt.I
    ..pushNewScope(
      init: (scope) {
        scope
          ..registerSingleton<Env>(_env)
          ..registerSingleton<AuthCubit>(auth)
          ..registerSingleton<SettingsCubit>(settings)
          ..registerSingleton<RootRouter>(router)
          ..registerSingleton<ScreenCubit>(screen)
          ..registerSingleton<ProfileCubit>(_UnusedProfile())
          ..registerSingleton<PresenceCubit>(_UnusedPresence())
          ..registerSingleton<AppUpdateCubit>(_NoUpdate())
          ..registerSingleton<RealtimeStatusCubit>(realtime)
          ..registerSingleton<AppNavigator>(router)
          ..registerSingleton<UiEffectPort>(effects)
          ..registerSingleton<PostJoinNavigationCubit>(postJoin)
          ..registerSingleton<RemoteApiService>(remote)
          ..registerSingleton<RemoteRequestClient>(remote)
          ..registerSingleton<ConstellationFieldStoreCase>(fixture.store)
          ..registerSingleton<PhantomRepositoryPort>(PhantomRepository(remote))
          ..registerFactory<RegisterInviteCubit>(
            () => RegisterInviteCubit.withPort(
              _AvailableInvite(),
              effects: effects,
            ),
          );
      },
    );
  tester.binding.platformDispatcher.defaultRouteNameTestValue =
      '$kPathSignUp/$_invite';
  addTearDown(tester.binding.platformDispatcher.clearDefaultRouteNameTestValue);
  addTearDown(remote.close);
  addTearDown(sync.port.dispose);
  addTearDown(realtime.close);
  addTearDown(screen.close);
  addTearDown(auth.dispose);
  try {
    if (server.withTies) {
      final lease = fixture.store.lease()..setVisible(true);
      try {
        await fixture.store
            .requestRefresh(ConstellationRefreshReason.load)
            .timeout(const Duration(seconds: 5));
        expect(fixture.store.current.field?.ties.single.id, 'PT000000000001');
      } finally {
        lease.dispose();
      }
    }
    await tester.pumpWidget(const App());
    await _settle(tester);
    expect(find.byType(AuthRegisterScreen), findsOneWidget);
    final l10n = lookupL10n(locale);
    final displayName = find.byWidgetPredicate(
      (widget) =>
          widget is TextField &&
          widget.decoration?.labelText == l10n.labelDisplayName,
    );
    await tester.ensureVisible(displayName);
    await tester.enterText(displayName, 'Ada Lovelace');
    await _settle(tester);
    await _tap(tester, find.text(l10n.buttonYes));
    await _tap(tester, find.text(l10n.buttonCreate));
    expect(signup.calls, 1);
    expect(auth.state.currentAccountId, _viewer);
    expect(tester.takeException(), isNull);
    await verify(remote);
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    router.dispose();
    HomeRoute.page = homePage;
    MyWorkRoute.page = workPage;
    ProfileRoute.page = profilePage;
    await services.popScope();
  }
}, () => MockClient(server.respond));

final class _ReviewServer {
  _ReviewServer({
    this.owners = const {},
    Map<String, String> proposals = const {},
    this.failingField,
    this.withTies = false,
  }) : pending = Map.of(proposals);

  final Map<String, String> owners;
  final Map<String, String> pending;
  final String? failingField;
  final bool withTies;
  final mutations = <(String, Map<String, Object?>)>[];
  int reviewReads = 0;

  Future<http.Response> respond(http.Request request) async {
    if (request.url.path.endsWith('/session/access-token')) {
      return _json({
        'subject': _viewer,
        'access_token': 'test-token',
        'expires_in': 3600,
      });
    }
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    final operation = parseString(
      body['query'] as String,
    ).definitions.whereType<OperationDefinitionNode>().single;
    final variables = (body['variables'] as Map<String, dynamic>?) ?? const {};
    final root = operation.selectionSet.selections
        .whereType<FieldNode>()
        .singleWhere((field) => field.name.value != '__typename');
    final name = root.name.value;
    final isMutation = operation.type == OperationType.mutation;
    if (isMutation) {
      mutations.add((
        name,
        {
          for (final arg in root.arguments)
            arg.name.value: switch (arg.value) {
              VariableNode(:final name) => variables[name.value],
              StringValueNode(:final value) => value,
              BooleanValueNode(:final value) => value,
              _ => throw StateError('Unexpected argument ${arg.name.value}'),
            },
        },
      ));
    }
    if (name == failingField) {
      return _json({
        'data': null,
        'errors': [
          {'message': 'The request failed'},
        ],
      });
    }
    final Object? payload;
    switch (name) {
      case 'joinerReview':
        reviewReads++;
        payload = {
          '__typename': 'v2_JoinerReview',
          'count': owners.length,
          'owners': [
            for (final entry in owners.entries)
              {
                '__typename': 'v2_JoinerReviewOwner',
                'id': entry.key,
                'title': entry.value,
              },
          ],
          'pendingProposals': [
            for (final entry in pending.entries)
              {
                '__typename': 'v2_JoinerReviewProposal',
                'id': entry.key,
                'ownerTitle': entry.value,
              },
          ],
        };
      case _answerField:
        payload = pending.remove(mutations.last.$2['id']) != null;
      case _removeField:
        pending.clear();
        payload = true;
      case 'constellationField' when withTies:
        final now = DateTime.utc(2026, 11, 30);
        payload =
            (constellationFieldWire(
                    now: now,
                    viewerId: _viewer,
                    contacts: {'Ualex00000001': 'Alex'},
                    phantoms: [
                      constellationPhantomWire(
                        'PH000000000011',
                        'Mira',
                        now: now,
                      ),
                    ],
                  )['constellationField']
                  as Map<String, dynamic>)
              ..['ties'] = [
                {
                  '__typename': 'v2_PhantomTie',
                  'id': 'PT000000000001',
                  'fromId': 'PH000000000011',
                  'toId': 'Ualex00000001',
                  'kind': 'know_each_other',
                },
              ];
      default:
        throw StateError('Unexpected GraphQL field $name');
    }
    return _json({
      'data': {
        '__typename': isMutation ? 'mutation_root' : 'query_root',
        root.alias?.value ?? name: payload,
      },
    });
  }

  static http.Response _json(Map<String, Object?> body) => http.Response(
    jsonEncode(body),
    200,
    headers: {'content-type': 'application/json'},
  );
}

final class _SuccessfulSignup extends EmptyAuthRemote {
  _SuccessfulSignup() : super(sessionRejected: true);

  int calls = 0;

  @override
  Future<SignupResult> signUp({
    required String seed,
    required String displayName,
    required String invitationCode,
    required bool discoverability,
    String? handle,
  }) async {
    calls++;
    expect(invitationCode, _invite);
    return (accountId: _viewer, requestLapsed: false);
  }
}

final class _Profiles extends Fake implements ProfileRepositoryPort {
  @override
  Stream<RepositoryEvent<Profile>> get changes => const Stream.empty();
}

final class _Clipboard extends Fake implements PlatformRepositoryPort {
  @override
  Future<String> getStringFromClipboard() async => '';
}

final class _Settings extends Fake implements SettingsCubit {
  _Settings(Locale locale)
    : state = SettingsState(
        introEnabled: false,
        localePreference: locale.languageCode,
      );

  @override
  final SettingsState state;

  @override
  Stream<SettingsState> get stream => const Stream.empty();
}

final class _NoUpdate extends Fake implements AppUpdateCubit {
  @override
  AppUpdateState get state => const AppUpdateState();

  @override
  Stream<AppUpdateState> get stream => const Stream.empty();
}

final class _UnusedProfile extends Fake implements ProfileCubit {}

final class _UnusedPresence extends Fake implements PresenceCubit {}

final class _AvailableInvite extends Fake implements InvitationAcceptPort {
  @override
  Future<InvitePreview> fetchInvitePreview(String code) async =>
      const InvitePreview(
        codeStatus: InviteCodeStatus.available,
        callerStatus: InviteCallerStatus.anonymous,
      );
}
