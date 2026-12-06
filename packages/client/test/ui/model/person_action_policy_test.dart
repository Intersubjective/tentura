import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/entity/availability.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/forward/domain/entity/forward_candidate.dart';
import 'package:tentura/features/forward/ui/bloc/forward_state.dart';
import 'package:tentura/ui/model/person_action_policy.dart';

Profile _profile({
  int myVote = 0,
  double score = 0,
  bool subjectExplicitlyTrustsViewer = false,
  double rScore = 0,
  Availability availability = const Availability(),
}) => Profile(
  id: 'peer',
  displayName: 'Peer',
  myVote: myVote,
  score: score,
  subjectExplicitlyTrustsViewer: subjectExplicitlyTrustsViewer,
  rScore: rScore,
  availability: availability,
);

PersonPrimaryAction _expectedPrimary(
  Profile profile, {
  required bool isSelf,
  required bool isBlocked,
}) {
  if (isSelf || isBlocked) return PersonPrimaryAction.none;
  if (profile.isMutuallyVisible) return PersonPrimaryAction.sendRequest;
  if (!profile.viewerExplicitlyTrustsSubject) return PersonPrimaryAction.trust;
  return PersonPrimaryAction.none;
}

final _todayUtc = DateTime.utc(2026, 8, 14);
final _futureResumeOn = DateTime.utc(2026, 8, 20);
final _limitedAvailability = const Availability(isLimited: true);
final _pausedAvailability = Availability(resumeOn: _futureResumeOn);

