/// The order key of an active admission also serves as a page cursor.
typedef DashboardAdmission = ({String beaconId, DateTime acceptedAt});

typedef DashboardFriendParticipation = ({
  String personId,
  DashboardAdmission representative,
  int additionalCount,
});

typedef DashboardParticipationPage = ({
  List<DashboardAdmission> requests,
  DashboardAdmission? nextCursor,
});

/// Current accepted helpers in the actor's Field, newest admission first.
abstract interface class DashboardFriendParticipationPort {
  Future<List<DashboardFriendParticipation>> readFriends();

  /// Rechecks visibility on every page, including when the cursor's Request
  /// is no longer visible. Ineligible people return an empty page.
  Future<DashboardParticipationPage> readRequests({
    required String personId,
    required int limit,
    DashboardAdmission? cursor,
  });
}
