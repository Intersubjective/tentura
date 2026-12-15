import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_people_row.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/coordination_participant_profile.dart';
import 'package:tentura/domain/entity/help_offer_admission_action.dart';
import 'package:tentura/domain/entity/help_offer_end.dart';
import 'package:tentura/domain/entity/profile.dart';

/// Room participant rows filtered for the Beacon view **People** lens (Phase 4).
///
/// Server only returns [participants] when the viewer may use the room API;
/// when the list is empty / unavailable this returns an empty list.
List<BeaconParticipant> beaconParticipantsVisibleForViewer({
  required List<BeaconParticipant> participants,
  required String viewerUserId,
  required String authorUserId,
}) {
  BeaconParticipant? mine;
  for (final p in participants) {
    if (p.userId == viewerUserId) {
      mine = p;
      break;
    }
  }

  final viewerAuthor = viewerUserId == authorUserId;
  final viewerSteward = mine?.role == BeaconParticipantRoleBits.steward;
  final viewerAdmitted = mine?.roomAccess == RoomAccessBits.admitted;
  final fullLens = viewerAdmitted || viewerAuthor || viewerSteward;

  final filtered = participants.where(
    (p) => p.roomAccess != RoomAccessBits.left,
  );

  if (fullLens) {
    final list = filtered.toList(growable: false)
      ..sort((a, b) => a.updatedAt.compareTo(b.updatedAt));
    return list;
  }

  bool pubLens(BeaconParticipant p) {
    if (p.userId == viewerUserId) return true;
    final role = p.role;
    return role == BeaconParticipantRoleBits.author ||
        role == BeaconParticipantRoleBits.steward ||
        role == BeaconParticipantRoleBits.forwarder;
  }

  final list = filtered.where(pubLens).toList(growable: false)
    ..sort((a, b) => a.updatedAt.compareTo(b.updatedAt));
  return list;
}

/// Number of helpers in an Active helpers section: the author row (shown
/// first, labelled Author) is not counted.
int activeHelperCount(List<BeaconPeopleRow> rows) =>
    rows.where((r) => !r.isAuthor).length;

/// Active-helpers fold from the admitted-helper Hasura projection.
///
/// Author first (starred), then roster profiles (non-author). Optional
/// [helpOffers] / [roomParticipants] enrich member/author rows only.
List<BeaconPeopleRow> activeHelpersFromAdmittedRoster({
  required Beacon beacon,
  required List<Profile> admittedHelpers,
  List<BeaconPeopleHelpOfferInput> helpOffers = const [],
  List<BeaconParticipant> roomParticipants = const [],
}) {
  final authorId = beacon.author.id;
  final participantByUserId = {
    for (final p in roomParticipants) p.userId: p,
  };
  final helpOfferByUserId = {
    for (final ho in helpOffers)
      if (!ho.isWithdrawn) ho.userId: ho,
  };

  Profile profileFor(String userId, Profile? rosterProfile) {
    if (userId == authorId) return beacon.author;
    if (rosterProfile != null && rosterProfile.displayName.isNotEmpty) {
      return rosterProfile;
    }
    final ho = helpOfferByUserId[userId];
    if (ho != null && ho.profile.displayName.isNotEmpty) {
      return ho.profile;
    }
    final p = participantByUserId[userId];
    if (p != null && p.userTitle.trim().isNotEmpty) {
      return profileForBeaconParticipant(p);
    }
    return rosterProfile ?? Profile(id: userId);
  }

  final helpers = [...admittedHelpers]
    ..sort((a, b) => a.displayName.compareTo(b.displayName));

  return [
    BeaconPeopleRow(
      userId: authorId,
      profile: beacon.author,
      participant: participantByUserId[authorId],
      isAuthor: true,
    ),
    for (final helper in helpers)
      if (helper.id != authorId)
        BeaconPeopleRow(
          userId: helper.id,
          profile: profileFor(helper.id, helper),
          participant: participantByUserId[helper.id],
        ),
  ];
}

