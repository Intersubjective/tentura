import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/help_offer_admission_action.dart';
import 'package:tentura/domain/entity/room_baton_data.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/features/beacon_threads/domain/entity/beacon_room_invalidation.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/room_cubit.dart';
import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/thread_host_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_baton_card.dart';
import 'package:tentura/features/beacon_view/data/repository/coordination_repository.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/screen/beacon_view_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/count_badge_expectations.dart';
import '../../support/remote_wire_harness.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'beacon_view_screen_harness.dart';
import 'help_offer_author_seen_test_support.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_threads_repository.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/threads_cubit.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/unread_marker_expectations.dart';
import '../beacon_threads/room_cubit_fakes.dart';

const _ask = 'Who can pick up the supplies?';

enum _OfferOnServer { absent, pending, admitted }

Map<String, dynamic> _offersResponse(_OfferOnServer offer) => {
  '__typename': 'query_root',
  'helpOffersWithCoordination': [
    if (offer != _OfferOnServer.absent)
      {
        '__typename': 'HelpOfferWithCoordinationRow',
        'beaconId': kAuthorSeenBeaconId,
        'userId': kOfferer.id,
        'message': 'I can bring the supplies',
        'status': 0,
        'createdAt': kOfferCreatedAt.toIso8601String(),
        'updatedAt': kOfferCreatedAt.toIso8601String(),
        'roomAccess': offer == _OfferOnServer.admitted
            ? RoomAccessBits.admitted
            : 0,
        'admissionAction': offer == _OfferOnServer.admitted
            ? HelpOfferAdmissionAction.accept.smallintValue
            : null,
        'offerKind': 0,
        'stakeState': 0,
        'isDirectAuthorForward': false,
        'user': {
          '__typename': 'User',
          'id': kOfferer.id,
          'displayName': kOfferer.displayName,
          'description': '',
          'trusts_viewer': false,
          'is_mutual_friend': false,
        },
      },
  ],
};

class _RoomWithCollectingBaton extends BeaconViewRecordingRoomCubit {
  _RoomWithCollectingBaton({required super.beaconId});

  @override
  RoomState get state => super.state.copyWith(
    myUserId: kAuthor.id,
    beaconStatus: BeaconStatus.open,
    messages: [
      RoomMessage(
        id: 'baton-message',
        beaconId: kAuthorSeenBeaconId,
        authorId: kAuthor.id,
        author: kAuthor,
        body: _ask,
        createdAt: kOfferCreatedAt,
        semanticMarker: BeaconRoomSemanticMarker.baton,
        baton: const RoomBatonAuthorData(
          id: 'collecting-baton',
          status: RoomBatonStatus.collecting,
          candidates: [
            RoomBatonCandidate(
              userId: 'invited-volunteer',
              title: 'Pat',
              tier: 0,
              response: RoomBatonResponse.waiting,
            ),
          ],
          allAnswered: false,
          eligibleCount: 0,
        ),
      ),
    ],
  );

  @override
  Stream<RoomState> get stream => Stream.value(state);
}

void registerWireDiscussionBadgeContrast() {
  tearDown(unregisterBeaconViewHarnessGetIt);

  for (final theme in unreadMarkerThemes) {
    testWidgets(
      'Unread marker: three unread replies from the server reach the Discussion tab in ${theme.brightness.name}',
      (tester) async {
        registerRoomCubitProfileCubit(kAuthor.id);
        final realtime = buildTestRealtimeSync();
        addTearDown(realtime.port.dispose);
        final sent = <WireSent>[];
        await withRemoteWire(
          {
            'BeaconThreadsList': {
              '__typename': 'query_root',
              'beaconThreads': [
                {
                  '__typename': 'v2_BeaconThreadRow',
                  'threadId': 'general',
                  'threadKind': 'general',
                  'messageCount': 3,
                  'unreadCount': 3,
                  'lastSeenAt': null,
                  'lastMessageAt': '2026-01-04T02:58:00Z',
                  'lastMessageAuthorId': kOfferer.id,
                  'lastMessagePreview': null,
                },
              ],
            },
          },
          sent,
          (remote) async {
            final repo = BeaconThreadsRepository(remote, realtime.port);
            final threads = ThreadsCubit(
              beaconId: kAuthorSeenBeaconId,
              beaconThreadsCase: roomCubitMakeCase(
                repo,
                realtimeSyncCase: realtime.case_,
              ),
            );
            addTearDown(repo.dispose);
            addTearDown(threads.close);
            await threads.fetch();
            expect(
              sent.map((request) => request.operationName),
              contains('BeaconThreadsList'),
            );
            await pumpBeaconViewHarness(
              tester,
              size: const Size(375, 667),
              locale: const Locale('ru'),
              beaconState: beaconViewHarnessAuthorState(
                beaconId: kAuthorSeenBeaconId,
                authorId: kAuthor.id,
              ),
              threadsState: threads.state,
              threadsCubit: threads,
              brightness: theme.brightness,
            );
            final tab = find.byKey(TestIds.key(TestIds.beaconTabRoom));
            expect(tester.takeException(), isNull);
            expectUnreadMarker(
              tester,
              find.descendant(of: tab, matching: countBadgeWithLabel('3')),
              label: '3',
              surfaces: [theme.scaffoldBackgroundColor],
            );
          },
          sessionSubject: kAuthor.id,
        );
      },
    );
  }
}

