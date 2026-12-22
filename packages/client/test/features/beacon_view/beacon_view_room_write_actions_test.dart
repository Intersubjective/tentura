import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/features/beacon_plan/domain/entity/beacon_plan.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/room_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_app_bar_overflow.dart';

import '../beacon_plan/beacon_plan_test_support.dart';

class _FakeRoomCubit extends Mock implements RoomCubit {
  _FakeRoomCubit(this._state);

  final RoomState _state;

  @override
  RoomState get state => _state;

  @override
  bool get isClosed => false;
}

class _FakeBuildContext extends Fake implements BuildContext {}

void main() {
  BeaconParticipant admitted(String userId) => BeaconParticipant(
    id: 'p-$userId',
    beaconId: 'b1',
    userId: userId,
    role: BeaconParticipantRoleBits.helper,
    status: 0,
    roomAccess: RoomAccessBits.admitted,
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
  );

  test('update plan null when discussion or plan locked', () {
    final locked = _FakeRoomCubit(
      RoomState(
        myUserId: 'me',
        beaconStatus: BeaconStatus.closed,
        participants: [admitted('me')],
      ),
    );
    expect(
      beaconViewRoomUpdatePlanAction(
        context: _FakeBuildContext(),
        roomCubit: locked,
        inRoomSurface: true,
      ),
      isNull,
    );
  });

  test('overflow update plan only when plan has steps (#1632)', () {
    void action() {}
    const empty = BeaconPlan(beaconId: 'b1');
    final json = jsonDecode(planJson()) as Map<String, Object?>;
    final withSteps = BeaconPlan.decode(jsonEncode(json));
    expect(
      beaconViewOverflowUpdatePlanAction(
        roomUpdatePlanAction: action,
        plan: empty,
      ),
      isNull,
    );
    expect(
      beaconViewOverflowUpdatePlanAction(
        roomUpdatePlanAction: action,
        plan: withSteps,
      ),
      same(action),
    );
    expect(
      beaconViewOverflowUpdatePlanAction(
        roomUpdatePlanAction: null,
        plan: withSteps,
      ),
      isNull,
    );
  });

  test('update plan gated by canUpdatePlan', () {
    final writable = _FakeRoomCubit(
      RoomState(
        myUserId: 'me',
        beaconStatus: BeaconStatus.open,
        participants: [admitted('me')],
      ),
    );
    // updatePlan needs L10n.of(context); gate itself is RoomState.canUpdatePlan.
    expect(writable.state.canUpdatePlan, isTrue);
    expect(
      _FakeRoomCubit(
        const RoomState(beaconStatus: BeaconStatus.open),
      ).state.canUpdatePlan,
      isFalse,
    );
  });
}
