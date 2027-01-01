import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/ui/dashboard/friends/dashboard_friends.dart';

import '../../../../support/statement_app_harness.dart';
import '../results/results_wire.dart';

final friends = find.byType(DashboardFriends);

class FriendsWire {
  FriendsWire(this.count);
  int count;
  int calls = 0;
  bool failed = false;
  bool revoked = false;
  Completer<Object?>? latePage;
  final longName = 'Наталья Александровна ' * 4;
  Map<String, Object?> request(int i) => {
    '__typename': 'v2_DashboardFriendRequest',
    'beaconId': 'B-$i',
    'title': 'Название $i',
    'authorId': 'author$i',
    'authorName': 'Автор участия $i',
    'authorImageId': null,
  };
  Map<String, Object?> person(int i) => {
    '__typename': 'v2_DashboardFriend',
    'personId': 'person$i',
    'displayName': i == 2 ? longName : 'Друг $i',
    'avatarImageId': null,
    'additionalCount': switch (i) {
      0 => 3,
      1 => 1,
      2 => 5,
      _ => 0,
    },
    'representative': request(i),
  };
  Object? page(PeerRequest query) {
    calls++;
    if (failed) throw const PeerRejection(1001);
    final first = query.variables['continuation'] == null;
    expect(query.variables['limit'], first ? 3 : 20);
    if (!first) {
      expect(query.variables['continuation'], 'next');
      if (latePage != null) return latePage!.future;
    }
    return {
      '__typename': 'v2_DashboardFriendsPage',
      'people': [
        for (
          var i = first ? 0 : 3;
          i < (first ? count.clamp(0, 3) : count);
          i++
        )
          person(i),
      ],
      'continuation': first && count > 3 ? 'next' : null,
    };
  }

  Object individual(PeerRequest query) {
    expect(query.variables['personId'], 'person0');
    final first = query.variables['continuation'] == null;
    if (!first) expect(query.variables['continuation'], 'additional');
    return {
      '__typename': 'v2_DashboardFriendRequestsPage',
      'requests': revoked
          ? <Map<String, Object?>>[]
          : first
          ? [request(0), request(11)]
          : [request(12), request(13)],
      'continuation': !revoked && first ? 'additional' : null,
    };
  }

  void install(StatementApp app) {
    ResultsWire(1).withEvents(app);
    app.peer.surroundings.addAll({
      'dashboardFriends': page,
      'dashboardFriendRequests': individual,
    });
  }
}