void main() {
  tearDown(unregisterBeaconViewHarnessGetIt);

  testWidgets(
    'the text-only People tab counts live offers until admission, never baton asks',
    (
      tester,
    ) async {
      var offerOnServer = _OfferOnServer.absent;
      final requests = <WireSent>[];
      final repo = TrackingBeaconRepository()
        ..fetchByIdHandler = (_) async => authorSeenBeacon();
      final roomRepo = FakeBeaconViewRoomRepository();
      addTearDown(repo.dispose);
      addTearDown(roomRepo.dispose);
      final host = ThreadHostCubit(
        beaconId: kAuthorSeenBeaconId,
        roomCubitFactory:
            ({
              required beaconId,
              threadItemId,
              initialUnreadAnchorAt,
              capabilities = const RoomCapabilities.request(),
            }) => _RoomWithCollectingBaton(beaconId: beaconId),
      );

      // Keep the HTTP transport alive across frames and both realtime refreshes.
      late Completer<void> finished;
      late Future<void> wireSession;
      final cubit = (await tester.runAsync(() async {
        final ready = Completer<BeaconViewCubit>();
        finished = Completer<void>();
        wireSession = withRemoteWire(
          const {},
          requests,
          (remote) async {
            final cubit = BeaconViewCubit(
              id: kAuthorSeenBeaconId,
              myProfile: kAuthor,
              beaconViewCase: buildTestBeaconViewCase(
                beaconRepo: repo,
                coordinationRepo: CoordinationRepository(remote),
                roomRepo: roomRepo,
              ),
              effects: FakeUiEffectPort(),
            );
            try {
              await waitFor(() => cubit.state.beaconContextLoaded);
              ready.complete(cubit);
              await finished.future;
            } catch (error, stack) {
              if (!ready.isCompleted) ready.completeError(error, stack);
              rethrow;
            } finally {
              await cubit.close();
            }
          },
          responseFor: (request) async {
            expect(request.operationName, 'HelpOffersWithCoordination');
            expect(request.variables['beaconId'], kAuthorSeenBeaconId);
            return _offersResponse(offerOnServer);
          },
        );
        return ready.future.timeout(const Duration(seconds: 5));
      }))!;

      try {
        await pumpBeaconViewHarness(
          tester,
          size: const Size(720, 800),
          beaconState: cubit.state,
          beaconViewCubit: cubit,
          threadsState: beaconViewHarnessThreadsState(authorId: kAuthor.id),
          host: host,
        );
        await tapBeaconChatTabAndWaitForRoom(tester);
        final baton = find.byType(RoomBatonCard);
        expect(baton, findsOneWidget);
        expect(
          tester.widget<RoomBatonCard>(baton).baton.status,
          RoomBatonStatus.collecting,
        );
        final screen = find.byType(BeaconViewScreen);
        final mountedScreen = tester.element(screen);
        final people = find.byKey(TestIds.key(TestIds.beaconTabPeople));
        final badge = find.descendant(
          of: people,
          matching: find.byType(TenturaCountBadge),
        );
        expect(people, findsOneWidget);
        expect(badge, findsNothing);

        Future<void> refresh(
          _OfferOnServer next,
          bool Function(BeaconViewState) loaded,
        ) async {
          await tester.runAsync(() async {
            offerOnServer = next;
            final updated = cubit.stream
                .firstWhere(loaded)
                .timeout(const Duration(seconds: 5));
            roomRepo.emitRoomInvalidation(
              const BeaconRoomInvalidation(
                beaconId: kAuthorSeenBeaconId,
                entityType: BeaconRoomEntityType.helpOffer,
              ),
            );
            await updated;
          });
          await tester.pumpAndSettle();
        }

        await refresh(
          _OfferOnServer.pending,
          (state) => state.helpOffers.isNotEmpty,
        );
        final tokens = tester.element(people).tt;
        expectCountBadge(
          tester,
          badge: badge,
          count: '1',
          background: tokens.attentionCounter,
          foreground: tokens.onAttentionCounter,
        );
        expect(baton, findsOneWidget);

        await refresh(
          _OfferOnServer.admitted,
          (state) =>
              state.helpOffers.single.roomAccess == RoomAccessBits.admitted,
        );
        expect(requests, hasLength(greaterThanOrEqualTo(3)));
        expect(tester.element(screen), same(mountedScreen));
        expect(badge, findsNothing);
        expect(baton, findsOneWidget);
        expect(tester.takeException(), isNull);
        expect(
          find.descendant(
            of: people,
            matching: find.text(
              lookupL10n(const Locale('en')).labelBeaconTabPeople,
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: people, matching: find.byType(Icon)),
          findsNothing,
        );
      } finally {
        // Release the widget's subscriptions before closing the live wire cubit.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        final hostClosed = host.close();
        await tester.pump();
        await hostClosed;
        await tester.runAsync(() async {
          finished.complete();
          await wireSession.timeout(const Duration(seconds: 5));
        });
      }
    },
  );
}
