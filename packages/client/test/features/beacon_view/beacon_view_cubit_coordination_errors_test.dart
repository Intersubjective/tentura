import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/coordination_response_type.dart';
import 'package:tentura/features/beacon_threads/domain/entity/beacon_room_invalidation.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';

import '../../ui/effect/fake_ui_effect_port.dart';
import 'help_offer_author_seen_test_support.dart';

Beacon _openBeacon(String id) => Beacon.empty.copyWith(
  id: id,
  status: BeaconStatus.open,
  author: kAuthor,
);

class _FakeRoomRepo extends FakeBeaconViewRoomRepository {
  @override
  void notifyLocalInvalidation(BeaconRoomInvalidation invalidation) {}
}

class _ControllableCoordination extends FakeBeaconViewCoordinationRepository {
  _ControllableCoordination({required super.rows});

  Error? setCoordinationResponseError;
  Error? acceptHelpOfferError;
  Error? setRoleLabelError;
  Error? declineHelpOfferError;

  final setRoleLabelCalls =
      <({String beaconId, String offerUserId, String roleLabel})>[];

  @override
  Future<({BeaconStatus status, DateTime? updatedAt})> setCoordinationResponse({
    required String beaconId,
    required String offerUserId,
    required int responseType,
    required bool inviteToRoom,
    required bool removeFromRoom,
  }) async {
    if (setCoordinationResponseError != null) {
      throw setCoordinationResponseError!;
    }
    return super.setCoordinationResponse(
      beaconId: beaconId,
      offerUserId: offerUserId,
      responseType: responseType,
      inviteToRoom: inviteToRoom,
      removeFromRoom: removeFromRoom,
    );
  }

  @override
  Future<({BeaconStatus status, DateTime? updatedAt})> acceptHelpOffer({
    required String beaconId,
    required String offerUserId,
  }) async {
    if (acceptHelpOfferError != null) throw acceptHelpOfferError!;
    return super.acceptHelpOffer(
      beaconId: beaconId,
      offerUserId: offerUserId,
    );
  }

  @override
  Future<bool> setRoleLabel({
    required String beaconId,
    required String offerUserId,
    required String roleLabel,
  }) async {
    setRoleLabelCalls.add((
      beaconId: beaconId,
      offerUserId: offerUserId,
      roleLabel: roleLabel,
    ));
    if (setRoleLabelError != null) throw setRoleLabelError!;
    return true;
  }

  @override
  Future<({BeaconStatus status, DateTime? updatedAt})> declineHelpOffer({
    required String beaconId,
    required String offerUserId,
    required String reason,
  }) async {
    if (declineHelpOfferError != null) throw declineHelpOfferError!;
    return super.declineHelpOffer(
      beaconId: beaconId,
      offerUserId: offerUserId,
      reason: reason,
    );
  }
}

void main() {
  Future<(BeaconViewCubit, _ControllableCoordination, FakeUiEffectPort)>
  loaded() async {
    final beaconRepo = TrackingBeaconRepository()
      ..fetchByIdHandler = (id) async => _openBeacon(id);
    final coordination = _ControllableCoordination(rows: [pendingOfferRow()]);
    final effects = FakeUiEffectPort();
    final cubit = BeaconViewCubit(
      id: kAuthorSeenBeaconId,
      myProfile: kAuthor,
      beaconViewCase: buildTestBeaconViewCase(
        beaconRepo: beaconRepo,
        coordinationRepo: coordination,
        roomRepo: _FakeRoomRepo(),
      ),
      effects: effects,
    );
    addTearDown(() async {
      await cubit.close();
      await beaconRepo.dispose();
    });
    await waitFor(
      () =>
          cubit.state.beaconContextLoaded &&
          cubit.state.roomParticipantsLoaded &&
          cubit.state.helpOffers.isNotEmpty,
    );
    effects.clear();
    return (cubit, coordination, effects);
  }

  group('BeaconViewCubit coordination actions', () {
    test('setRoleLabel succeeds and calls coordination repository', () async {
      final (cubit, coordination, effects) = await loaded();

      await cubit.setRoleLabel(offerUserId: kOfferer.id, roleLabel: 'Driver');

      expect(coordination.setRoleLabelCalls, [
        (
          beaconId: kAuthorSeenBeaconId,
          offerUserId: kOfferer.id,
          roleLabel: 'Driver',
        ),
      ]);
      expect(effects.emitted.whereType<ShowError>(), isEmpty);
    });

    test(
      'setCoordinationResponse rolls back and emits ShowError on failure',
      () async {
        final (cubit, coordination, effects) = await loaded();
        final failure = StateError('coordination response failed');
        coordination.setCoordinationResponseError = failure;

        await expectLater(
          cubit.setCoordinationResponse(
            offerUserId: kOfferer.id,
            responseType: CoordinationResponseType.useful.smallintValue,
            inviteToRoom: true,
            removeFromRoom: false,
          ),
          throwsA(same(failure)),
        );

        expect(
          cubit.state.helpOffers.single.coordinationResponse,
          isNull,
        );
        expect(
          effects.emitted.whereType<ShowError>().map((e) => e.error).toList(),
          [same(failure)],
        );
      },
    );

    test('acceptHelpOffer rolls back and emits ShowError on failure', () async {
      final (cubit, coordination, effects) = await loaded();
      final failure = StateError('accept failed');
      coordination.acceptHelpOfferError = failure;

      await expectLater(
        cubit.acceptHelpOffer(offerUserId: kOfferer.id),
        throwsA(same(failure)),
      );

      expect(
        cubit.state.helpOffers.single.coordinationResponse,
        isNull,
      );
      expect(
        effects.emitted.whereType<ShowError>().map((e) => e.error).toList(),
        [same(failure)],
      );
    });

    test('setRoleLabel rolls back and emits ShowError on failure', () async {
      final (cubit, coordination, effects) = await loaded();
      final failure = StateError('role label failed');
      coordination.setRoleLabelError = failure;

      await expectLater(
        cubit.setRoleLabel(offerUserId: kOfferer.id, roleLabel: 'Driver'),
        throwsA(same(failure)),
      );

      expect(cubit.state.helpOffers.single.roleLabel, isNull);
      expect(
        effects.emitted.whereType<ShowError>().map((e) => e.error).toList(),
        [same(failure)],
      );
    });

    test(
      'declineHelpOffer rolls back and emits ShowError on failure',
      () async {
        final (cubit, coordination, effects) = await loaded();
        final failure = StateError('decline failed');
        coordination.declineHelpOfferError = failure;

        await expectLater(
          cubit.declineHelpOffer(offerUserId: kOfferer.id, reason: 'Full'),
          throwsA(same(failure)),
        );

        expect(
          cubit.state.helpOffers.single.coordinationResponse,
          isNull,
        );
        expect(
          effects.emitted.whereType<ShowError>().map((e) => e.error).toList(),
          [same(failure)],
        );
      },
    );
  });
}
