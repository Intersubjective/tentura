import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_people_lens.dart';
import 'package:tentura/domain/entity/beacon_people_optimistic.dart';
import 'package:tentura/domain/entity/beacon_people_row.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/commitment_stake_state.dart';
import 'package:tentura/domain/entity/coordination_response_type.dart';
import 'package:tentura/domain/entity/help_offer_admission_action.dart';
import 'package:tentura/domain/entity/profile.dart';

Beacon _beacon({required String authorId}) {
  final t = DateTime.utc(2025);
  return Beacon(
    id: 'B1',
    title: 'Test',
    author: Profile(id: authorId, displayName: 'Author'),
    createdAt: t,
    updatedAt: t,
  );
}

BeaconParticipant _participant({
  required String userId,
  int roomAccess = RoomAccessBits.admitted,
  int role = BeaconParticipantRoleBits.helper,
}) {
  final t = DateTime.utc(2025, 1, 2);
  return BeaconParticipant(
    id: 'P-$userId',
    beaconId: 'B1',
    userId: userId,
    role: role,
    status: BeaconParticipantStatusBits.committed,
    roomAccess: roomAccess,
    createdAt: t,
    updatedAt: t,
    userTitle: 'User $userId',
  );
}

BeaconPeopleHelpOfferInput _offer({
  required String userId,
  CoordinationResponseType? response,
  int? roomAccess,
}) => BeaconPeopleHelpOfferInput(
  userId: userId,
  profile: Profile(id: userId, displayName: userId),
  isWithdrawn: false,
  roomAccess: roomAccess,
  coordinationResponse: response,
);

