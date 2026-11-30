typedef JoinerReviewOwner = ({String id, String title});
typedef JoinerReviewProposal = ({String id, String ownerTitle});

final class JoinerReview {
  JoinerReview({
    required Iterable<JoinerReviewOwner> owners,
    required Iterable<JoinerReviewProposal> pendingProposals,
  }) : owners = List.unmodifiable(owners),
       pendingProposals = List.unmodifiable(pendingProposals);

  final List<JoinerReviewOwner> owners;
  final List<JoinerReviewProposal> pendingProposals;

  bool get isEmpty => owners.isEmpty && pendingProposals.isEmpty;
}
