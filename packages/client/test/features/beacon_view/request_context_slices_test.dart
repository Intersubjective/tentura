import 'dart:async';

import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_helper_hud_actions.dart';
import 'package:tentura/features/closure/domain/entity/beacon_close_result.dart';
import 'package:tentura/features/closure/domain/entity/closure_role.dart';
import 'package:tentura/features/closure/domain/entity/closure_state.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/entity/forward_edge.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'beacon_view_case_test_support.dart';
import 'beacon_view_initial_load_test.dart' show pumpUntil;
import 'request_context_expectations.dart';

const _requestId = 'Bcontext';
const _author = Profile(id: 'Uauthor', displayName: 'Author');
const _helper = Profile(id: 'Uhelper', displayName: 'Helper');
const _unavailable = RemoteApiException('Context read unavailable');
final _now = DateTime.utc(2026, 11);

Beacon _request({
  BeaconStatus status = BeaconStatus.open,
  bool canReadInvolvement = true,
  BeaconAccessLevel accessLevel = BeaconAccessLevel.author,
}) => Beacon(
  id: _requestId,
  author: _author,
  title: 'Bring the ladder',
  createdAt: _now,
  updatedAt: _now,
  status: status,
  accessLevel: accessLevel,
  canReadInvolvement: canReadInvolvement,
);

BeaconParticipant _member(String id) => BeaconParticipant(
  id: 'P$id',
  beaconId: _requestId,
  userId: id,
  role: BeaconParticipantRoleBits.helper,
  status: 0,
  roomAccess: RoomAccessBits.admitted,
  createdAt: _now,
  updatedAt: _now,
);

FakeHelpOfferCoordinationRow _offer(String id) => (
  beaconId: _requestId,
  userId: id,
  user: Profile(id: id, displayName: 'Helper $id'),
  message: 'I can bring the ladder',
  roleLabel: null,
  status: 0,
  withdrawReason: null,
  createdAt: _now,
  updatedAt: _now,
  editedAt: null,
  responseType: null,
  responseUpdatedAt: null,
  responseAuthorUserId: null,
  roomAccess: RoomAccessBits.admitted,
  admissionAction: null,
  lastDeclineReason: null,
  lastRemoveReason: null,
  stakeState: 0,
  offerKind: 0,
  isDirectAuthorForward: false,
  authorSeenAt: null,
  backupDecisionPending: null,
);

ForwardEdge _forward(String id) => ForwardEdge(
  id: id,
  beaconId: _requestId,
  createdAt: _now,
  sender: _author,
  recipient: const Profile(id: 'Urecipient', displayName: 'Recipient'),
);

ClosureState _closure(int epoch) => ClosureState(
  epoch: epoch,
  status: 0,
  role: ClosureRole.author,
  members: const [],
  closesAt: _now.add(const Duration(days: 1)),
);

class _Offers extends FakeBeaconViewCoordinationRepository {
  Future<List<FakeHelpOfferCoordinationRow>> Function() all = () async => [];
  Future<FakeHelpOfferCoordinationRow?> Function() own = () async => null;

  @override
  Future<List<FakeHelpOfferCoordinationRow>> fetchHelpOffersWithCoordination({
    required String beaconId,
  }) => all();

  @override
  Future<FakeHelpOfferCoordinationRow?> fetchMyHelpOffer({
    required String beaconId,
  }) => own();
}

class _Membership extends FakeBeaconViewRoomRepository {
  Future<List<BeaconParticipant>> Function() read = () async => [];

  @override
  Future<List<BeaconParticipant>> fetchParticipants(String beaconId) => read();
}

class _Forwards extends FakeBeaconViewForwardRepository {
  Future<List<ForwardEdge>> Function() read = () async => [];

  @override
  Future<List<ForwardEdge>> fetchEdges({required String beaconId}) => read();

  @override
  Future<BeaconInvolvementData> fetchInvolvementForBeacon(
    Beacon beacon,
  ) async => (
    beacon: beacon,
    forwardedToIds: const <String>{},
    helpOfferedIds: const <String>{},
    withdrawnIds: const <String>{},
    declinedOfferIds: const <String>{},
    rejectedIds: const <String>{},
    watchingIds: const <String>{},
    onwardForwarderIds: const <String>{},
    myForwardedRecipientNotes: const <String, String>{},
    myForwardedRecipientEdgeIds: const <String, String>{},
    myForwardedRecipientReadAts: const <String, DateTime?>{},
    myForwardedRecipientHasOnwardChild: const <String, bool>{},
    myForwardedRecipientRejected: const <String, bool>{},
  );

  @override
  Future<Map<String, List<String>>> fetchReasonsByBeacon({
    required String beaconId,
  }) async => {};
}

