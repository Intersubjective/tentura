import 'package:freezed_annotation/freezed_annotation.dart';

part 'tag_evidence.freezed.dart';

enum TagEvidenceKind { outcomeConfirmation, forward, seed }

/// The viewer-safe Request context. A null context means no Request applies.
@freezed
sealed class TagEvidenceBeacon with _$TagEvidenceBeacon {
  const factory TagEvidenceBeacon.visible(String title) = VisibleEvidenceBeacon;
  const factory TagEvidenceBeacon.hidden() = HiddenEvidenceBeacon;
}

@freezed
abstract class TagEvidenceEvent with _$TagEvidenceEvent {
  const factory TagEvidenceEvent({
    required TagEvidenceKind kind,
    required DateTime occurredAt,
    String? actorUserId,
    TagEvidenceBeacon? beacon,
  }) = _TagEvidenceEvent;
}

typedef TagEvidencePage = ({
  List<TagEvidenceEvent> events,
  String? nextCursor,
});
