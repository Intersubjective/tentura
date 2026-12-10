import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/coordination_participant_profile.dart';
import 'package:tentura/domain/entity/profile.dart';

export 'package:tentura/domain/entity/coordination_participant_profile.dart'
    show profileForBeaconParticipant, profileForParticipant;

/// Display label for a participant lookup; never returns [userId] as text.
String participantDisplayLabel(
  List<BeaconParticipant> participants,
  String userId,
  String unknownPersonLabel, {
  Profile? viewerProfile,
  Profile? authorProfile,
}) => profileForParticipant(
  participants,
  userId,
  viewerProfile: viewerProfile,
  authorProfile: authorProfile,
).displayLabel(unknownPersonLabel);
