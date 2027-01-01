/// The order key of an active admission also serves as a page cursor.
typedef DashboardAdmissionCursor = ({String beaconId, DateTime acceptedAt});

typedef DashboardFriendCursor = ({String personId, DateTime acceptedAt});

typedef DashboardAdmission = ({
  String beaconId,
  String title,
  String authorId,
  String authorName,
  String? authorImageId,
  DateTime acceptedAt,
});

typedef DashboardFriendParticipation = ({
  String displayName,
  String? avatarImageId,
  String personId,
  DashboardAdmission representative,
  int additionalCount,
});

typedef DashboardParticipationPage = ({
  List<DashboardAdmission> requests,
  DashboardAdmissionCursor? nextCursor,
});

/// Current accepted helpers in the actor's Field, newest admission first.
abstract interface class DashboardFriendParticipationPort {
  Future<List<DashboardFriendParticipation>> readFriends({
    required String viewerId,
    int? limit,
    DashboardFriendCursor? after,
  });

  /// Rechecks visibility on every page, including when the cursor's Request
  /// is no longer visible. Ineligible people return an empty page.
  Future<DashboardParticipationPage> readRequests({
    required String viewerId,
    required String personId,
    required int limit,
    DashboardAdmissionCursor? cursor,
  });
}
