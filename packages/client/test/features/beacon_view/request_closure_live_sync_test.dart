import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/port/realtime_sync_port.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/closure/data/repository/closure_repository.dart';
import 'package:tentura/features/closure/domain/entity/beacon_close_result.dart';
import 'package:tentura/features/my_work/data/repository/my_work_repository.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_cards.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/burst_coalescer_test_timing.dart';
import '../../support/graphql_round_trip_server.dart';
import '../../support/phone_surface.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../my_work/my_work_test_support.dart';
import 'beacon_view_case_test_support.dart';

const _beaconId = 'Brequestclose';
const _author = Profile(id: 'Urequestauthor', displayName: 'Author');

final class _AuthorProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(profile: _author);

  @override
  Stream<ProfileState> get stream => const Stream.empty();
}

Beacon _request(BeaconStatus status) => Beacon(
  id: _beaconId,
  title: 'A Request to close',
  author: _author,
  status: status,
  createdAt: DateTime.utc(2026, 10, 7),
  updatedAt: DateTime.utc(2026, 10, 7),
);

class _SuccessfulCloseRepository extends FakeBeaconViewClosureRepository {
  final closedIds = <String>[];

  @override
  Future<BeaconCloseResult> beaconClose({required String beaconId}) async {
    closedIds.add(beaconId);
    return BeaconCloseResult(
      beaconId: beaconId,
      state: BeaconStatus.closed.smallintValue,
    );
  }
}

// Keep the production realtime-to-invalidation subscription and
// refreshAndNotify implementation. Only server reads are replaced.
class _LiveBeaconRepository extends BeaconRepository {
  _LiveBeaconRepository(RealtimeSyncPort realtime)
    : this._(
        RemoteApiService(
          const Env(),
          const WebSocketClientRealtimeSocketFactory(),
        ),
        realtime,
      );

  _LiveBeaconRepository._(RemoteApiService remote, RealtimeSyncPort realtime)
    : _unusedRemote = remote,
      super(remote, realtime);

  final RemoteApiService _unusedRemote;

  Beacon serverRequest = _request(BeaconStatus.open);
  int fetchByIdCalls = 0;

  @override
  Future<Beacon> fetchBeaconById(String id) async {
    expect(id, _beaconId);
    fetchByIdCalls++;
    return serverRequest;
  }

  @override
  Future<List<Profile>> fetchAdmittedHelpers(String id) async => const [];

  @override
  Future<void> dispose() async {
    await super.dispose();
    await _unusedRemote.close();
  }
}

