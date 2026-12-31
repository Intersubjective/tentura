import 'package:tentura/features/constellation/domain/use_case/field_dashboard_case.dart';
import '../dashboard/dashboard_fixture.dart';
import 'dart:async';
import 'dart:convert';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logging/logging.dart';
import 'package:tentura/data/repository/presence_repository.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/port/clock_port.dart';
import 'package:tentura/domain/port/wake_up_port.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/constellation/data/repository/constellation_anchor_repository.dart';
import 'package:tentura/features/constellation/data/repository/constellation_field_hide_repository.dart';
import 'package:tentura/features/constellation/data/repository/constellation_field_search_repository.dart';
import 'package:tentura/features/constellation/data/repository/constellation_member_webs_repository.dart';
import 'package:tentura/features/constellation/data/repository/constellation_new_people_repository.dart';
import 'package:tentura/features/constellation/data/repository/constellation_person_field_items_repository.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/data/repository/constellation_tag_magnet_repository.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/constellation/domain/port/constellation_visibility_port.dart';
import 'package:tentura/features/constellation/domain/port/dashboard_read_port.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_search_case.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_member_webs_case.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_new_people_case.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_person_field_items_case.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_placement_case.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_tag_magnet_case.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_visibility_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/phantoms/domain/entity/person_note.dart';
import 'package:tentura/features/phantoms/domain/port/person_note_repository_port.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/enums.dart';

import '../../../support/beacon_create_case_factory.dart';
import '../../../support/constellation_field_wire_fixture.dart';
import '../../../support/constellation_store_fixture.dart';
import '../../../support/fake_clock_port.dart';
import '../../../support/fake_wake_up_port.dart';
import '../../../support/graph_trust_write_fixture.dart';
import '../../../support/people_tags_widget_harness.dart';
import '../../../support/test_forward_case.dart';
import '../../../support/test_realtime_sync.dart';
import '../../../ui/effect/fake_ui_effect_port.dart';
import 'constellation_case_builders.dart';
import 'constellation_layout_history_harness.dart';

