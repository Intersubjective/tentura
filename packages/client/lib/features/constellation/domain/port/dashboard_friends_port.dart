import '../entity/dashboard_friend.dart';
import '../entity/dashboard_result.dart';

abstract interface class DashboardFriendsPort {
  Future<DashboardSlice<DashboardFriend>> friends({
    required int limit,
    String? continuation,
  });
  Future<DashboardSlice<DashboardFriendRequest>> requests(
    String personId, {
    String? continuation,
  });
}
