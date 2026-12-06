import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/entity/person_visibility_state.dart';
import 'package:tentura/domain/entity/profile.dart';

void main() {
  test(
    'directional visibility and the Request bond determine reachability',
    () {
      const cases = [
        (Profile(), PersonVisibilityState.neither, false),
        (Profile(myVote: 1), PersonVisibilityState.viewerOnly, false),
        (Profile(score: 1), PersonVisibilityState.viewerOnly, false),
        (
          Profile(subjectExplicitlyTrustsViewer: true),
          PersonVisibilityState.subjectOnly,
          false,
        ),
        (Profile(rScore: 1), PersonVisibilityState.subjectOnly, false),
        (Profile(myVote: 1, rScore: 1), PersonVisibilityState.mutual, true),
        (
          Profile(score: 1, subjectExplicitlyTrustsViewer: true),
          PersonVisibilityState.mutual,
          true,
        ),
        (
          Profile(sharesActiveContext: true),
          PersonVisibilityState.sharedContext,
          true,
        ),
        (
          Profile(myVote: 1, sharesActiveContext: true),
          PersonVisibilityState.sharedContext,
          true,
        ),
        (
          Profile(score: 1, rScore: 1, sharesActiveContext: true),
          PersonVisibilityState.mutual,
          true,
        ),
      ];

      for (final (profile, visibility, reachable) in cases) {
        expect(
          personVisibilityStateOf(profile),
          visibility,
          reason: '$profile',
        );
        expect(isReachable(profile), reachable, reason: '$profile');
      }
      expect(
        const Profile(sharesActiveContext: true).isMutuallyVisible,
        isFalse,
      );
    },
  );
}
