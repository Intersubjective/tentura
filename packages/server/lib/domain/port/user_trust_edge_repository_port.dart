abstract class UserTrustEdgeRepositoryPort {
  Future<void> setVoteAmountAndApplyEvidence({
    required String subjectUserId,
    required String objectUserId,
    required int newAmount,
    bool confirmTrustLoss = false,
  });

  Future<void> setVoteAmountAndApplyEvidenceInTransaction({
    required String subjectUserId,
    required String objectUserId,
    required int newAmount,
    bool confirmTrustLoss = false,
  });

  /// Applies the vote while serializing the unordered user pair and returns
  /// whether this exact transition changed the relationship to reciprocal.
  Future<bool> setVoteAmountAndDetectMutualFormationInTransaction({
    required String subjectUserId,
    required String objectUserId,
    required int newAmount,
    bool confirmTrustLoss = false,
  });
}
