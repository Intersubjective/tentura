import 'beacon_participant.dart';
import 'image_entity.dart';
import 'profile.dart';
import 'room_read_watermark.dart';

Profile profileForBeaconParticipant(
  BeaconParticipant participant, {
  Profile? viewerProfile,
}) {
  if (participant.userId.isEmpty) return const Profile();
  if (viewerProfile != null && viewerProfile.id == participant.userId) {
    return viewerProfile;
  }
  return _identityProfile(
    id: participant.userId,
    title: participant.userTitle,
    handle: participant.handle,
    hasPicture: participant.userHasPicture,
    imageId: participant.userImageId,
    blurHash: participant.userBlurHash,
    height: participant.userPicHeight,
    width: participant.userPicWidth,
  );
}

/// The host may supply an author profile it already has permission to show.
Profile profileForParticipant(
  List<BeaconParticipant> participants,
  String userId, {
  Profile? viewerProfile,
  Profile? authorProfile,
}) {
  if (userId.isEmpty) return const Profile();
  if (viewerProfile != null && viewerProfile.id == userId) return viewerProfile;
  for (final participant in participants) {
    if (participant.userId == userId) {
      return profileForBeaconParticipant(participant);
    }
  }
  if (authorProfile != null && authorProfile.id == userId) return authorProfile;
  return Profile(id: userId);
}

/// Resolve a server-disclosed reader, even if they are no longer in the room.
Profile profileForRoomReader(
  RoomReadWatermark reader,
  Map<String, BeaconParticipant> participants,
) {
  final participant = participants[reader.userId];
  if (participant != null) return profileForBeaconParticipant(participant);
  return _identityProfile(
    id: reader.userId,
    title: reader.userTitle,
    hasPicture: reader.userHasPicture,
    imageId: reader.userImageId,
    blurHash: reader.userBlurHash,
    height: reader.userPicHeight,
    width: reader.userPicWidth,
  );
}

Profile _identityProfile({
  required String id,
  required String title,
  required bool hasPicture,
  required String imageId,
  required String blurHash,
  required int height,
  required int width,
  String handle = '',
}) => Profile(
  id: id,
  displayName: title,
  handle: handle,
  image: hasPicture && imageId.isNotEmpty
      ? ImageEntity(
          id: imageId,
          authorId: id,
          blurHash: blurHash,
          height: height,
          width: width,
        )
      : null,
);