class _Closure extends FakeBeaconViewClosureRepository {
  Future<ClosureState> Function() read = () async => _closure(1);
  void Function(BeaconStatus)? onTransition;

  @override
  Future<BeaconCloseResult> beaconClose({
    required String beaconId,
    bool successConfirmed = false,
  }) async {
    onTransition?.call(BeaconStatus.reviewOpen);
    return BeaconCloseResult(
      beaconId: beaconId,
      state: 0,
      requiresReviewWindow: true,
    );
  }

  @override
  Future<BeaconLifecycleMutationResult> beaconReopen(String beaconId) async {
    onTransition?.call(BeaconStatus.open);
    return BeaconLifecycleMutationResult(
      beaconId: beaconId,
      state: BeaconStatus.open.smallintValue,
    );
  }

  @override
  Future<ClosureState> fetchState(String beaconId) => read();
}

class _RequestReads {
  _RequestReads(this.beacon) {
    closure.onTransition = (status) {
      beacon = beacon.copyWith(status: status);
    };
  }

  Beacon beacon;
  final membership = _Membership();
  final offers = _Offers();
  final forwards = _Forwards();
  final closure = _Closure();

  BeaconViewCubit open({Profile viewer = _author}) {
    final realtime = buildTestRealtimeSync();
    final beacons = TrackingBeaconRepository()
      ..fetchByIdHandler = (_) async => beacon;
    final cubit = BeaconViewCubit(
      id: _requestId,
      myProfile: viewer,
      beaconViewCase: buildTestBeaconViewCase(
        beaconRepo: beacons,
        roomRepo: membership,
        coordinationRepo: offers,
        forward: forwards,
        closureRepo: closure,
        realtimeSyncCase: realtime.case_,
      ),
      effects: FakeUiEffectPort(),
    );
    addTearDown(() async {
      await cubit.close();
      await beacons.dispose();
      await membership.dispose();
      await forwards.dispose();
      await realtime.port.dispose();
    });
    return cubit;
  }

  void answerWith(String memberId, ForwardEdge edge, ClosureState snapshot) {
    membership.read = () async => [_member(memberId)];
    offers.all = () async => [_offer(memberId)];
    forwards.read = () async => [edge];
    closure.read = () async => snapshot;
  }
}

bool _hasOfferHelp(BeaconViewState state) {
  final l10n = lookupL10n(const Locale('en'));
  return buildBeaconHelperHudActions(
    l10n: l10n,
    state: state,
    onOfferHelp: () {},
  ).primary.any((action) => action.label == l10n.labelOfferHelp);
}

