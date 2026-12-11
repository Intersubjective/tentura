import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/graph/ui/bloc/graph_person_context_cubit.dart';
import 'package:tentura/features/profile/data/repository/profile_repository.dart';

import 'graph_trust_write_fixture.dart';
import 'remote_wire_harness.dart';

/// The Hasura projection consumed by ProfileRepository.fetchById.
Map<String, dynamic> profileReachWire(
  Profile profile, {
  bool limited = false,
}) => {
  '__typename': 'query_root',
  'user_by_pk': {
    '__typename': 'user',
    'id': profile.id,
    'created_at': '2026-03-12T09:30:00Z',
    'display_name': profile.displayName,
    'handle': null,
    'description': '',
    'my_vote': profile.myVote,
    'trusts_viewer': profile.subjectExplicitlyTrustsViewer,
    'is_mutual_friend': profile.isMutualFriend,
    'shares_active_context': profile.sharesActiveContext,
    'image': null,
    'scores': [
      {
        '__typename': 'graph_score',
        'dst_score': profile.score,
        'src_score': profile.rScore,
      },
    ],
    'user_presence': null,
    'user_availability': limited
        ? {
            '__typename': 'user_availability',
            'is_limited': true,
            'resume_on': null,
          }
        : null,
  },
};

Future<GraphPersonContextCubit> loadGraphReachProfile(
  WidgetTester tester, {
  required String viewerId,
  required Profile preview,
  required Profile profile,
}) async {
  final sent = <WireSent>[];
  final context = await tester.runAsync(() async {
    late GraphPersonContextCubit result;
    await withRemoteWire(
      {'UserFetchById': profileReachWire(profile)},
      sent,
      (remote) async {
        final repository = ProfileRepository(remote);
        addTearDown(repository.dispose);
        final fixture = GraphTrustWriteFixture(profileRepository: repository);
        addTearDown(fixture.dispose);
        result = fixture.createCubit(viewerId: viewerId);
        final loaded = result.stream
            .firstWhere((state) => state.hasLoadedAuthoritativeProfile)
            .timeout(const Duration(seconds: 5));
        result.selectProfile(preview, intentional: true);
        await loaded;
      },
    );
    return result;
  });
  expect(sent.single.operationName, 'UserFetchById');
  expect(sent.single.variables['id'], preview.id);
  return context!;
}
