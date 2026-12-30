abstract interface class FriendContextRepositoryPort {
  Future<List<FriendContextRow>> fetchFriendContextsBatch({
    required String viewerId,
    required List<String> friendIds,
  });
}

class FriendContextRow {
  const FriendContextRow({
    required this.friendId,
    required this.activeForwardsToCount,
    required this.coInvolvedBeaconsCount,
  });

  final String friendId;
  final int activeForwardsToCount;
  final int coInvolvedBeaconsCount;
}
