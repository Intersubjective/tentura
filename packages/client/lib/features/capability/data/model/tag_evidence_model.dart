import 'package:tentura/domain/capability/tag_evidence.dart';

import '../gql/_g/capability_tag_evidence.data.gql.dart';

extension type const TagEvidencePageModel(
  GCapabilityTagEvidenceData_capabilityTagEvidence data
) {
  TagEvidencePage toEntity() => (
    events: [
      if (data.events case final events?)
        for (final event in events)
          TagEvidenceEvent(
            kind: switch (event.kind) {
              'outcome_confirmation' => TagEvidenceKind.outcomeConfirmation,
              'forward' => TagEvidenceKind.forward,
              'seed' => TagEvidenceKind.seed,
              _ => throw const FormatException('Unknown help evidence kind'),
            },
            occurredAt: DateTime.parse(event.occurredAt).toUtc(),
            actorUserId: event.actorVisible ? event.actorUserId : null,
            beacon: switch ((event.beaconVisible, event.beacon)) {
              (false, _) => const TagEvidenceBeacon.hidden(),
              (true, final beacon?) => TagEvidenceBeacon.visible(beacon.title),
              (true, null) => null,
            },
          ),
    ],
    nextCursor: data.nextCursor,
  );
}
