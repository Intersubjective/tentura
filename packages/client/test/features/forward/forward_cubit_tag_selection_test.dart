import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/forward/domain/entity/candidate_involvement.dart';
import 'package:tentura/features/forward/domain/entity/forward_candidate.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';

import '../../ui/effect/fake_ui_effect_port.dart';

ForwardCandidate _candidate(
  String id, {
  double score = 1,
  bool reachable = true,
  CandidateInvolvement? involvement,
  List<String> topCapabilities = const [],
}) => ForwardCandidate(
  profile: Profile(
    id: id,
    displayName: id,
    score: reachable ? score : 0,
    rScore: reachable ? 1 : 0,
  ),
  involvement: involvement ?? CandidateInvolvement.unseen,
  topCapabilities: topCapabilities,
);

ForwardCubit _cubit(
  List<ForwardCandidate> candidates, {
  Set<String> needs = const {},
}) {
  final cubit = ForwardCubit(
    beaconId: 'b1',
    debugSkipInitialLoad: true,
    effects: FakeUiEffectPort(),
  );
  addTearDown(cubit.close);
  cubit.emit(
    ForwardState(
      beaconId: 'b1',
      beacon: Beacon.empty.copyWith(id: 'b1', title: 'T', needs: needs),
      candidates: candidates,
      candidatesLoad: const ForwardCandidatesReady(),
    ),
  );
  return cubit;
}

void main() {
  group('forward picker tag filter', () {
    test('several tags show the union and select no one', () {
      final cubit = _cubit([
        _candidate('a', score: 3),
        _candidate('b', score: 2),
        _candidate('hidden', reachable: false),
        _candidate('done', involvement: CandidateInvolvement.forwardedByMe),
        _candidate('other'),
      ]);

      cubit
        ..toggleTagFilter('t1', ['b', 'hidden', 'done', 'unknown'])
        ..toggleTagFilter('t2', ['a', 'b']);

      expect(
        cubit.state.tagFilteredRecipients.map((c) => c.id).toSet(),
        {'a', 'b', 'hidden', 'done'},
      );
      expect(cubit.state.tagFilteredRecipients.first.id, 'a');
      expect(cubit.state.selectedIds, isEmpty);
    });

    test('«Select all» leaves out the chain and who cannot be picked', () {
      final cubit = _cubit([
        _candidate('a'),
        _candidate('hidden', reachable: false),
        _candidate('mine', involvement: CandidateInvolvement.forwardedByMe),
        _candidate('theirs', involvement: CandidateInvolvement.forwarded),
        _candidate('picked'),
      ]);

      cubit
        ..toggleSelection('picked')
        ..toggleTagFilter('t1', ['a', 'hidden', 'mine', 'theirs'])
        ..selectAllFromTagFilter();

      expect(cubit.state.selectedIds, {'a', 'picked'});
    });

    test('«Select all» of the new people leaves out the chain too', () {
      final since = DateTime.now().subtract(const Duration(days: 1));
      final cubit = _cubit([
        _candidate('a').copyWith(mutualSince: since),
        _candidate(
          'theirs',
          involvement: CandidateInvolvement.forwarded,
        ).copyWith(mutualSince: since),
      ])..selectNewMutualCandidates();

      expect(cubit.state.selectedIds, {'a'});
      cubit.toggleSelection('theirs');
      expect(cubit.state.selectedIds, {'a', 'theirs'});
    });

    test('switching a tag off or closing the filter keeps the selection', () {
      final cubit = _cubit([_candidate('a'), _candidate('b')]);

      cubit
        ..toggleTagFilter('t1', ['a'])
        ..toggleTagFilter('t2', ['b'])
        ..selectAllFromTagFilter()
        ..toggleTagFilter('t1', const []);
      expect(cubit.state.tagFilter.keys, ['t2']);
      expect(cubit.state.selectedIds, {'a', 'b'});

      cubit.clearTagFilter();
      expect(cubit.state.hasTagFilter, isFalse);
      expect(cubit.state.selectedIds, {'a', 'b'});
    });

    test('clearing the selection keeps the filter', () {
      final cubit = _cubit([_candidate('a')]);

      cubit
        ..toggleTagFilter('t1', ['a'])
        ..selectAllFromTagFilter()
        ..clearSelection();

      expect(cubit.state.selectedIds, isEmpty);
      expect(cubit.state.tagFilter, {
        't1': {'a'},
      });
    });

    test('outside-the-tag hint lists at most three eligible non-members', () {
      final cubit = _cubit([
        _candidate('m1'),
        _candidate('o1', score: 5),
        _candidate('o2', score: 4),
        _candidate('o3', score: 3),
        _candidate('o4', score: 2),
        _candidate('o5', reachable: false),
      ]);

      final hint = cubit.state.outsideTagSuggestions(['m1']);

      expect(hint, hasLength(3));
      expect(hint.map((c) => c.id), isNot(contains('m1')));
      expect(hint.map((c) => c.id), isNot(contains('o5')));
    });

    test('hint ranks by the Request capability labels before score', () {
      final cubit = _cubit(
        [
          _candidate('m1'),
          _candidate('highScoreNoMatch', score: 9),
          _candidate('midScoreNoMatch', score: 5),
          _candidate('lowScoreMatch', topCapabilities: ['tools']),
          _candidate(
            'lowestScoreBothMatch',
            score: 0.5,
            topCapabilities: ['tools', 'ride'],
          ),
        ],
        needs: {'tools', 'ride'},
      );

      expect(
        cubit.state.outsideTagSuggestions(['m1']).map((c) => c.id),
        ['lowestScoreBothMatch', 'lowScoreMatch', 'highScoreNoMatch'],
      );
    });

    test('hint skips ineligible people and tag members', () {
      final cubit = _cubit([
        _candidate('m1', score: 9),
        _candidate('o1', score: 5, reachable: false),
        _candidate('o2', score: 4),
      ]);

      expect(
        cubit.state.outsideTagSuggestions(['m1']).map((c) => c.id),
        ['o2'],
      );
    });
  });

  group('forward picker tag copy', () {
    test('English strings exist for the individual-forward note and hint', () {
      final arb =
          jsonDecode(File('l10n/app_en.arb').readAsStringSync())
              as Map<String, dynamic>;

      expect(arb['peopleTagsForwardOutsideTag'], 'Outside the tag, could help');
      expect(arb['peopleTagsForwardNote'], isA<String>());
      expect((arb['peopleTagsForwardNote'] as String).trim(), isNotEmpty);
    });
  });
}
