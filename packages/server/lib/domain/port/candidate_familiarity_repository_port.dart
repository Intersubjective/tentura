typedef CandidateOffer = ({
  DateTime createdAt,
  String message,
  List<String> helpTypes,
  bool isBackup,
});

typedef CandidateEvidence = ({
  DateTime accountCreatedAt,
  String displayName,
  CandidateOffer offer,
  List<String> mergedPhantomIds,
  bool connectsToCandidate,
  DateTime? mutualSince,
  int mutualCount,
  List<String> mutualIds,
  int sharedRequests,
});

/// Reads evidence for an active offer on the viewer's own Request.
typedef ReadCandidateEvidence =
    Future<CandidateEvidence?> Function({
      required String viewerId,
      required String beaconId,
      required String candidateId,
    });
