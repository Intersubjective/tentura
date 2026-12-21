import 'package:tentura_server/domain/use_case/capability_case.dart';

/// The same viewer-scoped cue projection for the profile and agent dossier.
Future<Map<String, Object?>> capabilityCuesJson(
  CapabilityCase capabilities,
  String viewerId,
  String subjectId,
) async {
  final cues = await capabilities.getCapabilityCues(
    viewerId: viewerId,
    subjectId: subjectId,
  );
  final viewerVisible = await capabilities.fetchViewerVisible(
    viewerId: viewerId,
    subjectId: subjectId,
  );
  return {
    'privateLabels': cues.privateLabels,
    'commitRoles': null,
    'forwardReasonsByMe': cues.forwardReasonsByMe
        .map(
          (e) => {
            'slug': e.slug,
            'count': e.count,
            'lastSeenAt': e.lastSeenAt,
          },
        )
        .toList(),
    'closeAckByMe': cues.closeAckByMe
        .map(
          (e) => {
            'slug': e.slug,
            'beaconId': e.beaconId,
            'beaconTitle': e.beaconTitle,
            'createdAt': e.createdAt,
          },
        )
        .toList(),
    'closeAckAboutMe': cues.closeAckAboutMe
        .map(
          (e) => {
            'slug': e.slug,
            'beaconId': e.beaconId,
            'beaconTitle': e.beaconTitle,
            'createdAt': e.createdAt,
          },
        )
        .toList(),
    'viewerVisible': viewerVisible
        .map((e) => {'slug': e.slug, 'hasManualLabel': e.hasManualLabel})
        .toList(),
  };
}
