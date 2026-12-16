import 'package:tentura_server/domain/capability/capability_evidence_models.dart';

enum TagEvidenceKind {
  outcomeConfirmation('outcome_confirmation', 'confirmer'),
  forward('forward', 'forwarder'),
  seed('seed', 'picker');

  const TagEvidenceKind(this.value, this.role);

  final String value;
  final String role;
}

typedef TagEvidenceCursor = ({DateTime occurredAt, String id});

/// Viewer-safe details only. An absent Request is distinct from a hidden one.
typedef TagEvidenceEvent = ({
  TagEvidenceKind kind,
  String? actorUserId,
  DateTime occurredAt,
  ({String id, String title})? beacon,
  bool beaconVisible,
  ProjectionTier tier,
});

typedef TagEvidencePage = ({
  List<TagEvidenceEvent> events,
  TagEvidenceCursor? nextCursor,
});

abstract interface class CapabilityTagEvidencePort {
  static const pageSize = 20;

  Future<TagEvidencePage> fetchTagEvidence({
    required String viewerId,
    required String subjectId,
    required String slug,
    required TagEvidenceCursor? cursor,
  });
}