class _Profile extends Cubit<ProfileState> implements ProfileCubit {
  _Profile()
    : super(
        const ProfileState(
          profile: Profile(id: 'a', displayName: 'Alice'),
        ),
      );
  void show(String id, String name) => emit(
    ProfileState(
      profile: Profile(id: id, displayName: name),
    ),
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The composer reads forward candidates separately from the map's Field
/// fetch. Keep this request in flight without blocking the new viewer's Field.
class _Audience extends Fake implements ForwardRepository {
  _Audience(this.session);
  final FieldViewerSession session;
  @override
  Stream<String> get forwardChanges => const Stream.empty();

  @override
  Future<Iterable<Profile>> fetchForwardCandidates({
    String context = '',
  }) async {
    final gate = session.people;
    if (gate == null || session._session != 'a') return const [];
    session.peopleRequested = true;
    final result = await gate.future;
    session.peopleDelivered = true;
    return result;
  }
}

class _Presence implements PresenceRepository {
  @override
  Stream<Map<String, UserPresenceStatus>> get presenceChanges =>
      const Stream.empty();
  @override
  UserPresenceStatus? statusOf(String userId) => null;
  @override
  void watch(String sourceKey, Set<String> userIds) {}
  @override
  void unwatch(String sourceKey) {}
}

class _Visibility extends Fake implements ConstellationVisibilityPort {
  @override
  Future<Null> read({required String viewerId}) async => null;
}

class _Notes extends Fake implements PersonNoteRepositoryPort {
  @override
  Future<List<PersonNoteSection>> read(PersonNoteSubject subject) async => [
    if (subject.id == 'a-private')
      (body: 'Alice private note', mergedFrom: null),
  ];
}

/// Pause delivery *after* Ferry has decoded A's result, so the shared
/// transport remains available for B's identical query.
class _DelayedField implements ConstellationRepositoryPort {
  _DelayedField(this.repository);
  final ConstellationRepository repository;
  Completer<void>? nextResponse;
  bool waiting = false;

  @override
  Future<ConstellationField> fetch({
    ConstellationFieldMembershipFilters membershipFilters =
        ConstellationFieldMembershipFilters.defaults,
    ConstellationProjection projection = ConstellationProjection.full,
  }) async {
    final gate = nextResponse;
    nextResponse = null;
    final result = await repository.fetch(
      membershipFilters: membershipFilters,
      projection: projection,
    );
    if (gate != null) {
      waiting = true;
      await gate.future;
      waiting = false;
    }
    return result;
  }
}

/// The same account-owned store and placement case stay mounted on both
/// sides. Route all requests by the actual bearer, not the current profile.
class FieldViewerSession {
  FieldViewerSession(
    this.tester, {
    this.overview = false,
    this.presence,
    this.fieldResponse,
    this.fieldResponseForVariables,
    this.dashboardReadStore,
  });
  final WidgetTester tester;
  final bool overview;
  final PresenceRepository? presence;
  final DashboardReadPort? dashboardReadStore;
  final Map<String, dynamic> Function()? fieldResponse;
  final Map<String, dynamic> Function(Map<String, dynamic> variables)?
  fieldResponseForVariables;
  final _profile = _Profile();
  final remote = RemoteApiService(
    const Env(),
    const WebSocketClientRealtimeSocketFactory(),
  );
  final _trust = GraphTrustWriteFixture();
  final _clock = FakeClockPort(DateTime.utc(2026, 12, 1));
  final _wake = FakeWakeUpPort();
  late final TestRealtimeSyncPort _realtime;
  late final Widget _app;
  final _servers = {
    for (final id in ['a', 'b'])
      id: LayoutHistoryServer(gateResponseOnly: true)..anchors.clear(),
  };
  LayoutHistoryServer get bob => _servers['b']!;
  LayoutHistoryServer get alice => _servers['a']!;
  final requests = <({String viewer, String operation})>[];
  int count(String viewer, String operation) => requests
      .where((r) => r.viewer == viewer && r.operation == operation)
      .length;
  final mutations = <String>[];
  int fullFieldReads = 0;

  /// Every change the store published, from before the Field first mounted.
  final visibilityEvents = <bool>[];
  late final _delayed = _DelayedField(ConstellationRepository(remote));
  Completer<void> holdNextField() => _delayed.nextResponse = Completer<void>();
  bool get waitingForField => _delayed.waiting;
  String _session = 'a';
  Completer<List<Profile>>? people;
  bool peopleRequested = false;
  bool peopleDelivered = false;
  late final ConstellationStoreFixture fixture;
  late final ConstellationPlacementCase placement;
  BuildContext get context => tester.element(find.byType(ConstellationScreen));
  ConstellationCubit get field => context.read<ConstellationCubit>();

  Future<http.Response> _request(http.Request request) async {
    http.Response json(Object data) => http.Response(
      jsonEncode(data),
      200,
      headers: {'content-type': 'application/json'},
    );
    if (request.url.path.endsWith('/session/access-token')) {
      return json({
        'subject': _session,
        'access_token': 'token-$_session',
        'expires_in': 300,
      });
    }
    final viewer = switch (request.headers['authorization']) {
      'Bearer token-a' => 'a',
      'Bearer token-b' => 'b',
      final value => throw StateError('Unexpected Field credentials: $value'),
    };
    final payload = jsonDecode(request.body) as Map<String, dynamic>;
    final operation = payload['operationName'] as String;
    requests.add((viewer: viewer, operation: operation));
    if (RegExp(r'\bmutation\s').hasMatch(payload['query'] as String)) {
      mutations.add(operation);
    }
    switch (operation) {
      case 'ConstellationFieldFetch':
        final variables = payload['variables'] as Map<String, dynamic>;
        if (variables['projection'] == 'FULL') fullFieldReads++;
        if (fieldResponseForVariables case final respond?) {
          return json({'data': respond(variables)});
        }
        if (fieldResponse case final respond?) return json({'data': respond()});
        final now = _clock.now();
        return json({
          'data': constellationFieldWire(
            now: now,
            viewerId: viewer,
            anchorRevision: _servers[viewer]!.revision,
            anchors: _servers[viewer]!.wireAnchors,
            contacts: {
              for (var i = 0; i < 24; i++)
                '$viewer-$i':
                    '${viewer == 'a' ? 'Alice' : 'Bob'} contact ${i.toString().padLeft(2, '0')}',
            },
            phantoms: [
              constellationPhantomWire(
                '$viewer-private',
                '$viewer private person',
                now: now,
              ),
            ],
          ),
        });
      case 'ConstellationTagMagnets':
        return json({
          'data': {
            '__typename': 'query_root',
            'constellationTagMagnets': <Object?>[],
          },
        });
      case 'FieldHiddenItems':
        return json({
          'data': {'__typename': 'query_root', 'fieldHiddenItems': <Object?>[]},
        });
      case 'FieldSearch':
        return json({
          'data': {
            '__typename': 'query_root',
            'fieldSearch': {
              '__typename': 'v2_FieldSearchResult',
              'people': <Object?>[],
              'requests': <Object?>[],
              'posts': <Object?>[],
              'availability': 'ready',
            },
          },
        });
      default:
        return _servers[viewer]!.client.post(
          request.url,
          headers: request.headers,
          body: request.bodyBytes,
        );
    }
  }

  Future<void> pump({bool advanceClock = false}) async {
    await tester.pump();
    for (var i = 0; i < 5; i++) {
      const frame = Duration(milliseconds: 100);
      if (advanceClock) {
        // During animation the frame slicer waits for a wake-up, not a frame.
        _clock.advance(frame);
        _wake.elapse(frame);
      }
      await tester.pump(frame);
    }
  }

  void emitFieldHint() => _realtime.emitChange(
    const RealtimeEntityChange(
      kind: RealtimeEntityKind.constellationField,
      aggregateId: 'other-person',
      actorUserId: 'other-person',
      operation: RealtimeOperation.update,
      source: RealtimeChangeSource.serverInvalidation,
    ),
  );

  Future<void> advanceTime(Duration elapsed) async {
    _clock.advance(elapsed);
    _wake.elapse(elapsed);
    await pump();
  }

  Future<void> mount() async {
    await tester.pumpPeopleTagsWidget(_app);
    await pump();
    if (!overview) {
      field.setViewMode(ConstellationViewMode.map);
      await pump();
    }
  }

  Future<void> unmount() async {
    // A hidden app schedules no frames, so force the one that removes the tree.
    tester.binding.scheduleForcedFrame();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }

  Future<void> rename() async {
    _profile.show('a', 'Alice renamed');
    await pump();
  }

  Future<void> switchViewer() => _switchTo('b', 'Bob');
  Future<void> switchBackToAlice() => _switchTo('a', 'Alice');

  Future<void> _switchTo(String id, String name) async {
    remote.invalidateAuthToken('token-$_session');
    _session = id;
    // Expiring credentials exercise a new bearer without disposing A’s in-flight Ferry requests.
    fixture.account.add(id);
    _trust.account.add(id);
    _profile.show(id, name);
    await pump();
    if (!overview) {
      field.setViewMode(ConstellationViewMode.map);
      await pump();
    }
  }

  Future<void> refreshField() async {
    unawaited(field.load());
    await pump();
  }

  // Simulate a full refresh in the new session even if the old route
  // failed to rebind. This isolates shell leaks from a missing initial load.
  Future<void> refreshBob() async {
    unawaited(field.load());
    await pump();
    expect(count('b', 'ConstellationFieldFetch'), greaterThan(0));
  }

  Future<void> run(
    Future<void> Function() body, {
    bool compact = false,
    ThemeData? theme,
    bool wireComposerWrites = false,
    TransitionBuilder? routeBuilder,
    List<NavigatorObserver> Function()? navigatorObservers,
    RootStackRouter Function(Widget home)? routeHome,
  }) => http.runWithClient(() async {
    // Allow idle layout slices while the fake frame clock is paused between pumps.
    final previous = tester.binding.schedulingStrategy;
    tester.binding.schedulingStrategy =
        ({required priority, required scheduler}) => true;
    addTearDown(() => tester.binding.schedulingStrategy = previous);
    final get = GetIt.I..pushNewScope();
    addTearDown(get.popScope);
    addTearDown(_profile.close);
    addTearDown(_trust.dispose);
    addTearDown(remote.close);
    await remote.setSessionAuth();
    await remote.getAuthToken();
    final sync = buildTestRealtimeSync();
    _realtime = sync.port;
    addTearDown(_realtime.dispose);
    fixture = ConstellationStoreFixture(
      _delayed,
      accountId: 'a',
      clock: _clock,
      wakeUp: _wake,
      realtime: sync.case_,
    );
    final store = fixture.store;
    final visibility = store.visibilityChanges.listen(visibilityEvents.add);
    addTearDown(visibility.cancel);
    final composerWrites = wireComposerWrites
        ? BeaconRepository(remote, sync.port)
        : null;
    if (composerWrites != null) addTearDown(composerWrites.dispose);
    final logger = Logger('FieldSession');
    const env = Env.fromEnvironment();
    placement = ConstellationPlacementCase(
      ConstellationAnchorRepository(remote),
      store,
      _clock,
      _wake,
      realtime: sync.case_,
      env: env,
      logger: logger,
    );
    addTearDown(placement.dispose);
    get
      ..registerSingleton<ProfileCubit>(_profile)
      ..registerSingleton(
        FieldDashboardCase(dashboardReadStore ?? DashboardMemoryStore()),
      )
      ..registerSingleton(buildTestForwardCase(_Audience(this)))
      ..registerSingleton<PresenceRepository>(presence ?? _Presence())
      ..registerSingleton<ClockPort>(_clock)
      ..registerSingleton<WakeUpPort>(_wake)
      ..registerSingleton<UiEffectPort>(FakeUiEffectPort())
      ..registerSingleton<PersonNoteRepositoryPort>(_Notes())
      ..registerSingleton(buildBeaconCreateCase(beacons: composerWrites))
      ..registerSingleton(_trust.profileViewCase)
      ..registerSingleton(_trust.trustWriteCase)
      ..registerSingleton(store)
      ..registerSingleton(placement)
      ..registerSingleton(buildTestAnchorCase())
      ..registerSingleton(
        buildTestFieldHideCase(ConstellationFieldHideRepository(remote), store),
      )
      ..registerSingleton(buildWireMutualTrustCase(remote))
      ..registerSingleton(buildWireTrustChainCase(remote))
      ..registerSingleton(
        ConstellationVisibilityCase(_Visibility(), env: env, logger: logger),
      )
      ..registerSingleton(
        ConstellationMemberWebsCase(ConstellationMemberWebsRepository(remote)),
      )
      ..registerSingleton(
        ConstellationNewPeopleCase(
          ConstellationNewPeopleRepository(remote),
          store,
          env: env,
          logger: logger,
        ),
      )
      ..registerSingleton(
        ConstellationFieldSearchCase(
          ConstellationFieldSearchRepository(remote),
        ),
      )
      ..registerSingleton(
        ConstellationPersonFieldItemsCase(
          ConstellationPersonFieldItemsRepository(remote),
        ),
      )
      ..registerSingleton(
        ConstellationTagMagnetCase(
          ConstellationTagMagnetRepository(remote),
          sync.case_,
        ),
      );
    await tester.binding.setSurfaceSize(
      compact ? const Size(375, 667) : const Size(1280, 800),
    );
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final locale = Locale(compact ? 'ru' : 'en');
    final home = MediaQuery(
      data: MediaQueryData(
        size: compact ? const Size(375, 667) : const Size(1280, 800),
      ),
      child: TenturaResponsiveScope(
        child: BlocProvider(
          create: (_) => HomeTabReselectCubit(),
          child: Builder(builder: const ConstellationScreen().wrappedRoute),
        ),
      ),
    );
    final router = routeHome?.call(home);
    _app = router == null
        ? MaterialApp(
            locale: locale,
            theme: theme ?? TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: home,
          )
        : MaterialApp.router(
            locale: locale,
            theme: theme ?? TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            builder: routeBuilder,
            routerConfig: router.config(
              navigatorObservers: navigatorObservers ?? () => [],
            ),
          );
    await mount();
    try {
      await body();
    } finally {
      await unmount();
      router?.dispose();
    }
  }, () => MockClient(_request));
}
