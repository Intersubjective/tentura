typedef JoinerReviewOwner = ({String id, String title});
typedef JoinerReviewProposal = ({String id, String ownerTitle});

final class JoinerReview {
  JoinerReview({
    required Iterable<JoinerReviewOwner> owners,
    required Iterable<JoinerReviewProposal> pendingProposals,
    this.acknowledged = false,
  }) : owners = List.unmodifiable(owners),
       pendingProposals = List.unmodifiable(pendingProposals);

  final List<JoinerReviewOwner> owners;
  final List<JoinerReviewProposal> pendingProposals;

  /// The account has acknowledged every listed owner and proposal, so the
  /// review does not open by itself.
  final bool acknowledged;

  bool get isEmpty => owners.isEmpty && pendingProposals.isEmpty;
}