void main() {
  group('Request reachability', () {
    test('directional trust and shared Requests determine who can receive', () {
      const cases = [
        (Profile(id: 'U-neither'), 'neither', false),
        (Profile(id: 'U-viewer', score: 1), 'viewerOnly', false),
        (
          Profile(id: 'U-subject', subjectExplicitlyTrustsViewer: true),
          'subjectOnly',
          false,
        ),
        (Profile(id: 'U-mutual', myVote: 1, rScore: 1), 'mutual', true),
        (
          Profile(id: 'U-bond', sharesActiveContext: true),
          'sharedContext',
          true,
        ),
        (
          Profile(id: 'U-bond-one-way', rScore: 1, sharesActiveContext: true),
          'sharedContext',
          true,
        ),
        (
          Profile(
            id: 'U-mutual-bond',
            score: 1,
            rScore: 1,
            sharesActiveContext: true,
          ),
          'mutual',
          true,
        ),
      ];

      for (final (profile, _, reachable) in cases) {
        expect(
          ForwardCandidate(profile: profile).canForwardTo,
          reachable,
          reason: profile.id,
        );
      }

      const viewerOnly = ForwardCandidate(
        profile: Profile(id: 'U-peer', myVote: 1),
      );
      expect(ForwardState.viewerCanSeeCandidate(viewerOnly), isTrue);
      expect(viewerOnly.canForwardTo, isFalse);
      const invisible = ForwardCandidate(profile: Profile(id: 'U-post-member'));
      expect(invisible.canForwardTo, isFalse);
      expect(invisible.copyWith(isBudPostMember: true).canForwardTo, isTrue);

      const bond = Profile(id: 'U-peer', sharesActiveContext: true);
      final today = DateTime.utc(2026, 12, 6);
      final paused = bond.copyWith(
        availability: Availability(resumeOn: DateTime.utc(2026, 12, 10)),
      );
      expect(ForwardCandidate(profile: paused).canForwardToOn(today), isFalse);
      for (final (profile, isBlocked) in [(paused, false), (bond, true)]) {
        final policy = PersonActionPolicy.from(
          profile,
          isSelf: false,
          isBlocked: isBlocked,
          todayUtc: today,
        );
        expect(policy.canDirectSendRequest, isFalse);
        expect(policy.primaryAction, isNot(PersonPrimaryAction.sendRequest));
      }

      final decisions = [
        for (final (profile, _, _) in cases)
          PersonActionPolicy.from(profile, isSelf: false, isBlocked: false),
      ];
      expect(
        [
          for (final policy in decisions)
            (
              policy.visibilityState.name,
              policy.primaryAction == PersonPrimaryAction.sendRequest,
              policy.canDirectSendRequest,
            ),
        ],
        [
          for (final (_, name, reachable) in cases)
            (name, reachable, reachable),
        ],
      );
    });
  });

  group('PersonActionPolicy — sixteen trust/MR mechanism rows', () {
    final cases =
        <
          ({
            bool tOut,
            bool mrOut,
            bool tIn,
            bool mrIn,
          })
        >[
          (tOut: false, mrOut: false, tIn: false, mrIn: false),
          (tOut: false, mrOut: false, tIn: false, mrIn: true),
          (tOut: false, mrOut: false, tIn: true, mrIn: false),
          (tOut: false, mrOut: false, tIn: true, mrIn: true),
          (tOut: false, mrOut: true, tIn: false, mrIn: false),
          (tOut: false, mrOut: true, tIn: false, mrIn: true),
          (tOut: false, mrOut: true, tIn: true, mrIn: false),
          (tOut: false, mrOut: true, tIn: true, mrIn: true),
          (tOut: true, mrOut: false, tIn: false, mrIn: false),
          (tOut: true, mrOut: false, tIn: false, mrIn: true),
          (tOut: true, mrOut: false, tIn: true, mrIn: false),
          (tOut: true, mrOut: false, tIn: true, mrIn: true),
          (tOut: true, mrOut: true, tIn: false, mrIn: false),
          (tOut: true, mrOut: true, tIn: false, mrIn: true),
          (tOut: true, mrOut: true, tIn: true, mrIn: false),
          (tOut: true, mrOut: true, tIn: true, mrIn: true),
        ];

    for (final c in cases) {
      test('open T→=${c.tOut} MR→=${c.mrOut} T←=${c.tIn} MR←=${c.mrIn}', () {
        final profile = _profile(
          myVote: c.tOut ? 1 : 0,
          score: c.mrOut ? 1 : 0,
          subjectExplicitlyTrustsViewer: c.tIn,
          rScore: c.mrIn ? 1 : 0,
        );
        final policy = PersonActionPolicy.from(
          profile,
          isSelf: false,
          isBlocked: false,
          todayUtc: _todayUtc,
        );

        expect(policy.viewerExplicitlyTrustsSubject, c.tOut);
        expect(policy.subjectExplicitlyTrustsViewer, c.tIn);
        expect(policy.viewerCanSeeSubject, c.tOut || c.mrOut);
        expect(policy.subjectCanSeeViewer, c.tIn || c.mrIn);
        expect(
          policy.visibilityState.name,
          switch ((c.tOut || c.mrOut, c.tIn || c.mrIn)) {
            (true, true) => 'mutual',
            (true, false) => 'viewerOnly',
            (false, true) => 'subjectOnly',
            (false, false) => 'neither',
          },
        );
        expect(policy.isMutuallyVisible, profile.isMutuallyVisible);
        expect(
          policy.canDirectSendRequest,
          profile.isMutuallyVisible,
        );
        expect(
          policy.primaryAction,
          _expectedPrimary(profile, isSelf: false, isBlocked: false),
        );
        expect(
          policy.showSecondaryTrust,
          profile.isMutuallyVisible && !profile.viewerExplicitlyTrustsSubject,
        );
        expect(
          policy.showRequestOptions,
          !profile.isMutuallyVisible && profile.subjectCanSeeViewer,
        );
        expect(
          policy.showSubjectCantSeeViewerReason,
          !profile.isMutuallyVisible &&
              profile.viewerExplicitlyTrustsSubject &&
              !profile.subjectCanSeeViewer,
        );
      });

      test('limited T→=${c.tOut} MR→=${c.mrOut} T←=${c.tIn} MR←=${c.mrIn}', () {
        final profile = _profile(
          myVote: c.tOut ? 1 : 0,
          score: c.mrOut ? 1 : 0,
          subjectExplicitlyTrustsViewer: c.tIn,
          rScore: c.mrIn ? 1 : 0,
          availability: _limitedAvailability,
        );
        final policy = PersonActionPolicy.from(
          profile,
          isSelf: false,
          isBlocked: false,
          todayUtc: _todayUtc,
        );

        expect(
          policy.primaryAction,
          _expectedPrimary(profile, isSelf: false, isBlocked: false),
        );
        expect(
          policy.showSecondaryTrust,
          profile.isMutuallyVisible && !profile.viewerExplicitlyTrustsSubject,
        );
        expect(
          policy.showRequestOptions,
          !profile.isMutuallyVisible && profile.subjectCanSeeViewer,
        );
        expect(
          policy.showSubjectCantSeeViewerReason,
          !profile.isMutuallyVisible &&
              profile.viewerExplicitlyTrustsSubject &&
              !profile.subjectCanSeeViewer,
        );
        expect(
          policy.canDirectSendRequest,
          profile.isMutuallyVisible,
        );
      });

      test('paused T→=${c.tOut} MR→=${c.mrOut} T←=${c.tIn} MR←=${c.mrIn}', () {
        final profile = _profile(
          myVote: c.tOut ? 1 : 0,
          score: c.mrOut ? 1 : 0,
          subjectExplicitlyTrustsViewer: c.tIn,
          rScore: c.mrIn ? 1 : 0,
          availability: _pausedAvailability,
        );
        final policy = PersonActionPolicy.from(
          profile,
          isSelf: false,
          isBlocked: false,
          todayUtc: _todayUtc,
        );

        expect(policy.canDirectSendRequest, isFalse);
        expect(policy.showRequestOptions, isFalse);
        expect(policy.showSubjectCantSeeViewerReason, isFalse);

        final basePrimary = _expectedPrimary(
          profile,
          isSelf: false,
          isBlocked: false,
        );
        final expectedPrimary = basePrimary == PersonPrimaryAction.sendRequest
            ? PersonPrimaryAction.none
            : basePrimary;
        expect(policy.primaryAction, expectedPrimary);
        expect(
          policy.showSecondaryTrust,
          profile.isMutuallyVisible && !profile.viewerExplicitlyTrustsSubject,
        );
      });
    }
  });

  group('PersonActionPolicy — self and blocked', () {
    test('self suppresses all actions', () {
      final profile = _profile(score: 1, rScore: 1);
      final policy = PersonActionPolicy.from(
        profile,
        isSelf: true,
        isBlocked: false,
        todayUtc: _todayUtc,
      );

      expect(policy.primaryAction, PersonPrimaryAction.none);
      expect(policy.showSecondaryTrust, isFalse);
      expect(policy.showRequestOptions, isFalse);
      expect(policy.canDirectSendRequest, isFalse);
    });

    test('blocked suppresses all actions', () {
      final profile = _profile(score: 1, rScore: 1);
      final policy = PersonActionPolicy.from(
        profile,
        isSelf: false,
        isBlocked: true,
        todayUtc: _todayUtc,
      );

      expect(policy.primaryAction, PersonPrimaryAction.none);
      expect(policy.showSecondaryTrust, isFalse);
      expect(policy.showRequestOptions, isFalse);
      expect(policy.canDirectSendRequest, isFalse);
    });
  });

  group('PersonActionPolicy — transition regressions', () {
    test('subject-only visibility + Trust → mutual → Send primary', () {
      final before = _profile(rScore: 1);
      final beforePolicy = PersonActionPolicy.from(
        before,
        isSelf: false,
        isBlocked: false,
        todayUtc: _todayUtc,
      );
      expect(beforePolicy.visibilityState.name, 'subjectOnly');
      expect(beforePolicy.primaryAction, PersonPrimaryAction.trust);

      final after = before.copyWith(myVote: 1);
      final afterPolicy = PersonActionPolicy.from(
        after,
        isSelf: false,
        isBlocked: false,
        todayUtc: _todayUtc,
      );
      expect(afterPolicy.visibilityState.name, 'mutual');
      expect(afterPolicy.primaryAction, PersonPrimaryAction.sendRequest);
      expect(after.viewerExplicitlyTrustsSubject, isTrue);
    });

    test('neither visibility + Trust → viewer-only → no Send primary', () {
      final before = _profile();
      final beforePolicy = PersonActionPolicy.from(
        before,
        isSelf: false,
        isBlocked: false,
        todayUtc: _todayUtc,
      );
      expect(beforePolicy.visibilityState.name, 'neither');
      expect(beforePolicy.primaryAction, PersonPrimaryAction.trust);

      final after = before.copyWith(myVote: 1);
      final afterPolicy = PersonActionPolicy.from(
        after,
        isSelf: false,
        isBlocked: false,
        todayUtc: _todayUtc,
      );
      expect(afterPolicy.visibilityState.name, 'viewerOnly');
      expect(afterPolicy.primaryAction, PersonPrimaryAction.none);
      // #679: the forward screen is a dead end while they cannot see you.
      expect(afterPolicy.showRequestOptions, isFalse);
      expect(afterPolicy.showSubjectCantSeeViewerReason, isTrue);
      expect(afterPolicy.canDirectSendRequest, isFalse);
    });

    test(
      'viewer-only with outgoing trust already set → no misleading Trust CTA',
      () {
        final profile = _profile(myVote: 1, score: 1);
        final policy = PersonActionPolicy.from(
          profile,
          isSelf: false,
          isBlocked: false,
          todayUtc: _todayUtc,
        );

        expect(policy.visibilityState.name, 'viewerOnly');
        expect(policy.primaryAction, PersonPrimaryAction.none);
        expect(policy.showRequestOptions, isFalse);
        expect(policy.showSubjectCantSeeViewerReason, isTrue);
        expect(policy.showSecondaryTrust, isFalse);
      },
    );

    test(
      'mutual MR without outgoing trust → Send primary + secondary Trust',
      () {
        final profile = _profile(score: 1, rScore: 1);
        final policy = PersonActionPolicy.from(
          profile,
          isSelf: false,
          isBlocked: false,
          todayUtc: _todayUtc,
        );

        expect(policy.isMutuallyVisible, isTrue);
        expect(policy.viewerExplicitlyTrustsSubject, isFalse);
        expect(policy.primaryAction, PersonPrimaryAction.sendRequest);
        expect(policy.showSecondaryTrust, isTrue);
        expect(policy.showRequestOptions, isFalse);
      },
    );
  });

  group('PersonActionPolicy — reachability does not imply explicit trust', () {
    test('positive MeritRank visibility keeps explicit-trust flags false', () {
      final profile = _profile(score: 1, rScore: 1);
      final policy = PersonActionPolicy.from(
        profile,
        isSelf: false,
        isBlocked: false,
        todayUtc: _todayUtc,
      );

      expect(policy.viewerExplicitlyTrustsSubject, isFalse);
      expect(policy.subjectExplicitlyTrustsViewer, isFalse);
      expect(policy.isMutuallyVisible, isTrue);
      expect(policy.canDirectSendRequest, isTrue);
    });
  });

  group('PersonActionPolicy — availability resume-day equality', () {
    test('resume day restores send and request options for mutual MR', () {
      final profile = _profile(
        score: 1,
        rScore: 1,
        availability: Availability(resumeOn: _todayUtc),
      );
      final policy = PersonActionPolicy.from(
        profile,
        isSelf: false,
        isBlocked: false,
        todayUtc: _todayUtc,
      );

      expect(profile.availability.blocksNewRequestsOn(_todayUtc), isFalse);
      expect(policy.primaryAction, PersonPrimaryAction.sendRequest);
      expect(policy.canDirectSendRequest, isTrue);
      expect(policy.showRequestOptions, isFalse);
    });

    test('day before resume blocks send for mutual MR', () {
      final resumeOn = _todayUtc.add(const Duration(days: 1));
      final profile = _profile(
        score: 1,
        rScore: 1,
        availability: Availability(resumeOn: resumeOn),
      );
      final policy = PersonActionPolicy.from(
        profile,
        isSelf: false,
        isBlocked: false,
        todayUtc: _todayUtc,
      );

      expect(policy.primaryAction, PersonPrimaryAction.none);
      expect(policy.canDirectSendRequest, isFalse);
      expect(policy.showRequestOptions, isFalse);
      expect(policy.showSecondaryTrust, isTrue);
    });

    test('paused preserves trust primary for subject-only visibility', () {
      final profile = _profile(
        rScore: 1,
        availability: _pausedAvailability,
      );
      final policy = PersonActionPolicy.from(
        profile,
        isSelf: false,
        isBlocked: false,
        todayUtc: _todayUtc,
      );

      expect(policy.primaryAction, PersonPrimaryAction.trust);
      expect(policy.showRequestOptions, isFalse);
    });

    test('paused viewer-only with outgoing trust removes request doors', () {
      final profile = _profile(
        myVote: 1,
        score: 1,
        availability: _pausedAvailability,
      );
      final policy = PersonActionPolicy.from(
        profile,
        isSelf: false,
        isBlocked: false,
        todayUtc: _todayUtc,
      );

      expect(policy.primaryAction, PersonPrimaryAction.none);
      expect(policy.showRequestOptions, isFalse);
      expect(policy.showSecondaryTrust, isFalse);
    });
  });

  group('Policy actions for co-participants', () {
    test('a bond-only profile offers Send without two-way trust or rank', () {
      final profile = _profile().copyWith(sharesActiveContext: true);
      expect(profile.isMutuallyVisible, isFalse);
      final policy = PersonActionPolicy.from(
        profile,
        isSelf: false,
        isBlocked: false,
      );
      expect(
        (
          policy.visibilityState.name,
          policy.canDirectSendRequest,
          policy.primaryAction,
        ),
        ('sharedContext', true, PersonPrimaryAction.sendRequest),
      );
    });

    test('a bond with one-way trust still permits sending', () {
      final profile = _profile(
        myVote: 1,
        score: 1,
      ).copyWith(sharesActiveContext: true);
      expect(profile.isMutuallyVisible, isFalse);
      final policy = PersonActionPolicy.from(
        profile,
        isSelf: false,
        isBlocked: false,
      );
      expect(
        (policy.visibilityState.name, policy.canDirectSendRequest),
        ('sharedContext', true),
      );
    });

    test('a profile without a bond or trust stays unreachable', () {
      final policy = PersonActionPolicy.from(
        _profile(),
        isSelf: false,
        isBlocked: false,
      );
      expect(policy.visibilityState.name, 'neither');
      expect(policy.isMutuallyVisible, isFalse);
    });

    for (final bond in [true, false]) {
      test('mutual trust wins regardless of bond=$bond', () {
        final profile = _profile(
          score: 1,
          rScore: 1,
        ).copyWith(sharesActiveContext: bond);
        final policy = PersonActionPolicy.from(
          profile,
          isSelf: false,
          isBlocked: false,
        );
        expect(policy.visibilityState.name, 'mutual');
        expect(profile.isMutuallyVisible, isTrue);
        expect(policy.isMutuallyVisible, isTrue);
      });
    }
  });
}
