import 'package:injectable/injectable.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/profile.dart';

import '../../domain/entity/dashboard_friend.dart';
import '../../domain/entity/dashboard_result.dart';
import '../../domain/port/dashboard_friends_port.dart';
import '../gql/_g/dashboard_friends.data.gql.dart';
import '../gql/_g/dashboard_friends.req.gql.dart';

@LazySingleton(as: DashboardFriendsPort)
final class DashboardFriendsRepository implements DashboardFriendsPort {
  DashboardFriendsRepository(this._api);
  final RemoteApiService _api;

  @override
  Future<DashboardSlice<DashboardFriend>> friends({
    required int limit,
    String? continuation,
  }) async {
    const label = 'DashboardFriends';
    final response = await _api
        .request(
          GDashboardFriendsReq((b) {
            b
              ..fetchPolicy = FetchPolicy.NoCache
              ..vars.limit = limit
              ..vars.continuation = continuation;
          }),
        )
        .firstLinkResponse(label: label);
    final page = response.dataOrThrow(label: label).dashboardFriends;
    return (
      continuation: page.continuation,
      items: [
        for (final p in page.people)
          (
            person: _profile(p.personId, p.displayName, p.avatarImageId),
            additionalCount: p.additionalCount,
            representative: _summary(p.representative),
          ),
      ],
    );
  }

  @override
  Future<DashboardSlice<DashboardFriendRequest>> requests(
    String personId, {
    String? continuation,
  }) async {
    const label = 'DashboardFriendRequests';
    final response = await _api
        .request(
          GDashboardFriendRequestsReq((b) {
            b
              ..fetchPolicy = FetchPolicy.NoCache
              ..vars.personId = personId
              ..vars.limit = 20
              ..vars.continuation = continuation;
          }),
        )
        .firstLinkResponse(label: label);
    final page = response.dataOrThrow(label: label).dashboardFriendRequests;
    return (
      continuation: page.continuation,
      items: page.requests.map(_summary).toList(),
    );
  }

  DashboardFriendRequest _summary(GFriendRequestSummary row) => (
    beaconId: row.beaconId,
    title: row.title,
    author: _profile(row.authorId, row.authorName, row.authorImageId),
  );
  Profile _profile(String id, String name, String? avatar) => Profile(
    id: id,
    displayName: name,
    image: avatar == null ? null : ImageEntity(id: avatar),
  );
}
