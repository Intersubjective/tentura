import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/availability.dart';
import 'package:tentura/features/forward/domain/entity/candidate_involvement.dart';
import 'package:tentura/features/forward/domain/entity/forward_candidate.dart';
import 'package:tentura/features/forward/domain/entity/lineage_suggestion_group.dart';
import 'package:tentura/features/forward/ui/bloc/forward_state.dart';

void main() {
  test('opens on everybody, not on the chain', () {
    expect(const ForwardState().showsChain, isFalse);
  });

  test('the list includes paused people, best standing first', () {
    const open = ForwardCandidate(
      profile: Profile(
        id: 'open',
        displayName: 'Open',
        rScore: 1,
        score: 50,
      ),
    );
    final paused = ForwardCandidate(
      profile: Profile(
        id: 'paused',
        displayName: 'Paused',
        rScore: 1,
        score: 80,
        availability: Availability(resumeOn: DateTime.utc(2026, 8, 18)),
      ),
    );

    final state = ForwardState(candidates: [open, paused]);

    expect(state.visibleRecipients.map((c) => c.id), ['paused', 'open']);
    expect(state.chainRecipients, isEmpty);
    expect(paused.canForwardToOn(DateTime.utc(2026, 8, 14)), isFalse);
    expect(open.canForwardToOn(DateTime.utc(2026, 8, 14)), isTrue);
  });

  test(
    'the list holds everybody in MR order, people in the chain included',
    () {
      const low = ForwardCandidate(
        profile: Profile(
          id: 'a',
          displayName: 'Low',
          rScore: 1,
          score: 10,
        ),
      );
      const high = ForwardCandidate(
        profile: Profile(
          id: 'b',
          displayName: 'High',
          rScore: 1,
          score: 90,
        ),
      );
      const offered = ForwardCandidate(
        profile: Profile(
          id: 'c',
          displayName: 'Offered',
          rScore: 1,
          score: 99,
        ),
        involvement: CandidateInvolvement.helpOffered,
      );

      const state = ForwardState(
        candidates: [low, high, offered],
      );

      expect(state.visibleRecipients.map((c) => c.id), ['c', 'b', 'a']);
      expect(state.chainRecipients.map((c) => c.id), ['c']);
    },
  );

  test('the chain includes forwarded-by-others', () {
    const forwarded = ForwardCandidate(
      profile: Profile(id: 'f', displayName: 'F', rScore: 1, score: 50),
      involvement: CandidateInvolvement.forwarded,
    );
    const unseen = ForwardCandidate(
      profile: Profile(id: 'u', displayName: 'U', rScore: 1, score: 80),
    );

    const state = ForwardState(
      candidates: [forwarded, unseen],
      showsChain: true,
    );

    expect(state.chainRecipients.single.id, 'f');
    expect(state.visibleRecipients.single.id, 'f');
  });

  test('the chain excludes lineage-only unseen suggestions', () {
    const lineageOnly = ForwardCandidate(
      profile: Profile(
        id: 'lineage',
        displayName: 'Lineage',
        rScore: 1,
        score: 99,
      ),
      lineageGroup: LineageSuggestionGroup.involved,
    );
    const involved = ForwardCandidate(
      profile: Profile(id: 'inv', displayName: 'Inv', rScore: 1, score: 50),
      involvement: CandidateInvolvement.forwardedByMe,
    );

    const state = ForwardState(
      candidates: [involved],
      lineageSuggestions: [lineageOnly],
      showsChain: true,
    );

    expect(state.chainRecipients.map((c) => c.id), ['inv']);
    expect(state.visibleRecipients.map((c) => c.id), ['inv']);
  });

  test(
    'the chain includes a candidate also listed as lineage suggestion',
    () {
      const shared = ForwardCandidate(
        profile: Profile(
          id: 'shared',
          displayName: 'Shared',
          rScore: 1,
          score: 60,
        ),
        involvement: CandidateInvolvement.forwardedByMe,
      );
      const lineageDup = ForwardCandidate(
        profile: Profile(
          id: 'shared',
          displayName: 'Shared',
          rScore: 1,
          score: 60,
        ),
        lineageGroup: LineageSuggestionGroup.involved,
      );

      const state = ForwardState(
        candidates: [shared],
        lineageSuggestions: [lineageDup],
        showsChain: true,
      );

      expect(state.visibleRecipients.single.id, 'shared');
      expect(
        state.visibleRecipients.single.involvement,
        CandidateInvolvement.forwardedByMe,
      );
      expect(state.visibleRecipients.single.lineageGroup, isNull);
    },
  );

  test('filterCandidatesByQuery matches profile description (MR sort)', () {
    const low = ForwardCandidate(
      profile: Profile(
        id: 'low',
        displayName: 'Low',
        description: 'alpha bravo',
        rScore: 1,
        score: 10,
      ),
    );
    const high = ForwardCandidate(
      profile: Profile(
        id: 'high',
        displayName: 'High',
        description: 'alpha bravo',
        rScore: 1,
        score: 90,
      ),
    );
    final filtered = ForwardState.filterCandidatesByQuery(
      [low, high],
      'bravo',
    );

    expect(filtered.map((c) => c.id).toList(), ['high', 'low']);
  });

  test('filterCandidatesByQuery searches within the chain', () {
    const involved = ForwardCandidate(
      profile: Profile(
        id: 'inv',
        displayName: 'Involved',
        rScore: 1,
        score: 50,
      ),
      involvement: CandidateInvolvement.forwarded,
    );
    const unseen = ForwardCandidate(
      profile: Profile(
        id: 'unseen',
        displayName: 'Unseen',
        rScore: 1,
        score: 90,
      ),
    );

    const state = ForwardState(
      candidates: [involved, unseen],
      showsChain: true,
    );
    final filtered = ForwardState.filterCandidatesByQuery(
      state.visibleRecipients,
      'inv',
    );

    expect(filtered.map((c) => c.id).toList(), ['inv']);
  });
}
