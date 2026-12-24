@Tags(['pg', 'mr'])
library;

import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/user_scores_fixture.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_USER_SCORES_BATCH_TEST_DB',
    defaultNamePrefix: 'tentura_test_user_scores_batch',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late UserScoresFixture fixture;
  setUpAll(() async {
    fixture = await UserScoresFixture.setUp(target);
  });

  void expectListScores(ScoreRead read, String viewer, UserScores actual) {
    final before = fixture.before(read, viewer);
    final peers = actual.keys.where((id) => id != viewer);
    expect(peers, hasLength(viewer == smallViewer ? 1 : 6));
    expect(peers, unorderedEquals(read.peers(viewer)));
    for (final id in actual.keys) {
      if (id == unrankedFriend) continue;
      expect(actual[id], hasLength(1), reason: '$read scores for $id');
    }
    expect(actual, before);
  }

  test(
    'FriendsFetch preserves profile and unranked friend scores with at most '
    'one MeritRank call for either one or six friends',
    () async {
      const read = ScoreRead.friends;
      final one = await fixture.measure(read.sql(smallViewer));
      final six = await fixture.measure(read.sql(largeViewer));
      expectListScores(read, smallViewer, one.scores);
      expectListScores(read, largeViewer, six.scores);

      final before = fixture.before(read, largeViewer);
      expect(before, contains(unrankedFriend));
      final unranked = before[unrankedFriend]!;
      expect(six.scores, contains(unrankedFriend));
      expect(six.scores[unrankedFriend], hasLength(unranked.length));
      expect(six.scores[unrankedFriend], unranked);

      const profile = ScoreRead.profile;
      final single = await fixture.measure(profile.sql(largeViewer));
      expect(single.scores.keys, profile.peers(largeViewer));
      expect(single.scores.values.single, hasLength(1));
      expect(single.scores, fixture.before(profile, largeViewer));

      expect(six.attempts, allOf(lessThanOrEqualTo(1), equals(one.attempts)));
    },
  );

  for (final read in [ScoreRead.rating, ScoreRead.contextualRating]) {
    final context = read == ScoreRead.rating ? 'default' : scoreContext;
    test(
      'RatingFetch preserves $context scores with at most one MeritRank '
      'call beyond rating() for either one or six rated peers',
      () async {
        final one = await fixture.measure(read.sql(smallViewer));
        final six = await fixture.measure(read.sql(largeViewer));
        expectListScores(read, smallViewer, one.scores);
        expectListScores(read, largeViewer, six.scores);
        expect(
          six.attempts,
          allOf(lessThanOrEqualTo(ratingCallBudget), equals(one.attempts)),
        );
      },
    );
  }
}