BeaconPeopleSections classifyBeaconPeopleSections({
  required Beacon beacon,
  required List<BeaconPeopleHelpOfferInput> helpOffers,
  required List<BeaconParticipant> roomParticipants,
  required String viewerUserId,
  List<Profile> admittedHelpers = const [],
}) {
  final authorId = beacon.author.id;
  final visibleParticipants = beaconParticipantsVisibleForViewer(
    participants: roomParticipants,
    viewerUserId: viewerUserId,
    authorUserId: authorId,
  );

  HelpOfferEndKind endKind(BeaconPeopleHelpOfferInput offer) =>
      helpOfferEndKind(
        isWithdrawn: offer.isWithdrawn,
        admissionAction: offer.admissionAction,
        stakeState: offer.stakeState,
        withdrawReason: offer.withdrawReason,
        coordinationResponse: offer.coordinationResponse,
      );

  // A live admission can be confirmed before the admitted roster catches
  // up. Merge by user id so the later roster refresh cannot duplicate it.
  final rosterById = {
    for (final profile in admittedHelpers) profile.id: profile,
  };
  final admittedUserIds = <String>{...rosterById.keys};
  if (admittedHelpers.isEmpty) {
    for (final p in visibleParticipants) {
      // A Post addressee in the chat is not a helper yet.
      if (p.roomAccess == RoomAccessBits.admitted &&
          p.role != BeaconParticipantRoleBits.addressee) {
        admittedUserIds.add(p.userId);
      }
    }
  }
  for (final offer in helpOffers) {
    if (endKind(offer) != HelpOfferEndKind.none ||
        (offer.roomAccess != RoomAccessBits.admitted &&
            offer.admissionAction != HelpOfferAdmissionAction.accept)) {
      continue;
    }
    admittedUserIds.add(offer.userId);
    if (admittedHelpers.isNotEmpty) {
      rosterById.putIfAbsent(offer.userId, () => offer.profile);
    }
  }
  final activeHelpers = rosterById.isEmpty
      ? null
      : activeHelpersFromAdmittedRoster(
          beacon: beacon,
          admittedHelpers: rosterById.values.toList(),
          helpOffers: helpOffers,
          roomParticipants: visibleParticipants,
        );

  final participantByUserId = {
    for (final p in visibleParticipants) p.userId: p,
  };
  // A closed offer is the only name we have once the live row is gone
  // (declined, or participation ended for a viewer who was not told the
  // admission action). Prefer a live offer when both exist.
  final helpOfferByUserId = <String, BeaconPeopleHelpOfferInput>{};
  for (final ho in helpOffers) {
    final current = helpOfferByUserId[ho.userId];
    if (current == null || (current.isWithdrawn && !ho.isWithdrawn)) {
      helpOfferByUserId[ho.userId] = ho;
    }
  }

  Profile profileFor(String userId) {
    if (userId == authorId) return beacon.author;
    final ho = helpOfferByUserId[userId];
    if (ho != null && ho.profile.displayName.isNotEmpty) {
      return ho.profile;
    }
    final p = participantByUserId[userId];
    if (p != null && p.userTitle.trim().isNotEmpty) {
      return profileForBeaconParticipant(p);
    }
    return Profile(id: userId);
  }

  BeaconPeopleRow rowFor(String userId, {required bool isAuthor}) =>
      BeaconPeopleRow(
        userId: userId,
        profile: profileFor(userId),
        participant: participantByUserId[userId],
        isAuthor: isAuthor,
      );

  final resolvedActiveHelpers =
      activeHelpers ??
      [
        rowFor(authorId, isAuthor: true),
        for (final uid
            in admittedUserIds.where((id) => id != authorId).toList()..sort(
              (a, b) => profileFor(
                a,
              ).displayName.compareTo(profileFor(b).displayName),
            ))
          rowFor(uid, isAuthor: false),
      ];

  final willingToHelp = <BeaconPeopleRow>[];
  final notFitting = <BeaconPeopleRow>[];
  final participationEnded = <BeaconPeopleRow>[];
  // One person, one bucket: a later offer can be the one that was declined
  // or ended, so the sets are collected before the first row is placed.
  final endedUserIds = <String>{};
  final declinedUserIds = <String>{};
  final answeredUserIds = <String>{};
  for (final ho in helpOffers) {
    final kind = endKind(ho);
    if (kind == HelpOfferEndKind.participationEnded) {
      endedUserIds.add(ho.userId);
    } else if (kind == HelpOfferEndKind.declined) {
      declinedUserIds.add(ho.userId);
    }
    if (!ho.isWithdrawn && ho.coordinationResponse != null) {
      answeredUserIds.add(ho.userId);
    }
  }
  final assignedUserIds = {
    authorId,
    ...admittedUserIds,
  };
  for (final ho in helpOffers) {
    final kind = endKind(ho);
    // A real withdrawal stays in the closed-offers fold. Ended and declined
    // offers are deactivated too, including when the viewer was not sent
    // the admission action (#783).
    if (kind == HelpOfferEndKind.withdrew || !assignedUserIds.add(ho.userId)) {
      continue;
    }
    final row = rowFor(ho.userId, isAuthor: false);
    if (endedUserIds.contains(ho.userId)) {
      participationEnded.add(row);
    } else if (declinedUserIds.contains(ho.userId) ||
        answeredUserIds.contains(ho.userId)) {
      notFitting.add(row);
    } else {
      willingToHelp.add(row);
    }
  }

  return BeaconPeopleSections(
    activeHelpers: resolvedActiveHelpers,
    willingToHelp: willingToHelp,
    notFitting: notFitting,
    participationEnded: participationEnded,
  );
}
