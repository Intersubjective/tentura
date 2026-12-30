import 'dart:async';

import 'package:injectable/injectable.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/domain/contacts/contact_name_overlay.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/use_case/use_case_base.dart';
import 'package:tentura/features/auth/domain/port/auth_local_repository_port.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/profile/domain/exception.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';

import '../../data/repository/forward_repository.dart';
import '../entity/forward_delivery_result.dart';
import '../entity/person_forward_row.dart';
import 'forward_case.dart';

typedef PersonForwardLoad = ({
  Profile person,
  List<PersonForwardRow> rows,
});

@singleton
final class PersonForwardCase extends UseCaseBase {
  PersonForwardCase(
    this._forwardRepository,
    this._beaconRepository,
    this._profileRepository,
    this._authLocalRepository,
    this._contactsCase, {
    required super.env,
    required super.logger,
  });

  final ForwardRepository _forwardRepository;
  final BeaconRepository _beaconRepository;
  final ProfileRepositoryPort _profileRepository;
  final AuthLocalRepositoryPort _authLocalRepository;
  final ContactsCase _contactsCase;

  Stream<String> get forwardChanges => _forwardRepository.forwardChanges;

  Stream<void> get contactChanges => _contactsCase.changes;

  static Profile applyContactOverlay(Profile profile) =>
      profileWithContactOverlay(profile);

  Future<PersonForwardLoad> load(String personId) async {
    // Use cached names now. The picker follows contactChanges, so a pending
    // cache write need not block the list.
    unawaited(_contactsCase.refresh());
    final myId = await _authLocalRepository.getCurrentAccountId();
    if (personId == myId) {
      throw StateError('Cannot send requests to yourself');
    }
    final profiles = await _profileRepository.fetchProfilesByIds({personId});
    final person = profiles.firstOrNull;
    if (person == null) {
      throw ProfileFetchException(personId);
    }
    final others = _forwardableOfOthers(myId);
    final own = await _beaconRepository.fetchBeacons(
      profileId: myId,
      offset: 0,
      lifecycleStates: BeaconStatus.openFamilyValues.toList(),
      // TODO(pagination): add paging if authored open requests can exceed 50.
      limit: _maxRequests,
    );
    final beacons = [...own, ...await others];
    final rows = <PersonForwardRow>[];
    for (var offset = 0; offset < beacons.length; offset += 50) {
      final chunk = beacons.skip(offset).take(50).toList();
      var involvement = <String, BeaconInvolvementData>{};
      try {
        involvement = await _forwardRepository.fetchInvolvementForBeacons(
          chunk,
        );
      } catch (e) {
        logger.warning('PersonForward: involvement batch failed: $e');
      }
      for (final beacon in chunk) {
        final inv = involvement[beacon.id];
        if (inv == null) {
          rows.add(
            PersonForwardRow(
              beacon: beacon,
              involvement: null,
              block: PersonForwardBlock.involvementUnavailable,
            ),
          );
          continue;
        }
        final candidate = ForwardCase.computeInvolvement(personId, inv);
        rows.add(
          PersonForwardRow(
            beacon: beacon,
            involvement: candidate,
            block: PersonForwardRow.blockFor(candidate, beacon.status),
            forwardEdgeId: inv.myForwardedRecipientEdgeIds[personId],
            recipientReadAt: inv.myForwardedRecipientReadAts[personId],
            hasOnwardChild:
                inv.myForwardedRecipientHasOnwardChild[personId] ?? false,
            recipientDeclined:
                inv.rejectedIds.contains(personId) ||
                (inv.myForwardedRecipientRejected[personId] ?? false),
            recipientHasActiveHelpOffer: inv.helpOfferedIds.contains(personId),
          ),
        );
      }
    }
    rows.sort((a, b) => _compareRows(a, b, myId: myId));
    return (
      person: applyContactOverlay(person),
      rows: rows,
    );
  }

  /// Without them the viewer's own Requests are still worth listing.
  Future<Iterable<Beacon>> _forwardableOfOthers(String myId) async {
    try {
      return await _beaconRepository.fetchForwardableBeacons(
        viewerId: myId,
        limit: _maxRequests,
      );
    } catch (e) {
      logger.warning('PersonForward: Requests of others failed: $e');
      return const [];
    }
  }

  Future<ForwardDeliveryResult> send({
    required String beaconId,
    required String personId,
    String? note,
  }) => _forwardRepository.forwardBeacon(
    beaconId: beaconId,
    recipientIds: [personId],
    note: note?.trim().isEmpty ?? true ? null : note!.trim(),
  );

  Future<bool> cancelForward(String edgeId) =>
      _forwardRepository.cancelForward(edgeId);

  static const _maxRequests = 50;

  /// The viewer's own first, then other people's; in each, what can be sent
  /// comes before what cannot.
  static int _compareRows(
    PersonForwardRow a,
    PersonForwardRow b, {
    required String myId,
  }) {
    final aIsOwn = a.beacon.author.id == myId;
    if (aIsOwn != (b.beacon.author.id == myId)) return aIsOwn ? -1 : 1;
    final byBlock = _blockRank(a.block).compareTo(_blockRank(b.block));
    if (byBlock != 0) return byBlock;
    return b.beacon.updatedAt.compareTo(a.beacon.updatedAt);
  }

  static int _blockRank(PersonForwardBlock block) => switch (block) {
    PersonForwardBlock.none => 0,
    PersonForwardBlock.alreadySent => 1,
    PersonForwardBlock.alreadyHelping => 1,
    PersonForwardBlock.declined => 1,
    PersonForwardBlock.withdrawn => 1,
    PersonForwardBlock.theirOwn => 1,
    PersonForwardBlock.involvementUnavailable => 1,
    PersonForwardBlock.notOpen => 2,
  };
}