void main() {
  test('an unreadable own offer does not let the viewer offer again', () async {
    final reads = _RequestReads(
      _request(
        canReadInvolvement: false,
        accessLevel: BeaconAccessLevel.observer,
      ),
    );
    final attempted = Completer<void>();
    reads.offers.own = () async {
      attempted.complete();
      throw _unavailable;
    };
    final cubit = reads.open(viewer: _helper);
    await attempted.future.timeout(const Duration(seconds: 2));
    await Future<void>.delayed(Duration.zero);
    final failed = cubit.state;

    reads.offers.own = () async => null;
    await cubit.retryInitialLoad();
    expect(cubit.state.beaconContextLoaded, isTrue);
    expect(
      _hasOfferHelp(cubit.state),
      isTrue,
      reason: 'the successful read found no offer',
    );
    expect(
      (authoritativeHelpOffered(failed), _hasOfferHelp(failed)),
      (null, false),
      reason: 'a failed read neither answers no nor enables another offer',
    );
    expect(contextPhase(failed, ContextRead.gate), 'failed');
    expect(contextPhase(failed, ContextRead.ownOffer), 'failed');
    expect(contextSliceLoadedEmpty(cubit.state, ContextRead.ownOffer), isTrue);
    expect(authoritativeHelpOffered(cubit.state), isFalse);
  });

  test(
    'an author can use the Request when offers fail and recover them on reload',
    () async {
      final reads = _RequestReads(_request());
      final attempted = Completer<void>();
      reads.offers.all = () async {
        attempted.complete();
        throw _unavailable;
      };
      final cubit = reads.open();
      await attempted.future.timeout(const Duration(seconds: 2));
      await Future<void>.delayed(Duration.zero);
      final failed = cubit.state;

      reads.offers.all = () async => [_offer(_helper.id)];
      await cubit.refreshAfterClosureReview();
      expect(cubit.state.helpOffers.map((offer) => offer.user.id), [
        _helper.id,
      ]);
      expect(
        failed.load,
        isA<BeaconViewReady>(),
        reason: 'failed offers do not block the rest of the Request',
      );
      expect(failed.roomParticipantsLoaded, isTrue);
      expect(contextPhase(failed, ContextRead.offers), 'failed');
      expect(offersLoadError(failed), isNotNull);
      expect(contextPhase(cubit.state, ContextRead.offers), 'loaded');
      expect(offersLoadError(cubit.state), isNull);
      expect(
        failed.firstLoadDone,
        isTrue,
        reason: 'available context can render',
      );
    },
  );

  test(
    'a failed forwards read stays retryable without blocking the Request',
    () async {
      final reads = _RequestReads(_request());
      var failedReads = 0;
      reads.forwards.read = () async {
        failedReads++;
        throw _unavailable;
      };
      final cubit = reads.open();
      await pumpUntil(cubit.stream, () => cubit.state.beaconContextLoaded);
      final failed = cubit.state;

      final edge = _forward('Fretried');
      reads.forwards.read = () async => [edge];
      await cubit.loadForwards();
      expect(cubit.state.forwardsLoaded, isTrue);
      expect(cubit.state.myForwards, [edge]);
      expect(failed.load, isA<BeaconViewReady>());
      expect(failedReads, greaterThan(0));
      expect(
        failed.forwardsLoad,
        isNot(
          anyOf(ForwardsLoad.loaded, ForwardsLoad.idle, ForwardsLoad.loading),
        ),
        reason: 'the read is finished and failed, not unrequested or empty',
      );
    },
  );

  test(
    'an unsuccessful background refresh keeps the last usable Request context',
    () async {
      final reads = _RequestReads(_request(status: BeaconStatus.reviewOpen));
      final edge = _forward('Fprevious');
      final snapshot = _closure(3);
      reads.answerWith(_helper.id, edge, snapshot);
      final cubit = reads.open();
      await pumpUntil(cubit.stream, () => cubit.state.beaconContextLoaded);
      await cubit.loadForwards();
      final before = cubit.state;
      expect(before.closureState, snapshot);
      expect(before.myForwards, [edge]);
      expect(before.roomParticipants.map((member) => member.userId), [
        _helper.id,
      ]);
      expect(before.helpOffers.map((offer) => offer.user.id), [_helper.id]);

      final attempted = <String>[];
      Future<Never> fail(String slice) async {
        attempted.add(slice);
        throw _unavailable;
      }

      reads.membership.read = () => fail('membership');
      reads.offers.all = () => fail('offers');
      reads.forwards.read = () => fail('forwards');
      reads.closure.read = () => fail('closure');
      final states = <BeaconViewState>[];
      final subscription = cubit.stream.listen(states.add);
      addTearDown(subscription.cancel);
      await cubit.refreshAfterClosureReview();
      final after = cubit.state;

      expect(
        attempted,
        unorderedEquals(['membership', 'offers', 'forwards', 'closure']),
      );
      expect(
        [after, ...states].map((state) => state.beaconContextLoaded),
        everyElement(isTrue),
      );
      expect(after.closureState, before.closureState);
      expect(after.roomParticipants, before.roomParticipants);
      expect(after.myForwards, before.myForwards);
      expect(
        after.forwardsLoaded,
        isTrue,
        reason: 'retained forwards remain usable',
      );
      expect(
        after.helpOffers.map((offer) => (offer.user.id, offer.message)),
        before.helpOffers.map((offer) => (offer.user.id, offer.message)),
      );
      expect(
        [
          after,
          ...states,
        ].map((state) => contextPhase(state, ContextRead.gate)),
        everyElement('loaded'),
      );
      for (final slice in [
        ContextRead.membership,
        ContextRead.offers,
        ContextRead.closure,
      ]) {
        expect(contextPhase(after, slice), 'lastGood', reason: slice.name);
      }
    },
  );

  test(
    'late context responses cannot overwrite a more recent refresh',
    () async {
      final reads = _RequestReads(_request(status: BeaconStatus.reviewOpen));
      final cubit = reads.open();
      await pumpUntil(cubit.stream, () => cubit.state.beaconContextLoaded);
      await cubit.loadForwards();
      expect(cubit.state.forwardsLoaded, isTrue);

      final membership = Completer<List<BeaconParticipant>>();
      final offers = Completer<List<FakeHelpOfferCoordinationRow>>();
      final forwards = Completer<List<ForwardEdge>>();
      final closure = Completer<ClosureState>();
      final dispatched = Completer<void>();
      var started = 0;
      Future<T> hold<T>(Completer<T> response) {
        if (++started == 4) dispatched.complete();
        return response.future;
      }

      reads.membership.read = () => hold(membership);
      reads.offers.all = () => hold(offers);
      reads.forwards.read = () => hold(forwards);
      reads.closure.read = () => hold(closure);
      final older = cubit.refreshAfterClosureReview();
      final newerEdge = _forward('Fnewer');
      final newerClosure = _closure(3);
      try {
        await dispatched.future.timeout(const Duration(seconds: 2));
        reads.answerWith('Unewer', newerEdge, newerClosure);
        await cubit.refreshAfterClosureReview().timeout(
          const Duration(seconds: 2),
        );
        expect(cubit.state.roomParticipants.single.userId, 'Unewer');
        expect(cubit.state.helpOffers.single.user.id, 'Unewer');
        expect(cubit.state.myForwards, [newerEdge]);
        expect(cubit.state.closureState, newerClosure);
      } finally {
        membership.complete([_member('Uolder')]);
        offers.complete([_offer('Uolder')]);
        forwards.complete([_forward('Folder')]);
        closure.complete(_closure(2));
        await older.timeout(const Duration(seconds: 2));
      }
      final state = cubit.state;
      expect(state.beaconContextLoaded, isTrue);
      expect(state.roomParticipantsLoaded, isTrue);
      expect(state.forwardsLoaded, isTrue);
      expect(
        (
          state.roomParticipants.single.userId,
          state.helpOffers.single.user.id,
          state.myForwards.single,
          state.closureState,
        ),
        ('Unewer', 'Unewer', newerEdge, newerClosure),
      );
      for (final slice in [
        ContextRead.gate,
        ContextRead.membership,
        ContextRead.offers,
        ContextRead.closure,
      ]) {
        expect(contextPhase(state, slice), 'loaded', reason: slice.name);
      }
    },
  );

  test(
    'the first final check loads closure and keeps a newer snapshot over its late first read',
    () async {
      final reads = _RequestReads(_request());
      final requested = Completer<void>();
      final firstResponse = Completer<ClosureState>();
      var closureReads = 0;
      reads.closure.read = () {
        closureReads++;
        requested.complete();
        return firstResponse.future;
      };
      final cubit = reads.open();
      await pumpUntil(cubit.stream, () => cubit.state.beaconContextLoaded);
      expect(cubit.state.beacon.status, BeaconStatus.open);
      expect(cubit.state.closureState, isNull);
      expect(closureReads, 0, reason: 'open Requests have no closure to read');

      final closing = cubit.closeBeacon(expectedRequiresReviewWindow: true);
      final latest = _closure(1).copyWith(extensionsUsed: 1);
      try {
        await requested.future.timeout(const Duration(seconds: 2));
        expect(cubit.state.beacon.status, BeaconStatus.reviewOpen);
        expect(cubit.state.closureState, isNull);
        reads.closure.read = () async {
          closureReads++;
          return latest;
        };
        await cubit.refreshClosureState().timeout(const Duration(seconds: 2));
        expect(closureReads, 2);
        expect(cubit.state.closureState, latest);
      } finally {
        firstResponse.complete(_closure(1));
        final result = await closing.timeout(const Duration(seconds: 2));
        expect(result?.beaconStatus, BeaconStatus.reviewOpen);
      }
      expect(
        cubit.state.closureState,
        latest,
        reason: 'the older initial closure reply arrived last',
      );
    },
  );

  test(
    'a new final check discards the previous closure and ignores its late read',
    () async {
      final reads = _RequestReads(_request(status: BeaconStatus.reviewOpen));
      final previous = _closure(1);
      reads.closure.read = () async => previous;
      final cubit = reads.open();
      await pumpUntil(cubit.stream, () => cubit.state.beaconContextLoaded);
      expect(cubit.state.closureState, previous);

      final stale = Completer<ClosureState>();
      reads.closure.read = () => stale.future;
      final readingPreviousEpoch = cubit.refreshClosureState();
      final next = _closure(2);
      try {
        await cubit.reopenBeacon();
        expect(cubit.state.beacon.status, BeaconStatus.open);
        expect(cubit.state.closureState, isNull);

        final requested = Completer<void>();
        final response = Completer<ClosureState>();
        reads.closure.read = () {
          requested.complete();
          return response.future;
        };
        final enteringReview = cubit.closeBeacon(
          expectedRequiresReviewWindow: true,
        );
        try {
          await requested.future.timeout(const Duration(seconds: 2));
          expect(cubit.state.beacon.status, BeaconStatus.reviewOpen);
          expect(
            cubit.state.closureState,
            isNull,
            reason: 'the new final check is still loading',
          );
        } finally {
          response.complete(next);
          final result = await enteringReview.timeout(
            const Duration(seconds: 2),
          );
          expect(result?.beaconStatus, BeaconStatus.reviewOpen);
        }
        expect(cubit.state.closureState, next);
      } finally {
        stale.complete(previous);
        await readingPreviousEpoch.timeout(const Duration(seconds: 2));
      }
      expect(
        cubit.state.closureState,
        next,
        reason: 'the old epoch answered after the new one',
      );
    },
  );
}
