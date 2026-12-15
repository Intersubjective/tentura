import 'package:clock/clock.dart';

import 'package:tentura_server/domain/entity/person_subject.dart';
import 'package:tentura_server/domain/port/candidate_familiarity_repository_port.dart';

import 'beacon_help_offerer_forward_path_case.dart';
import 'people_tags_case.dart';
import 'person_note_case.dart';

enum CandidateFamiliarity { known, likelyKnown, unknown }

typedef CandidateAssessment = ({
  CandidateFamiliarity familiarity,
  CandidateEvidence evidence,
  ({int count, List<String> ids})? mutualConnections,
  bool hasNote,
  List<String> tagIds,
  List<String>? forwardVia,
  bool newAccount,
  bool preapproved,
});

final class CandidateFamiliarityCase {
  const CandidateFamiliarityCase(
    this._readEvidence,
    this._paths,
    this._notes,
    this._tags,
  );

  final ReadCandidateEvidence _readEvidence;
  final BeaconHelpOffererForwardPathCase _paths;
  final PersonNoteCase _notes;
  final PeopleTagsCase _tags;

  Future<CandidateAssessment?> assess(
    String viewerId,
    String beaconId,
    String candidateId,
  ) async {
    final evidence = await _readEvidence(
      viewerId: viewerId,
      beaconId: beaconId,
      candidateId: candidateId,
    );
    if (evidence == null) return null;

    final hasNote = (await _notes.read(
      viewerId,
      PersonSubject.user(candidateId),
    )).isNotEmpty;
    final tagIds = await _tags.tagIdsOf(
      ownerId: viewerId,
      personId: candidateId,
    );
    final path = await _paths.pathForOffer(
      beaconId: beaconId,
      authorId: viewerId,
      helperId: candidateId,
      offerCreatedAt: evidence.offer.createdAt,
      viewerId: viewerId,
    );
    final mutualConnections = evidence.mutualCount >= 2
        ? (count: evidence.mutualCount, ids: evidence.mutualIds)
        : null;
    final familiarity = switch ((
      isKnownCandidate(
        merged: evidence.mergedPhantomIds.isNotEmpty,
        mutual: evidence.mutualSince != null,
      ),
      evidence.connectsToCandidate ||
          mutualConnections != null ||
          hasNote ||
          tagIds.isNotEmpty,
    )) {
      (true, _) => CandidateFamiliarity.known,
      (_, true) => CandidateFamiliarity.likelyKnown,
      _ => CandidateFamiliarity.unknown,
    };
    return (
      familiarity: familiarity,
      evidence: evidence,
      mutualConnections: mutualConnections,
      hasNote: hasNote,
      tagIds: tagIds,
      forwardVia: path.isEmpty
          ? null
          : [
              for (final node in path)
                if (node.userId case final String id
                    when id != viewerId && id != candidateId)
                  id,
            ],
      newAccount:
          clock.now().difference(evidence.accountCreatedAt) <
          const Duration(days: 7),
      // The forward edge has no pre-approval state yet.
      preapproved: false,
    );
  }
}