void main() {
  for (final usesRoster in [true, false]) {
    test(
      'People lens preserves helper photo ${usesRoster ? 'with an unnamed roster profile' : 'without an admitted roster'}',
      () {
        final beacon = _beacon(authorId: 'auth');
        final participant = _participant(userId: 'helper').copyWith(
          userTitle: 'Ann',
          userHasPicture: true,
          userImageId: 'img1',
        );
        final rows = usesRoster
            ? activeHelpersFromAdmittedRoster(
                beacon: beacon,
                admittedHelpers: const [Profile(id: 'helper')],
                roomParticipants: [participant],
              )
            : classifyBeaconPeopleSections(
                beacon: beacon,
                helpOffers: const [],
                roomParticipants: [participant],
                viewerUserId: 'auth',
              ).activeHelpers;
        final helper = rows.singleWhere((row) => row.userId == 'helper');
        expect(helper.profile.displayName, 'Ann');
        expect(helper.profile.image?.id, 'img1');
      },
    );
  }

  test('a helper whose participation the author ended is not a declined '
      'offer (#701)', () {
    final sections = classifyBeaconPeopleSections(
      beacon: _beacon(authorId: 'auth'),
      helpOffers: const [
        BeaconPeopleHelpOfferInput(
          userId: 'ended',
          profile: Profile(id: 'ended', displayName: 'Helper Two'),
          isWithdrawn: false,
          roomAccess: RoomAccessBits.none,
          coordinationResponse: CoordinationResponseType.useful,
          admissionAction: HelpOfferAdmissionAction.remove,
          lastRemoveReason: 'Plans changed',
        ),
        BeaconPeopleHelpOfferInput(
          userId: 'declined',
          profile: Profile(id: 'declined', displayName: 'Declined'),
          isWithdrawn: false,
          coordinationResponse: CoordinationResponseType.notSuitable,
          admissionAction: HelpOfferAdmissionAction.decline,
        ),
      ],
      roomParticipants: const [],
      viewerUserId: 'auth',
    );
    expect(sections.notFitting.map((r) => r.userId), ['declined']);
    expect(sections.participationEnded.map((r) => r.userId), ['ended']);
    expect(sections.willingToHelp, isEmpty);
    expect(sections.activeHelpers.map((r) => r.userId), ['auth']);
  });

  test('each user has one helper bucket with not fitting before pending', () {
    for (final reverse in [false, true]) {
      final offers = [
        _offer(userId: 'h1'),
        _offer(userId: 'h1', response: CoordinationResponseType.notSuitable),
        _offer(userId: 'h1'),
        _offer(userId: 'h2'),
        _offer(userId: 'h2'),
        _offer(userId: 'h3', response: CoordinationResponseType.notSuitable),
        _offer(userId: 'h3', roomAccess: RoomAccessBits.admitted),
      ];
      final sections = classifyBeaconPeopleSections(
        beacon: _beacon(authorId: 'auth'),
        helpOffers: reverse ? offers.reversed.toList() : offers,
        roomParticipants: const [],
        viewerUserId: 'auth',
      );
      expect(sections.activeHelpers.map((r) => r.userId), ['auth', 'h3']);
      expect(sections.notFitting.map((r) => r.userId), ['h1']);
      expect(sections.willingToHelp.map((r) => r.userId), ['h2']);
    }
  });

  test('author is always first in active helpers', () {
    final sections = classifyBeaconPeopleSections(
      beacon: _beacon(authorId: 'auth'),
      helpOffers: const [],
      roomParticipants: const [],
      viewerUserId: 'viewer',
    );
    expect(sections.activeHelpers.length, 1);
    expect(sections.activeHelpers.first.isAuthor, isTrue);
    expect(sections.activeHelpers.first.userId, 'auth');
  });

  test('admitted via helpOffer.roomAccess lands in active helpers', () {
    final sections = classifyBeaconPeopleSections(
      beacon: _beacon(authorId: 'auth'),
      helpOffers: [
        _offer(userId: 'h1', roomAccess: RoomAccessBits.admitted),
      ],
      roomParticipants: const [],
      viewerUserId: 'viewer',
    );
    expect(sections.activeHelpers.map((r) => r.userId), ['auth', 'h1']);
    expect(sections.willingToHelp, isEmpty);
  });

  test('null response and not admitted → willing to help', () {
    final sections = classifyBeaconPeopleSections(
      beacon: _beacon(authorId: 'auth'),
      helpOffers: [_offer(userId: 'h1')],
      roomParticipants: const [],
      viewerUserId: 'viewer',
    );
    expect(sections.willingToHelp.single.userId, 'h1');
    expect(sections.notFitting, isEmpty);
  });

  test('response and not admitted → not fitting', () {
    final sections = classifyBeaconPeopleSections(
      beacon: _beacon(authorId: 'auth'),
      helpOffers: [
        _offer(
          userId: 'h1',
          response: CoordinationResponseType.notSuitable,
        ),
      ],
      roomParticipants: const [],
      viewerUserId: 'viewer',
    );
    expect(sections.notFitting.single.userId, 'h1');
    expect(sections.willingToHelp, isEmpty);
  });

  // #399: once the server drops the earlier answer, a helper who withdrew
  // (room access revoked) and offered again is a fresh, pending offer.
  test('re-offer after withdrawal without answer → willing to help', () {
    final sections = classifyBeaconPeopleSections(
      beacon: _beacon(authorId: 'auth'),
      helpOffers: [_offer(userId: 'h1')],
      roomParticipants: [
        _participant(userId: 'h1', roomAccess: RoomAccessBits.none),
      ],
      viewerUserId: 'auth',
    );
    expect(sections.willingToHelp.single.userId, 'h1');
    expect(sections.notFitting, isEmpty);
    expect(sections.activeHelpers.map((r) => r.userId), ['auth']);
  });

  test('admitted participant with response stays in active helpers only', () {
    final sections = classifyBeaconPeopleSections(
      beacon: _beacon(authorId: 'auth'),
      helpOffers: [
        _offer(
          userId: 'h1',
          response: CoordinationResponseType.useful,
          roomAccess: RoomAccessBits.admitted,
        ),
      ],
      roomParticipants: [_participant(userId: 'h1')],
      viewerUserId: 'auth',
    );
    expect(sections.activeHelpers.map((r) => r.userId), ['auth', 'h1']);
    expect(sections.willingToHelp, isEmpty);
    expect(sections.notFitting, isEmpty);
  });

  test('applyCoordinationRoomParticipantPatch admits missing row', () {
    final patched = applyCoordinationRoomParticipantPatch(
      participants: const [],
      offerUserId: 'h1',
      inviteToRoom: true,
      removeFromRoom: false,
    );
    expect(patched.length, 1);
    expect(patched.single.userId, 'h1');
    expect(patched.single.roomAccess, RoomAccessBits.admitted);
  });

  // #783: a non-author is not sent admissionAction. Stake and response
  // still separate an ended helper and a declined offer from a withdrawal.
  test(
    'stripped admission still separates ended and declined from withdrawn',
    () {
      final sections = classifyBeaconPeopleSections(
        beacon: _beacon(authorId: 'auth'),
        helpOffers: const [
          BeaconPeopleHelpOfferInput(
            userId: 'ended',
            profile: Profile(id: 'ended', displayName: 'Dave'),
            isWithdrawn: true,
            stakeState: CommitmentStakeState.released,
            coordinationResponse: CoordinationResponseType.useful,
          ),
          BeaconPeopleHelpOfferInput(
            userId: 'declined',
            profile: Profile(id: 'declined', displayName: 'Bob'),
            isWithdrawn: true,
            stakeState: CommitmentStakeState.offered,
            coordinationResponse: CoordinationResponseType.notSuitable,
          ),
          BeaconPeopleHelpOfferInput(
            userId: 'left',
            profile: Profile(id: 'left', displayName: 'Eve'),
            isWithdrawn: true,
            stakeState: CommitmentStakeState.exited,
            withdrawReason: 'other',
          ),
        ],
        roomParticipants: const [],
        viewerUserId: 'carol',
      );
      expect(sections.participationEnded.map((r) => r.userId), ['ended']);
      expect(sections.notFitting.map((r) => r.userId), ['declined']);
      expect(sections.willingToHelp, isEmpty);
      expect(sections.participationEnded.single.profile.displayName, 'Dave');
    },
  );

  test('withdrawn help offer is excluded from willing and not fitting', () {
    final sections = classifyBeaconPeopleSections(
      beacon: _beacon(authorId: 'auth'),
      helpOffers: [
        const BeaconPeopleHelpOfferInput(
          userId: 'h1',
          profile: Profile(id: 'h1', displayName: 'h1'),
          isWithdrawn: true,
        ),
      ],
      roomParticipants: const [],
      viewerUserId: 'viewer',
    );
    expect(sections.willingToHelp, isEmpty);
    expect(sections.notFitting, isEmpty);
  });

  test('applyCoordinationRoomParticipantPatch clears admission on remove', () {
    final patched = applyCoordinationRoomParticipantPatch(
      participants: [_participant(userId: 'h1')],
      offerUserId: 'h1',
      inviteToRoom: false,
      removeFromRoom: true,
    );
    expect(patched.single.roomAccess, RoomAccessBits.none);
  });
}