void main() {
  group('Request closure stays live for the author', () {
    test(
      'successful close applies closed status despite a stale detail read',
      () async {
        final realtime = buildTestRealtimeSync();
        final beaconRepo = _LiveBeaconRepository(realtime.port);
        final closureRepo = _SuccessfulCloseRepository();
        final effects = FakeUiEffectPort();
        final view = BeaconViewCubit(
          id: _beaconId,
          myProfile: _author,
          beaconViewCase: buildTestBeaconViewCase(
            beaconRepo: beaconRepo,
            closureRepo: closureRepo,
            realtimeSyncCase: realtime.case_,
          ),
          effects: effects,
        );
        addTearDown(() async {
          await view.close();
          await beaconRepo.dispose();
          await realtime.port.dispose();
        });
        await view.stream
            .firstWhere((state) => state.beaconContextLoaded)
            .timeout(const Duration(seconds: 2));
        expect(view.state.beacon.status, BeaconStatus.open);

        // The close result is authoritative even if the detail endpoint still
        // serves the pre-close snapshot. No reload or manual fetch follows.
        final result = await view.closeBeacon(
          expectedRequiresReviewWindow: false,
        );
        await pumpEventQueue();

        expect(closureRepo.closedIds, [_beaconId]);
        expect(result, isNotNull);
        expect(result!.state, BeaconStatus.closed.smallintValue);
        expect(effects.emitted.whereType<ShowError>(), isEmpty);
        expect(view.state.isLoading, isFalse);
        expect(view.state.beacon.status, BeaconStatus.closed);
      },
    );

    testWidgets(
      'successful author close updates My Work without a realtime hint',
      (tester) async {
        await tester.runAsync(() async {
          await usePhoneSurface(tester);
          var closeCalls = 0;
          final server = GraphqlRoundTripServer(
            viewerId: _author.id,
            overrides: (type, field, operation) => switch ((type, field)) {
              ('query_root', 'beacon') when operation == 'MyWorkInit' =>
                GraphqlRoundTripServer.oneRow,
              ('beacon', 'id') => _beaconId,
              ('beacon', 'title') => 'Сад',
              // Detail and desk reads keep returning the same pre-close version.
              ('beacon', 'status') => BeaconStatus.open.smallintValue,
              ('beacon', 'updated_at') => '2026-10-07T12:00:00Z',
              ('beacon', 'can_read_content') => true,
              ('user', 'id') => _author.id,
              ('user', 'display_name') => _author.displayName,
              ('user', 'image') => null,
              ('mutation_root', 'beaconClose') => ++closeCalls == 1,
              ('v2_ClosureState', 'role') => 'author',
              ('v2_ClosureState', 'status') when closeCalls > 0 =>
                BeaconStatus.closed.smallintValue,
              _ => GraphqlRoundTripServer.auto,
            },
          );
          int deskReads() => server.calls
              .expand((call) => call.operationNames)
              .where((operation) => operation == 'MyWorkInit')
              .length;

          await http.runWithClient(() async {
            final remote = RemoteApiService(
              const Env(),
              const WebSocketClientRealtimeSocketFactory(),
            );
            await remote.setSessionAuth();
            final realtime = buildTestRealtimeSync();
            final beaconRepo = BeaconRepository(remote, realtime.port);
            final closureRepo = ClosureRepository(remote);
            GetIt.I.registerSingleton<ClosureRepository>(closureRepo);
            final hadLogger = GetIt.I.isRegistered<Logger>();
            if (!hadLogger) {
              GetIt.I.registerSingleton<Logger>(Logger('closure-live-sync'));
            }
            final view = BeaconViewCubit(
              id: _beaconId,
              myProfile: _author,
              beaconViewCase: buildTestBeaconViewCase(
                beaconRepo: beaconRepo,
                closureRepo: closureRepo,
                realtimeSyncCase: realtime.case_,
              ),
              effects: FakeUiEffectPort(),
            );
            final desk = MyWorkCubit(
              userId: _author.id,
              myWorkCase: buildTestMyWorkCase(
                repo: MyWorkRepository(remote),
                beaconRepo: beaconRepo,
                attentionRepository: StubAttentionRepository(),
                realtimeSyncCase: realtime.case_,
              ),
            );
            try {
              await server.drain();
              await tester.pumpWidget(
                MaterialApp(
                  locale: const Locale('ru'),
                  theme: TenturaTheme.light(),
                  localizationsDelegates: L10n.localizationsDelegates,
                  supportedLocales: L10n.supportedLocales,
                  home: TenturaResponsiveScope(
                    child: MultiBlocProvider(
                      providers: [
                        BlocProvider<ProfileCubit>.value(
                          value: _AuthorProfileCubit(),
                        ),
                        BlocProvider<MyWorkCubit>.value(value: desk),
                      ],
                      child: Scaffold(
                        body: BlocBuilder<MyWorkCubit, MyWorkState>(
                          builder: (context, state) => ListView(
                            children: [
                              for (final vm in state.nonArchivedCards)
                                MyWorkCardRouter(vm: vm),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
              expect(view.state.beacon.status, BeaconStatus.open);
              expect(
                desk.state.nonArchivedCards.single.beacon.status,
                BeaconStatus.open,
              );
              // The Requests card renders its lifecycle as an uppercase eyebrow.
              final closedStatus = find.textContaining(
                RegExp(r'^ЗАКРЫТ(?: · |$)'),
              );
              expect(closedStatus, findsNothing);
              expect(tester.takeException(), isNull);
              final readsBeforeClose = deskReads();

              // No realtime hint or manual refresh: finish the desk reread
              // triggered by the mutation before checking the final card.
              var closeFinished = false;
              final closing = view
                  .closeBeacon(
                    expectedRequiresReviewWindow: false,
                  )
                  .whenComplete(() => closeFinished = true);
              await server.drain();
              expect(closeFinished, isTrue, reason: server.describe());
              final result = await closing;
              expect(closeCalls, 1);
              expect(result?.beaconId, _beaconId);
              expect(result?.state, BeaconStatus.closed.smallintValue);
              expect(deskReads(), greaterThan(readsBeforeClose));
              final card = [
                ...desk.state.nonArchivedCards,
                ...desk.state.archivedCards,
              ].singleWhere((card) => card.beaconId == _beaconId);
              expect(card.beacon.status, BeaconStatus.closed);
              expect(view.state.beacon.status, BeaconStatus.closed);
              await tester.pump();
              expect(closedStatus, findsOneWidget);
              expect(tester.takeException(), isNull);
            } finally {
              await tester.pumpWidget(const SizedBox.shrink());
              server.answerPending();
              await view.close();
              await desk.close();
              await beaconRepo.dispose();
              await realtime.port.dispose();
              await GetIt.I.unregister<ClosureRepository>();
              if (!hadLogger) await GetIt.I.unregister<Logger>();
              await remote.close();
            }
          }, () => server.client);
        });
      },
    );

    test(
      'matching beacon realtime hint refreshes the open Request and My Work card',
      () async {
        final realtime = buildTestRealtimeSync();
        final beaconRepo = _LiveBeaconRepository(realtime.port);
        final deskRepo = FakeMyWorkRepository()
          ..initResult = (
            authoredNonArchived: [beaconRepo.serverRequest],
            helpOfferedNonArchived: const [],
            obligationBeacons: const [],
            archivedCountHint: 0,
          );
        final effects = FakeUiEffectPort();
        final view = BeaconViewCubit(
          id: _beaconId,
          myProfile: _author,
          beaconViewCase: buildTestBeaconViewCase(
            beaconRepo: beaconRepo,
            realtimeSyncCase: realtime.case_,
          ),
          effects: effects,
        );
        final desk = MyWorkCubit(
          userId: _author.id,
          myWorkCase: buildTestMyWorkCase(
            repo: deskRepo,
            beaconRepo: beaconRepo,
            attentionRepository: StubAttentionRepository(),
            realtimeSyncCase: realtime.case_,
          ),
        );
        addTearDown(() async {
          await view.close();
          await desk.close();
          await beaconRepo.dispose();
          await realtime.port.dispose();
        });
        await Future.wait([
          view.stream.firstWhere((state) => state.beaconContextLoaded),
          desk.stream.firstWhere((state) => state.attentionLoaded),
        ]).timeout(const Duration(seconds: 2));
        expect(view.state.beacon.status, BeaconStatus.open);
        expect(desk.state.nonArchivedCards.single.beaconId, _beaconId);
        expect(
          desk.state.nonArchivedCards.single.beacon.status,
          BeaconStatus.open,
        );
        await pumpEventQueue(times: 30);
        final viewFetches = beaconRepo.fetchByIdCalls;

        realtime.port.emitChange(
          const RealtimeEntityChange(
            kind: RealtimeEntityKind.beacon,
            operation: RealtimeOperation.update,
            source: RealtimeChangeSource.serverInvalidation,
            aggregateId: 'Botherrequest',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 250));
        await pumpEventQueue(times: 30);
        expect(
          beaconRepo.fetchByIdCalls,
          viewFetches,
          reason: 'A hint for another Request must not refetch the open view',
        );
        expect(view.state.beacon.status, BeaconStatus.open);
        final deskFetches = deskRepo.fetchInitCallCount;

        beaconRepo.serverRequest = beaconRepo.serverRequest.copyWith(
          status: BeaconStatus.closed,
          updatedAt: DateTime.utc(2026, 10, 7, 12),
        );
        deskRepo.initResult = (
          authoredNonArchived: [beaconRepo.serverRequest],
          helpOfferedNonArchived: const [],
          obligationBeacons: const [],
          archivedCountHint: 0,
        );
        // The production repository projects this hint onto its invalidation
        // stream; neither cubit is manually refreshed.
        final viewClosed = view.stream
            .firstWhere((state) => state.beacon.status == BeaconStatus.closed)
            .timeout(burstCoalescerSettleTimeout);
        final deskClosed = desk.stream
            .firstWhere(
              (state) =>
                  [...state.nonArchivedCards, ...state.archivedCards].any(
                    (card) =>
                        card.beaconId == _beaconId &&
                        card.beacon.status == BeaconStatus.closed,
                  ),
            )
            .timeout(burstCoalescerSettleTimeout);
        realtime.port.emitChange(
          const RealtimeEntityChange(
            kind: RealtimeEntityKind.beacon,
            operation: RealtimeOperation.update,
            source: RealtimeChangeSource.serverInvalidation,
            aggregateId: _beaconId,
          ),
        );
        await Future.wait([viewClosed, deskClosed]);
        await pumpAfterHintBurst();

        expect(deskRepo.fetchInitCallCount, greaterThan(deskFetches));
        final card = [
          ...desk.state.nonArchivedCards,
          ...desk.state.archivedCards,
        ].singleWhere((card) => card.beaconId == _beaconId);
        expect(card.beaconId, _beaconId);
        expect(card.beacon.status, BeaconStatus.closed);
        expect(effects.emitted.whereType<ShowError>(), isEmpty);
        expect(
          beaconRepo.fetchByIdCalls,
          greaterThan(viewFetches),
          reason: 'The matching beacon hint must refetch the open Request',
        );
        expect(view.state.beacon.status, BeaconStatus.closed);
      },
    );
  });
}
