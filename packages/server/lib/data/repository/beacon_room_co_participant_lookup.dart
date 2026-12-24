import 'package:injectable/injectable.dart';

import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/port/beacon_room_co_participant_lookup_port.dart';

import '../database/tentura_db.dart';
import 'presence_social_grant.dart';

/// Batch-friendly admitted beacon-room co-participant lookup.
@LazySingleton(as: BeaconRoomCoParticipantLookupPort)
class BeaconRoomCoParticipantLookup
    implements BeaconRoomCoParticipantLookupPort {
  BeaconRoomCoParticipantLookup(this._database);

  final TenturaDb _database;

  @override
  Future<Set<String>> coParticipantPeerIds({
    required String viewerId,
    required Iterable<String> peerIds,
  }) => PresenceSocialGrant.sharedRoom.matchingPeers(
    _database,
    viewerId,
    peerIds,
  );

  @override
  Future<Set<String>> roomMemberUserIds({required String beaconId}) async {
    final authors = await (_database.select(
      _database.beacons,
    )..where((b) => b.id.equals(beaconId))).get();
    final stewards = await (_database.select(
      _database.beaconStewards,
    )..where((s) => s.beaconId.equals(beaconId))).get();
    final admitted =
        await (_database.select(
              _database.beaconParticipants,
            )..where(
              (p) =>
                  p.beaconId.equals(beaconId) &
                  p.roomAccess.equals(RoomAccessBits.admitted),
            ))
            .get();
    return {
      for (final b in authors) ?b.userId,
      for (final s in stewards) s.userId,
      for (final p in admitted) p.userId,
    };
  }
}
