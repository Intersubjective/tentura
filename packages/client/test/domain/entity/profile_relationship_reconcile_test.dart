import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/profile_relationship_reconcile.dart';
import 'package:tentura/ui/model/person_action_policy.dart';

void main() {
  group('reconcileAfterViewerTrustWrite', () {
    test('clears stale forward MeritRank after an untrust', () {
      const before = Profile(
        id: 'U-peer',
        myVote: 1,
        subjectExplicitlyTrustsViewer: true,
        isMutualFriend: true,
        score: 1,
        rScore: 1,
      );
      const fetched = Profile(
        id: 'U-peer',
        subjectExplicitlyTrustsViewer: true,
        score: 1,
        rScore: 1,
      );

      final reconciled = reconcileAfterViewerTrustWrite(
        before: before,
        fetched: fetched,
        myVote: 0,
      );

      final policy = PersonActionPolicy.from(
        reconciled,
        isSelf: false,
        isBlocked: false,
      );
      expect(policy.visibilityState, PersonVisibilityState.subjectOnly);
      expect(reconciled.isMutualFriend, isFalse);
    });
  });

  group('reconcileAfterUnblock', () {
    test('restores a withdrawn vouch when the fetch still shows no trust', () {
      const beforeBlock = Profile(id: 'U-peer', myVote: 1);
      const fetched = Profile(id: 'U-peer');

      final reconciled = reconcileAfterUnblock(
        beforeBlock: beforeBlock,
        fetched: fetched,
      );

      final policy = PersonActionPolicy.from(
        reconciled,
        isSelf: false,
        isBlocked: false,
      );
      expect(reconciled.myVote, 1);
      expect(policy.visibilityState, PersonVisibilityState.viewerOnly);
    });
  });
}
