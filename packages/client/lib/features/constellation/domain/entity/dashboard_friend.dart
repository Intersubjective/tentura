import 'package:tentura/domain/entity/profile.dart';

typedef DashboardFriendRequest = ({
  String beaconId,
  String title,
  Profile author,
});

typedef DashboardFriend = ({
  Profile person,
  DashboardFriendRequest representative,
  int additionalCount,
});
